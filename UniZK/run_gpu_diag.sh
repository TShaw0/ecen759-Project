#!/bin/bash
# run_gpu_diag.sh : GPU baseline diagnosis (reuses the binaries built by run_gpu.sh; no rebuild, no source changes).
# Question: why is our Fibonacci GPU time (2.69 s) 3.7x the paper's 0.736 s?
#   A. fixed CUDA start-up cost : cuda vs cpu backend over circuit sizes (GPU_LOG_STEPS 12..22)
#   B. host-side share          : cuda runs pinned to 4, 8, 16, 32 CPU cores (quotient/FRI run on the host)
#   C. GPU benefit in this harness: cpu backend vs cuda backend at 2^20
# Requires one successful `sbatch gpu.slurm` first (it builds fibonacci_big / factorial_big).
# Submit from the UniZK directory:  sbatch gpu_diag.slurm
set -euo pipefail
: "${SCRATCH:?FASTER SCRATCH must be set}"
export CARGO_HOME="$SCRATCH/cargo" RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BINDIR="$SCRATCH/plonky2-gpu-work/target/release/examples"
OUT=${GPU_OUT:-$REPO/gpu_results/diag-${SLURM_JOB_ID:-manual-$(date +%Y%m%d-%H%M%S)}}
if command -v module >/dev/null; then
    module purge
    module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}" || true
    module load "${UNIZK_CUDA_MODULE:-CUDA}" || echo "Could not load a CUDA module" >&2
fi
for tool in nvidia-smi taskset flock; do command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }; done
for app in fibonacci_big factorial_big; do
    [[ -x "$BINDIR/$app" ]] || { echo "Missing $BINDIR/$app. Run a successful 'sbatch gpu.slurm' first." >&2; exit 1; }
done
exec 9>"$SCRATCH/plonky2-gpu-work.lock"; flock -x 9
mkdir -p "$OUT"; cd "$OUT"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv > gpu_info.txt
nproc > nproc.txt; taskset -cp $$ > affinity.txt; lscpu > lscpu.txt

mapfile -t ALLOWED < <(taskset -cp $$ | awk -F': ' '{print $2}' | tr ',' '\n' | awk -F- '{a=$1;b=($2==""?$1:$2);for(i=a;i<=b;i++)print i}')
cpus() { (IFS=,; echo "${ALLOWED[*]:0:$1}"); }
t() {   # t <name> <app> <backend> <steps> <ncpus>
    local name=$1 app=$2 backend=$3 steps=$4 n=$5
    (( ${#ALLOWED[@]} >= n )) || { echo "skip $name: only ${#ALLOWED[@]} CPUs" >&2; return 0; }
    echo "=== $name ($app backend=$backend steps=2^$steps cpus=$n) ==="
    UNIZK_GPU_BACKEND=$backend GPU_LOG_STEPS=$steps taskset -c "$(cpus "$n")" "$BINDIR/$app" > "$name.txt" 2>&1 || echo "RUN FAILED: $name" >&2
    grep -H -E 'prove took|GPU proving commitments|proof verification' "$name.txt" || true
}
NALL=${#ALLOWED[@]}; (( NALL > 16 )) && NMAX=32 || NMAX=$NALL
# A. size sweep (Fibonacci), both backends, 16 cores, 2 reps for the small ones
for s in 12 14 16 18 20 22; do
    for i in 1 2; do
        t A_cuda_fib_s${s}_$i fibonacci_big cuda $s 16
        t A_cpu_fib_s${s}_$i  fibonacci_big cpu  $s 16
    done
done
# B. host cores (cuda, 2^20), 3 reps
for n in 4 8 16 $NMAX; do
    for i in 1 2 3; do t B_cuda_fib_c${n}_$i fibonacci_big cuda 20 $n; done
done
for n in 8 16 $NMAX; do t B_cuda_fac_c${n}_1 factorial_big cuda 20 $n; done
# C. same code on the host only, 2^20
for i in 1 2; do t C_cpu_fib_s20_c16_$i fibonacci_big cpu 20 16; done
t C_cpu_fac_s20_c16_1 factorial_big cpu 20 16
# D. GPU utilization during one Fibonacci run
nvidia-smi --query-gpu=timestamp,utilization.gpu,memory.used --format=csv -lms 100 > D_util.csv & mon=$!
t D_cuda_fib_util fibonacci_big cuda 20 16
kill "$mon" 2>/dev/null || true
echo "DONE: results in $OUT"
