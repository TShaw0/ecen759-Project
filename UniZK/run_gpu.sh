#!/bin/bash
# run_gpu.sh : hybrid GPU Plonky2 benchmarks on FASTER.
# CUDA executes FFT/Poseidon commitments; quotient evaluation and FRI run on CPU.
# The pinned upstream quotient kernel has a fixed gate/selector table for another circuit.
# These measurements must not be labeled as the paper's full GPU baseline.
# Builds the pinned plonky2-gpu commit the UniZK README names, then times Fibonacci and Factorial with 2^20 steps
# (the sizes the paper uses). The other four workloads depend on external crates and are NOT ported here.
#
#   1. Login node (internet):  bash run_gpu.sh prepare
#   2. GPU node:               sbatch gpu.slurm
# Results: $REPO/gpu_results/<job-id>/<name>/stdout.txt and GPU telemetry.
#
# EXPERIMENTAL: the plonky2-gpu repo is old (2023). If it fails to build with the pinned nightly, set
#   UNIZK_GPU_TOOLCHAIN=<older nightly>  (and run prepare again).  The CUDA architecture defaults to sm_80 (A100);
#   the repo hardcodes sm_75 (RTX 2080 Ti), which this script replaces.
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
mode=${1:-run}
case "$mode" in prepare|run) ;; *) echo "Usage: $0 [prepare|run]" >&2; exit 2 ;; esac

: "${SCRATCH:?FASTER SCRATCH must be set}"
export CARGO_HOME="$SCRATCH/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
# Pick dependency versions that build on this nightly (the repo has no Cargo.lock; newest crates need rustc >= 1.88).
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback
export RUSTUP_TOOLCHAIN=${UNIZK_GPU_TOOLCHAIN:-${UNIZK_RUST_TOOLCHAIN:-nightly-2025-02-01}}
COMMIT=d6430874ae76e6cfc45d995fa3cf8b84fad70404
SRC="$SCRATCH/plonky2-gpu"
WORK="$SCRATCH/plonky2-gpu-work"
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OUT=${GPU_OUT:-$REPO/gpu_results/${SLURM_JOB_ID:-manual-$(date +%Y%m%d-%H%M%S)}}
ARCH=${CUDA_ARCH:-sm_80}

if [[ "$mode" == prepare ]]; then
    export CARGO_NET_OFFLINE=false
    for tool in git cargo; do command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool (run prepare of run_extras.sh first)" >&2; exit 1; }; done
    rustup run "$RUSTUP_TOOLCHAIN" rustc --version >/dev/null 2>&1 || rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
    if [[ ! -d "$SRC/.git" ]]; then git clone https://github.com/sideprotocol/plonky2-gpu "$SRC"; fi
    git -C "$SRC" checkout -q "$COMMIT"
    rm -f "$SRC/Cargo.lock" "$SRC/plonky2/Cargo.lock"
    (cd "$SRC/plonky2" && cargo fetch)
    if grep -qs -A1 'name = "home"' "$SRC/Cargo.lock" "$SRC/plonky2/Cargo.lock" && grep -qs 'version = "0.5.12"' "$SRC/Cargo.lock" "$SRC/plonky2/Cargo.lock"; then echo "WARNING: lock still has home 0.5.12 (needs rustc 1.88); build will fail" >&2; fi
    echo "Prepared plonky2-gpu at $COMMIT. Submit: sbatch $REPO/gpu.slurm"
    exit 0
fi

export CARGO_NET_OFFLINE=true
export RUSTUP_AUTO_INSTALL=0
if command -v module >/dev/null; then
    module purge
    module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}" || true
    module load "${UNIZK_CUDA_MODULE:-CUDA}" || echo "Could not load a CUDA module; set UNIZK_CUDA_MODULE (see 'module spider CUDA')" >&2
fi
for tool in nvcc nvidia-smi cargo rsync python3 flock cmp; do
    command -v "$tool" >/dev/null || { echo "Missing $tool (is this a GPU node with a CUDA module loaded?)" >&2; exit 1; }
done
[[ -d "$SRC/plonky2" ]] || { echo "Run prepare first." >&2; exit 1; }
# The build tree is shared. Hold the lock through execution to prevent overwritten binaries.
exec 9>"$SCRATCH/plonky2-gpu-work.lock"
flock -x 9

