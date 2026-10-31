#!/bin/bash
# run_sweep2.sh : follow-up experiments for UniZK on FASTER (same layout as run_sweep.sh).
#
# Everything (Rust toolchain, crates, Ramsim deps, builds, traces) lives in $SCRATCH.
#   1. Login node (has internet):  bash run_sweep2.sh prepare        (no-op if already prepared)
#   2. Compute node:               sbatch sweep_followup.slurm [run <suite>] [one <app> <name> <flags...>]
# Results (stdout.txt, <app>.log per run) go to $REPO/sweeps_followup/<name>.
#
# Suites (Fibonacci), run with:  bash run_sweep2.sh run <suite>
#   base        sanity check: -r 8 -t 32 must reproduce 23,025,280 cycles          (~15 min)
#   kernels     VSA scaling of NTT-only (-e 0) and hash-only (-e 1), tiles 4..64    (~0.5 h)
#               -> tests which kernel stops scaling, and whether kernel cycles add up
#   scratchpad  scratchpad points not in sweep 1: 12, 20, 24, 48, 64 MB            (~1.5 h)
#               -> locates the optimum (sweep 1: 16 MB best, 32 MB worse than 8 MB)
#   dram        DRAM channel count 16, 32, 64, 128 (edits configs/<app>.yaml)       (~1 h)
#               -> tests whether the non-scalable 79% is memory-bound
#   all         base + kernels + scratchpad + dram                                  (~3-4 h)
#
# Single run of any app (use for the ~5 h MVM points, one job each):
#   bash run_sweep2.sh one <app> <name> [flags...]
#   e.g.  bash run_sweep2.sh one mvm mvm_tiles_16 -r 8 -t 16
#   Set CHANNELS=<n> in the environment to also change the DRAM channel count.
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

