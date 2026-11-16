#!/bin/bash
# run_gpu.sh : GPU Plonky2 baseline (paper's A100 comparison) on FASTER.
# Builds the pinned plonky2-gpu commit the UniZK README names, then times Fibonacci and Factorial with 2^20 steps
# (the sizes the paper uses). The other four workloads depend on external crates and are NOT ported here.
#
#   1. Login node (internet):  bash run_gpu.sh prepare
#   2. GPU node:               sbatch gpu.slurm
# Results: $REPO/gpu_results/<name>/stdout.txt, plus gpu_info.txt (GPU model and memory).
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
OUT=${GPU_OUT:-$REPO/gpu_results}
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
for tool in nvcc nvidia-smi cargo rsync; do
    command -v "$tool" >/dev/null || { echo "Missing $tool (is this a GPU node with a CUDA module loaded?)" >&2; exit 1; }
done
[[ -d "$SRC/plonky2" ]] || { echo "Run prepare first." >&2; exit 1; }

rsync -a --exclude=.git --exclude=target "$SRC/" "$WORK/"
mkdir -p "$OUT"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv > "$OUT/gpu_info.txt"
nvcc --version >> "$OUT/gpu_info.txt"
cat "$OUT/gpu_info.txt"

cd "$WORK"
# A100 is compute capability 8.0; the repo targets 7.5.
sed -i "s/-arch=sm_75/-arch=$ARCH/" cuda/build.rs
grep -q -- "-arch=$ARCH" cuda/build.rs || { echo "Could not set CUDA architecture" >&2; exit 1; }

cd plonky2
# 2^20-step versions of the repo's own examples, with the proving call timed.
TIMED='let t0 = std::time::Instant::now(); let proof = data.prove(pw)?; println!("prove took: {} us", t0.elapsed().as_micros());'
sed -e 's/for _ in 0\.\.99 {/for _ in 0..(1usize << 20) - 1 {/' \
    -e "s#let proof = data.prove(pw)?;#$TIMED#" examples/fibonacci.rs > examples/fibonacci_big.rs
sed -e 's/for i in 2\.\.101 {/for i in 2..(1u32 << 20) + 1 {/' \
    -e "s#let proof = data.prove(pw)?;#$TIMED#" examples/factorial.rs > examples/factorial_big.rs
grep -q '(1usize << 20)' examples/fibonacci_big.rs && grep -q '(1u32 << 20)' examples/factorial_big.rs \
    || { echo "Example patch failed (repo changed?)" >&2; exit 1; }

export CARGO_TARGET_DIR="$WORK/target"
for app in fibonacci_big factorial_big; do
    cargo build --release --example "$app" || { echo "BUILD FAILED for $app (see header note on toolchain)" >&2; continue; }
done

# First repetition includes CUDA context creation; keep all three.
for app in fibonacci_big factorial_big; do
    bin=$CARGO_TARGET_DIR/release/examples/$app
    [[ -x "$bin" ]] || continue
    for i in 1 2 3; do
        d=$OUT/${app}_$i; mkdir -p "$d"
        echo "=== $app run $i ==="
        ( "$bin" > "$d/stdout.txt" 2>&1 & pid=$!
          peak=0
          while kill -0 "$pid" 2>/dev/null; do
              m=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits | head -1 || echo 0)
              (( m > peak )) && peak=$m
              sleep 1
          done
          wait "$pid" || echo "RUN FAILED: $app $i" >&2
          echo "peak GPU memory used (MiB): $peak" > "$d/gpu_memory.txt" ) || true
        grep -H "took" "$d/stdout.txt" || true
        cat "$d/gpu_memory.txt"
    done
done
