"""Patch only the private pinned GPU checkout; fail on unexpected source changes."""
from pathlib import Path
import sys

work = Path(sys.argv[1])
adapter = Path(sys.argv[2])
lib = work / "plonky2/src/lib.rs"
lib.write_text(lib.read_text() + "\npub mod unizk_gpu_commitment;\n")
(work / "plonky2/src/unizk_gpu_commitment.rs").write_text(adapter.read_text())
oracle = work / "plonky2/src/fri/oracle.rs"
text = oracle.read_text()
start = text.index("    pub fn from_coeffs(\n")
body = text.index("    ) -> Self {", start) + len("    ) -> Self {")
text = text[:body] + '''
        if std::env::var("UNIZK_GPU_BACKEND").as_deref() == Ok("cuda") {
            return crate::unizk_gpu_commitment::from_coeffs::<F, C, D>(
                polynomials, rate_bits, blinding, cap_height);
        }
''' + text[body:]
oracle.write_text(text)

def replace_once(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError(f"Expected exactly one occurrence: {old!r}")
    return text.replace(old, new)

for app, old, new in (
    ("fibonacci", "for _ in 0..99 {", "for _ in 0..(1usize << log_steps) - 1 {"),
    ("factorial", "for i in 2..101 {", "for i in 2..(1u32 << log_steps) + 1 {"),
):
    text = (work / f"plonky2/examples/{app}.rs").read_text()
    text = replace_once(text, "    const D: usize = 2;", '''    const D: usize = 2;
    let log_steps: u32 = std::env::var("GPU_LOG_STEPS").unwrap_or("20".into()).parse()?;
    anyhow::ensure!((8..=20).contains(&log_steps), "GPU_LOG_STEPS must be 8..=20");
    let gpu = std::env::var("UNIZK_GPU_BACKEND").as_deref() == Ok("cuda");
    println!("backend: {}; log_steps: {}", if gpu { "CUDA FFT/Poseidon commitments; CPU quotient/FRI" } else { "CPU reference" }, log_steps);
''')
    text = replace_once(text, old, new)
    text = replace_once(text, "    let proof = data.prove(pw)?;", '''    let before = plonky2::unizk_gpu_commitment::calls();
    let t0 = std::time::Instant::now();
    let proof = data.prove(pw)?;
    println!("prove took: {} us", t0.elapsed().as_micros());
    let calls = plonky2::unizk_gpu_commitment::calls() - before;
    anyhow::ensure!(!gpu || calls >= 3, "GPU prover did not execute expected commitment kernels");
    println!("GPU proving commitments: {}", calls);
    if let Ok(path) = std::env::var("GPU_PROOF_FILE") {
        std::fs::write(path, proof.to_bytes())?;
    }
''')
    text = replace_once(text, "    data.verify(proof)", '''    data.verify(proof)?;
    println!("proof verification: PASS");
    Ok(())''')
    text = text.replace("100th Fibonacci number", "Fibonacci result")
    (work / f"plonky2/examples/{app}_big.rs").write_text(text)