mode=${1:-run}
suite=${2:-all}
case "$mode" in
    prepare) ;;
    run)     case "$suite" in base|kernels|scratchpad|dram|all) ;;
                 *) echo "Unknown suite: $suite (base|kernels|scratchpad|dram|all)" >&2; exit 2 ;; esac ;;
    one)     [[ $# -ge 3 ]] || { echo "Usage: $0 one <app> <name> [flags...]" >&2; exit 2; } ;;
    *)       echo "Usage: $0 [prepare | run [suite] | one <app> <name> [flags...]]" >&2; exit 2 ;;
esac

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
OUT=${SWEEP_OUT:-$REPO/sweeps_followup}             # separate from sweep 1 (sweeps/)

# Copy the repo into $WORK. No --delete, so the Cargo.lock that `prepare`
# resolved for this toolchain survives later syncs.
sync_source() {
    mkdir -p "$WORK"
    rsync -a --exclude=.git --exclude=target --exclude=traces --exclude=sweeps \
        --exclude=sweeps_followup \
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
    printf '\nPreparation complete. Submit with:\nsbatch %q\n' "$REPO/sweep_followup.slurm"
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
    echo "Rust not installed in $SCRATCH. Run 'bash run_sweep2.sh prepare' on a login node first." >&2
    exit 1
fi
for dep in yaml-cpp spdlog argparse; do
    [[ -f "$DEPS/$dep/CMakeLists.txt" ]] || {
        echo "Missing $DEPS/$dep. Run 'bash run_sweep2.sh prepare' on a login node first." >&2
        exit 1
    }
done
[[ -f "$WORK/Cargo.lock" ]] || { echo "No fetched crates in $WORK. Run 'bash run_sweep2.sh prepare' first." >&2; exit 1; }
for tool in cargo rustc cmake g++ rsync flock; do
    command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done

JOBS=${SLURM_CPUS_PER_TASK:-$(nproc)}
export CARGO_BUILD_JOBS=$JOBS RAYON_NUM_THREADS=$JOBS OMP_NUM_THREADS=$JOBS
export CARGO_TARGET_DIR="$WORK/target"
export LD_LIBRARY_PATH="$WORK/thirdparty/ramsim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Apps this invocation needs (the `one` mode may be an app other than fibonacci).
if [[ "$mode" == one ]]; then APPS=("$2"); else APPS=(fibonacci); fi

# Build under a lock: several `one` jobs may start at the same time and must not
# rewrite the shared source copy or build directories concurrently.
(
    flock -x 9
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
    for app in "${APPS[@]}"; do
        cargo build --release --example "$app"
    done
) 9>"$SCRATCH/unizk-sweep-build.lock"
cd "$WORK"

run() {                                   # usage: [CHANNELS=<n>] run <app> <name> <flags...>
    local app=$1 name=$2; shift 2
    local bin=$CARGO_TARGET_DIR/release/examples/$app
    local d=$OUT/$name
    [[ -x "$bin" ]] || { echo "Example $app was not built" >&2; exit 1; }
    mkdir -p "$d/configs" "$TRACE_ROOT/$name"
    rm -rf "$d/traces"
    ln -sfn "$TRACE_ROOT/$name" "$d/traces"
    cp -r "$WORK/configs/." "$d/configs/"
    if [[ -n "${CHANNELS:-}" ]]; then     # DRAM channel count lives in the app's Ramsim YAML
        sed -i -E "s/^([[:space:]]*channel:[[:space:]]*)[0-9]+/\1$CHANNELS/" "$d/configs/$app.yaml"
        grep -Eq "^[[:space:]]*channel:[[:space:]]*$CHANNELS\$" "$d/configs/$app.yaml" \
            || { echo "Could not set channel: $CHANNELS in $d/configs/$app.yaml" >&2; exit 1; }
    fi
    ln -sfn "$WORK/thirdparty" "$d/thirdparty"
    echo "=== $name ($app): $* ${CHANNELS:+[channels=$CHANNELS]} ==="
    (cd "$d" && "$bin" "$@" > stdout.txt 2>&1)
    rm -f "$TRACE_ROOT/$name"/*           # traces are large; keep scratch tidy
}

expect() {                                # usage: expect <name> <app> <cycles>  (warns, never fails)
    local got
    got=$(grep -h memory_system_cycles "$OUT/$1/$2.log" 2>/dev/null | head -1 | awk '{print $2}')
    if [[ "$got" == "$3" ]]; then
        echo "  check OK: $1 = $3 cycles (matches an earlier run)"
    else
        echo "  CHECK MISMATCH: $1 = ${got:-none}, expected $3" >&2
    fi
}

suite_base() {
    run fibonacci base -r 8 -t 32
    expect base fibonacci 23025280
}
suite_kernels() {
    for t in 4 8 16 32 64; do run fibonacci ntt_tiles_$t  -r 8 -t $t -e 0; done
    for t in 4 8 16 32 64; do run fibonacci hash_tiles_$t -r 8 -t $t -e 1; done
    expect ntt_tiles_32  fibonacci 4365779      # = only_ntt in sweep 1
    expect hash_tiles_32 fibonacci 6791975      # = only_hash in sweep 1
}
suite_scratchpad() {
    for r in 12 20 24 48 64; do run fibonacci ram_$r -r $r -t 32; done
}
suite_dram() {
    for c in 16 32 64 128; do CHANNELS=$c run fibonacci dram_$c -r 8 -t 32; done
    expect dram_128 fibonacci 23025280          # 128 is the default, so this is a control
}

if [[ "$mode" == one ]]; then
    app=$2; name=$3; shift 3
    run "$app" "$name" "$@"
else
    case "$suite" in
        base)       suite_base ;;
        kernels)    suite_kernels ;;
        scratchpad) suite_scratchpad ;;
        dram)       suite_dram ;;
        all)        suite_base; suite_kernels; suite_scratchpad; suite_dram ;;
    esac
fi

grep -H memory_system_cycles "$OUT"/*/*.log
