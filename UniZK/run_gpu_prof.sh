#!/bin/bash
# run_gpu_prof.sh : where does the GPU Fibonacci time go?  (reuses the binaries built by run_gpu.sh; no rebuild)
#   1. driver facts: persistence mode, clocks, driver/CUDA versions
#   2. CUDA micro-benchmark: cost of context creation, a 1.6 GB allocation and a first kernel launch with NO plonky2 code
#      (if this alone is ~0.7 s, the fixed cost is the driver/runtime, not the proving code)
#   3. Fibonacci 2^20 with RUST_LOG=debug / trace: plonky2's own phase timing tree, if the example prints it
#   4. CUDA_MODULE_LOADING=EAGER vs LAZY (module load is a known start-up cost)
#   5. Nsight Systems profile (kernel time, API time, GPU busy fraction) if nsys exists on the node
# Submit from the UniZK directory:  sbatch gpu_prof.slurm
set -uo pipefail
: "${SCRATCH:?FASTER SCRATCH must be set}"
export PATH="$SCRATCH/cargo/bin:$PATH"
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BINDIR="$SCRATCH/plonky2-gpu-work/target/release/examples"
OUT=${GPU_OUT:-$REPO/gpu_results/prof-${SLURM_JOB_ID:-manual-$(date +%Y%m%d-%H%M%S)}}
if command -v module >/dev/null; then
    module purge
    module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}" || true
    module load "${UNIZK_CUDA_MODULE:-CUDA}" || echo "Could not load a CUDA module" >&2
    module load Nsight-Systems 2>/dev/null || module load NsightSystems 2>/dev/null || module load nsight-systems 2>/dev/null || true
fi
[[ -x "$BINDIR/fibonacci_big" ]] || { echo "Missing $BINDIR/fibonacci_big. Run a successful 'sbatch gpu.slurm' first." >&2; exit 1; }
exec 9>"$SCRATCH/plonky2-gpu-work.lock"; flock -x 9
mkdir -p "$OUT"; cd "$OUT"
FIB="$BINDIR/fibonacci_big"
run() { # run <name> [env assignments via env] ; cmd...
    local name=$1; shift
    echo "=== $name ==="
    "$@" > "$name.txt" 2>&1 || echo "RUN FAILED: $name (see $OUT/$name.txt)" >&2
    grep -H -E 'prove took|GPU proving commitments|proof verification' "$name.txt" || true
}

# 1. driver facts
{ nvidia-smi --query-gpu=name,driver_version,persistence_mode,clocks.sm,clocks.max.sm,clocks.mem,pcie.link.gen.current,pcie.link.width.current --format=csv
  nvcc --version | tail -2; echo "CUDA_MODULE_LOADING=${CUDA_MODULE_LOADING:-unset}"; lscpu | grep -E "Model name|^CPU\(s\)|Thread|Socket"; } > driver_facts.txt 2>&1
cat driver_facts.txt

# 2. CUDA micro-benchmark without any plonky2 code
cat > cuinit.cu <<'CU'
#include <cstdio>
#include <chrono>
#include <cuda_runtime.h>
__global__ void k(int *p){ if (p) p[0] = 1; }
static double ms(std::chrono::steady_clock::time_point a){ return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now()-a).count(); }
int main(){
    auto t0 = std::chrono::steady_clock::now();
    cudaFree(0);                                   double t_ctx = ms(t0);
    auto t1 = std::chrono::steady_clock::now();
    void *p = nullptr; cudaMalloc(&p, 1700ull<<20); double t_alloc = ms(t1);
    auto t2 = std::chrono::steady_clock::now();
    k<<<1,1>>>((int*)p); cudaDeviceSynchronize(); double t_kern = ms(t2);
    auto t3 = std::chrono::steady_clock::now();
    k<<<1,1>>>((int*)p); cudaDeviceSynchronize(); double t_kern2 = ms(t3);
    printf("context_ms=%.1f alloc1.7GB_ms=%.1f first_kernel_ms=%.1f second_kernel_ms=%.2f total_ms=%.1f\n", t_ctx, t_alloc, t_kern, t_kern2, ms(t0));
    return 0;
}
CU
if nvcc -arch=sm_80 -o cuinit cuinit.cu > cuinit_build.txt 2>&1; then
    for i in 1 2 3 4 5; do ./cuinit | tee -a cuinit_results.txt; done
else echo "cuinit build failed (see cuinit_build.txt)" >&2; fi

# 3. phase timing tree from plonky2 itself (needs the example to initialise a logger / print its TimingTree)
for lvl in debug trace; do
    run P_rustlog_${lvl} env RUST_LOG=$lvl UNIZK_GPU_BACKEND=cuda GPU_LOG_STEPS=20 "$FIB"
done
run P_rustlog_debug_cpu env RUST_LOG=debug UNIZK_GPU_BACKEND=cpu GPU_LOG_STEPS=20 "$FIB"

# 4. module loading mode
for mode in EAGER LAZY; do
    for i in 1 2 3; do run M_${mode}_$i env CUDA_MODULE_LOADING=$mode UNIZK_GPU_BACKEND=cuda GPU_LOG_STEPS=20 "$FIB"; done
done

# 5. Nsight Systems
if command -v nsys >/dev/null; then
    UNIZK_GPU_BACKEND=cuda GPU_LOG_STEPS=20 nsys profile -o nsys_fib --force-overwrite true --stats=false "$FIB" > nsys_run.txt 2>&1 || echo "nsys run failed" >&2
    for rep in cuda_gpu_kern_sum cuda_api_sum cuda_gpu_mem_time_sum cuda_gpu_mem_size_sum; do
        nsys stats --report $rep --format csv nsys_fib.nsys-rep > nsys_${rep}.csv 2>> nsys_stats_errors.txt || true
    done
    # GPU busy time: union is not exposed; the kernel summary total is a lower bound on busy time
    echo "nsys reports written (nsys_*.csv)"
else
    echo "nsys not found on this node (tried modules Nsight-Systems/NsightSystems/nsight-systems); skipped step 5" | tee nsys_missing.txt
fi
echo "DONE: results in $OUT"