rsync -a --exclude=.git --exclude=target "$SRC/" "$WORK/"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv > "$OUT/gpu_info.txt"
nvcc --version >> "$OUT/gpu_info.txt"
cat "$OUT/gpu_info.txt"
printf 'backend: CUDA FFT/Poseidon commitments; CPU quotient/FRI\ncommit: %s\n' "$COMMIT" > "$OUT/backend.txt"
rustc --version >> "$OUT/backend.txt"
cp "$REPO/run_gpu.sh" "$REPO/gpu_commitment.rs" "$REPO/prepare_gpu_examples.py" "$OUT/"

cd "$WORK"
# This older Plonky2 source names a feature gate removed from newer nightly Rust.
# Patch only the working copy; the fetched source remains at the pinned commit.
sed -i '/^[[:space:]]*#!\[feature(stdsimd)\][[:space:]]*$/d' field/src/lib.rs
if grep -q 'feature(stdsimd)' field/src/lib.rs; then
    echo "Could not remove obsolete stdsimd feature gate" >&2
    exit 1
fi
# A100 is compute capability 8.0; the repo targets 7.5.
sed -i "s/-arch=sm_75/-arch=$ARCH/" cuda/build.rs
grep -q -- "-arch=$ARCH" cuda/build.rs || { echo "Could not set CUDA architecture" >&2; exit 1; }

python3 "$REPO/prepare_gpu_examples.py" "$WORK" "$REPO/gpu_commitment.rs"
cd plonky2

export CARGO_TARGET_DIR="$WORK/target"
for app in fibonacci_big factorial_big; do
    cargo build --release --example "$app" || { echo "BUILD FAILED for $app (see header note on toolchain)" >&2; exit 1; }
done

# Compare deterministic CPU/CUDA proofs on a small circuit before large runs.
# Both paths must verify independently and serialize to exactly the same proof.
for app in fibonacci_big factorial_big; do
    d=$OUT/smoke_$app; mkdir -p "$d"
    for backend in cpu cuda; do
        if ! UNIZK_GPU_BACKEND=$backend GPU_LOG_STEPS=8 GPU_PROOF_FILE="$d/$backend.proof" \
            "$CARGO_TARGET_DIR/release/examples/$app" > "$d/$backend.txt" 2>&1; then
            cat "$d/$backend.txt" >&2
            echo "SMOKE FAILED: $app $backend" >&2; exit 1
        fi
        grep -q '^proof verification: PASS$' "$d/$backend.txt"
    done
    cmp "$d/cpu.proof" "$d/cuda.proof" || { echo "CPU/CUDA proof mismatch: $app" >&2; exit 1; }
    rm -f "$d/cpu.proof" "$d/cuda.proof"
    echo "CPU/CUDA smoke comparison: PASS ($app)" | tee "$d/comparison.txt"
done

# Each repetition is a fresh process and includes CUDA setup in its proving time.
for app in fibonacci_big factorial_big; do
    bin=$CARGO_TARGET_DIR/release/examples/$app
    [[ -x "$bin" ]] || { echo "Missing executable: $bin" >&2; exit 1; }
    for i in 1 2 3; do
        d=$OUT/${app}_$i; mkdir -p "$d"
        echo "=== $app run $i ==="
        UNIZK_GPU_BACKEND=cuda GPU_LOG_STEPS=20 "$bin" > "$d/stdout.txt" 2>&1 & pid=$!
        peak=0
        while kill -0 "$pid" 2>/dev/null; do
            sample=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>> "$d/telemetry_errors.txt" || true)
            printf '%s\n' "$sample" >> "$d/gpu_memory_samples.txt"
            while IFS= read -r m; do
                if [[ "$m" =~ ^[0-9]+$ ]] && (( m > peak )); then peak=$m; fi
            done <<< "$sample"
            sleep 0.2
        done
        status=0
        wait "$pid" || status=$?
        printf 'exit_status: %s\n' "$status" > "$d/status.txt"
        echo "peak GPU memory used (MiB): $peak" > "$d/gpu_memory.txt"
        if (( status != 0 )); then
            tail -n 50 "$d/stdout.txt" >&2
            echo "RUN FAILED: $app $i" >&2; exit "$status"
        fi
        grep -q '^proof verification: PASS$' "$d/stdout.txt"
        grep -q '^GPU proving commitments: [1-9][0-9]*$' "$d/stdout.txt"
        grep -H -E 'prove took|GPU proving commitments|proof verification' "$d/stdout.txt"
        cat "$d/gpu_memory.txt"
    done
done
echo "PASS: both CPU/CUDA smoke comparisons and all six verified CUDA commitment runs" | tee "$OUT/summary.txt"
