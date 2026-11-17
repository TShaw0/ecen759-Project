// Adapter for the pinned sideprotocol CUDA FFT/Poseidon commitment kernels.
// Quotient evaluation and FRI remain on the CPU; this is a hybrid prover.
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use crate::field::extension::Extendable;
use crate::field::fft::fft_root_table;
use crate::fri::oracle::{CudaInnerContext, PolynomialBatch};
use crate::field::polynomial::PolynomialCoeffs;
use crate::hash::hash_types::RichField;
use crate::hash::merkle_tree::{MerkleCap, MerkleTree};
use crate::plonk::config::{GenericConfig, GenericHashOut, Hasher};
use rustacuda::memory::{CopyDestination, DeviceBuffer};
use rustacuda::prelude::*;

static CALLS: AtomicUsize = AtomicUsize::new(0);
pub fn calls() -> usize { CALLS.load(Ordering::SeqCst) }

pub fn from_coeffs<F: RichField + Extendable<D>, C: GenericConfig<D, F=F>, const D: usize>(
    polynomials: Vec<PolynomialCoeffs<F>>, rate_bits: usize, blinding: bool, cap_height: usize,
) -> PolynomialBatch<F, C, D> {
    assert!(!blinding, "GPU adapter supports non-ZK commitments only");
    assert_eq!(rate_bits, 3, "Pinned CUDA LDE kernel requires rate_bits=3");
    assert_eq!(std::any::type_name::<F>(), std::any::type_name::<crate::field::goldilocks_field::GoldilocksField>());
    assert_eq!(std::any::type_name::<C::Hasher>(), std::any::type_name::<crate::hash::poseidon::PoseidonHash>());
    let degree = polynomials[0].len();
    let degree_log = degree.trailing_zeros() as usize;
    assert!(degree.is_power_of_two());
    assert!(polynomials.iter().all(|p| p.len() == degree));
    let width = polynomials.len();
    assert!(width > 4, "CUDA leaf hasher requires more than four field elements");
    let rows = degree.checked_shl(rate_bits as u32).unwrap();
    let cap_len = 1usize << cap_height;
    assert!(cap_len <= rows);
    let leaf_len = width.checked_mul(rows).unwrap();
    let digest_len = 2 * (rows - cap_len);
    let hash_words = 4 * (digest_len + cap_len);
    let total_words = 2 * leaf_len + hash_words;
    // The FFI takes the length of ONE leaf region as i32; the whole allocation
    // can exceed i32::MAX words (Factorial needs two such regions).
    assert!(leaf_len <= i32::MAX as usize, "CUDA kernel index limit exceeded");

    rustacuda::init(CudaFlags::empty()).expect("CUDA initialization failed");
    let device = Device::get_device(0).expect("No CUDA device in allocation");
    // Context outlives all streams and buffers, including during unwinding.
    let _context = Context::create_and_push(ContextFlags::MAP_HOST | ContextFlags::SCHED_AUTO, device).unwrap();
    let mut inner = CudaInnerContext {
        stream: Stream::new(StreamFlags::NON_BLOCKING, None).unwrap(),
        stream2: Stream::new(StreamFlags::NON_BLOCKING, None).unwrap(),
    };
    let coeffs: Vec<u64> = polynomials.iter().flat_map(|p| p.coeffs.iter().map(|x| x.to_canonical_u64())).collect();
    let roots: Vec<u64> = fft_root_table::<F>(rows).into_iter().flatten().map(|x| x.to_canonical_u64()).collect();
    let shifts: Vec<u64> = F::coset_shift().powers().take(degree).map(|x| x.to_canonical_u64()).collect();
    let mut buffer = unsafe { DeviceBuffer::<u64>::zeroed(total_words).unwrap() };
    buffer[..coeffs.len()].copy_from(&coeffs).unwrap();
    let roots_device = DeviceBuffer::from_slice(&roots).unwrap();
    let shifts_device = DeviceBuffer::from_slice(&shifts).unwrap();
    println!("GPU commitment: device={}, polynomials={}, degree={}, allocated_bytes={}",
        device.name().unwrap(), width, degree, total_words * 8);
    let status = unsafe {
        plonky2_cuda::merkle_tree_from_coeffs(
            buffer.as_mut_ptr() as *mut u64, buffer.as_mut_ptr() as *mut u64,
            width as i32, degree as i32, degree_log as i32,
            roots_device.as_ptr() as *const u64, roots_device.as_ptr() as *const u64,
            shifts_device.as_ptr() as *const u64, rate_bits as i32, 0,
            cap_height as i32, leaf_len as i32,
            &mut inner as *mut CudaInnerContext as *mut std::ffi::c_void,
        )
    };
    assert_eq!(status.code, 0, "CUDA commitment kernel failed");
    inner.stream.synchronize().expect("CUDA kernel execution failed");
    inner.stream2.synchronize().expect("CUDA secondary stream failed");
    let mut leaves_raw = vec![0u64; leaf_len];
    buffer[..leaf_len].copy_to(&mut leaves_raw).unwrap();
    let leaves = leaves_raw.chunks_exact(width).map(|row|
        row.iter().map(|&x| F::from_noncanonical_u64(x)).collect()).collect();
    let mut hashes_raw = vec![0u64; hash_words];
    buffer[2 * leaf_len..].copy_to(&mut hashes_raw).unwrap();
    let mut hashes: Vec<<C::Hasher as Hasher<F>>::Hash> = hashes_raw.chunks_exact(4).map(|words| {
        let bytes: Vec<u8> = words.iter().flat_map(|&x|
            F::from_noncanonical_u64(x).to_canonical_u64().to_le_bytes()).collect();
        <C::Hasher as Hasher<F>>::Hash::from_bytes(&bytes)
    }).collect();
    let cap = MerkleCap(hashes.split_off(digest_len));
    let merkle_tree = MerkleTree {
        leaves, digests: hashes, cap,
        my_leaf_len: 0, my_leaves: Arc::new(vec![]), my_leaves_len: 0,
        my_leaves_dev_offset: -1, my_digests: Arc::new(vec![]),
    };
    CALLS.fetch_add(1, Ordering::SeqCst);
    PolynomialBatch { polynomials, merkle_tree, degree_log, rate_bits, blinding, my_polynomials: vec![] }
}
