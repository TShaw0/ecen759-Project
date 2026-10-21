#!/bin/bash
# run_sweep.sh : Fibonacci parameter sweep for UniZK on FASTER.
#
# Everything (Rust toolchain, crates, Ramsim deps, builds, traces) lives in $SCRATCH.
#   1. Login node (has internet):  bash run_sweep.sh prepare
#   2. Compute node:               sbatch sweep.slurm   (runs: bash run_sweep.sh)
# Results (stdout.txt, fibonacci.log per run) go to $REPO/sweeps/<name>.
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

mode=${1:-run}
case "$mode" in prepare|run) ;; *) echo "Usage: $0 [prepare|run]" >&2; exit 2 ;; esac

: "${SCRATCH:?FASTER SCRATCH must be set}"
export CARGO_HOME="$SCRATCH/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
export RUSTUP_TOOLCHAIN=${UNIZK_RUST_TOOLCHAIN:-nightly-2025-02-01}
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[[ -d "$REPO/thirdparty/ramsim" ]] || { echo "Wrong REPO: $REPO" >&2; exit 1; }
WORK=${UNIZK_SWEEP_WORK:-$SCRATCH/unizk-sweep}     # private source copy + builds
DEPS="$SCRATCH/unizk-deps"                          # Ramsim's C++ dependencies
TRACE_ROOT=${TRACE_ROOT:-$WORK/traces}              # traces are large; keep on scratch
OUT=${SWEEP_OUT:-$REPO/sweeps}

# Copy the repo into $WORK. No --delete, so the Cargo.lock that `prepare`
# resolved for this toolchain survives later syncs.
sync_source() {
    mkdir -p "$WORK"
    rsync -a --exclude=.git --exclude=target --exclude=traces --exclude=sweeps \
        --exclude='*.log' --exclude='*.out' --exclude=/Cargo.lock \
        --exclude=thirdparty/ramsim/build --exclude=thirdparty/ramsim/ext \
        --exclude=thirdparty/ramsim/libramulator.so \
        "$REPO/" "$WORK/"
    cp "$WORK/configs/Cargo.toml" "$WORK/Cargo.toml"
}

if [[ "$mode" == prepare ]]; then
    export CARGO_NET_OFFLINE=false
    for tool in curl git rsync flock; do
        command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
    done
    mkdir -p "$CARGO_HOME" "$RUSTUP_HOME" "$DEPS"
    # Same lock file as prepare_faster.sh, so the two never install at once.
    (
        flock -x 9
        if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
            installer=$(mktemp "$SCRATCH/unizk-rustup.XXXXXX")
            trap 'rm -f -- "$installer"' EXIT
            curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o "$installer"
            sh "$installer" -y --profile minimal --default-toolchain "$RUSTUP_TOOLCHAIN" --no-modify-path
        fi
        if ! rustup run "$RUSTUP_TOOLCHAIN" rustc --version >/dev/null 2>&1; then
            rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
        fi
    ) 9>"$SCRATCH/unizk-rustup.lock"

    clone() {  # usage: clone <name> <tag> <url>
        [[ -f "$DEPS/$1/CMakeLists.txt" ]] || git clone --depth 1 --branch "$2" "$3" "$DEPS/$1"
    }
    clone yaml-cpp yaml-cpp-0.7.0 https://github.com/jbeder/yaml-cpp.git
    clone spdlog   v1.11.0        https://github.com/gabime/spdlog.git
    clone argparse v2.9           https://github.com/p-ranav/argparse.git

    sync_source
    (cd "$WORK" && cargo fetch)
    printf '\nPreparation complete. Submit with:\nsbatch %q\n' "$REPO/sweep.slurm"
    exit 0
fi

# ---- run mode (compute node, offline) ----
export CARGO_NET_OFFLINE=true
export RUSTUP_AUTO_INSTALL=0
if command -v module >/dev/null; then
    module purge
    module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}"
    module load "${UNIZK_CMAKE_MODULE:-CMake}"
fi
if [[ ! -x "$CARGO_HOME/bin/rustup" ]] || ! rustup run "$RUSTUP_TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    echo "Rust not installed in $SCRATCH. Run 'bash run_sweep.sh prepare' on a login node first." >&2
    exit 1
fi
for dep in yaml-cpp spdlog argparse; do
    [[ -f "$DEPS/$dep/CMakeLists.txt" ]] || {
        echo "Missing $DEPS/$dep. Run 'bash run_sweep.sh prepare' on a login node first." >&2
        exit 1
    }
done
[[ -f "$WORK/Cargo.lock" ]] || { echo "No fetched crates in $WORK. Run 'bash run_sweep.sh prepare' first." >&2; exit 1; }
for tool in cargo rustc cmake g++ rsync; do
    command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done

JOBS=${SLURM_CPUS_PER_TASK:-$(nproc)}
export CARGO_BUILD_JOBS=$JOBS RAYON_NUM_THREADS=$JOBS OMP_NUM_THREADS=$JOBS
export CARGO_TARGET_DIR="$WORK/target"

sync_source   # pick up any source changes made since prepare
cd "$WORK"

# Build Ramsim. The simulator calls ./thirdparty/ramsim/build/ramulator2,
# which links against thirdparty/ramsim/libramulator.so.
cmake -S thirdparty/ramsim -B thirdparty/ramsim/build -DCMAKE_BUILD_TYPE=Release \
    "-DFETCHCONTENT_SOURCE_DIR_YAML-CPP=$DEPS/yaml-cpp" \
    "-DFETCHCONTENT_SOURCE_DIR_SPDLOG=$DEPS/spdlog" \
    "-DFETCHCONTENT_SOURCE_DIR_ARGPARSE=$DEPS/argparse"
cmake --build thirdparty/ramsim/build --parallel "$JOBS"
[[ -x thirdparty/ramsim/build/ramulator2 ]] || { echo "ramulator2 was not built" >&2; exit 1; }
export LD_LIBRARY_PATH="$WORK/thirdparty/ramsim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

cargo build --release --example fibonacci
BIN=$CARGO_TARGET_DIR/release/examples/fibonacci

run() {                                   # usage: run <name> <flags...>
    local name=$1; shift
    local d=$OUT/$name
    mkdir -p "$d/configs" "$TRACE_ROOT/$name"
    rm -rf "$d/traces"
    ln -sfn "$TRACE_ROOT/$name" "$d/traces"
    cp -r "$WORK/configs/." "$d/configs/"
    ln -sfn "$WORK/thirdparty" "$d/thirdparty"
    echo "=== $name: $* ==="
    (cd "$d" && "$BIN" "$@" > stdout.txt 2>&1)
    rm -f "$TRACE_ROOT/$name"/*           # traces are large; keep scratch tidy
}

for t in 4 8 16 32 64; do run tiles_$t -r 8 -t $t; done
for r in 1 2 4 8 16 32; do run ram_$r -r $r -t 32; done
run only_ntt  -e 0
run only_hash -e 1

grep -H memory_system_cycles "$OUT"/*/fibonacci.log
