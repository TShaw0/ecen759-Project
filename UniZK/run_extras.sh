#!/bin/bash
# run_extras.sh : extra UniZK experiments on FASTER (same layout as run_sweep.sh / run_sweep2.sh).
# Only NEW measurements; nothing here repeats a run we already have.
#
# Everything (Rust toolchain, crates, Ramsim deps, builds, traces) lives in $SCRATCH.
#   1. Login node (has internet):  bash run_extras.sh prepare        (no-op if already prepared)
#   2. Compute node:               sbatch extras.slurm [run <suite>]
# Results go to $REPO/extras/<name>/stdout.txt (and <app>.log for simulator runs).
#
# Suites:  bash run_extras.sh run <suite>
#   sha1     UniZK simulation of SHA-256 with ONE block (base + recursive)  -> Table 6, paper 12.6 ms  (~0.5 h)
#   kbw      NTT-only and hash-only at 16, 32, 64 DRAM channels              -> is NTT bandwidth-bound? (~1 h)
#   threads  CPU baselines at 8, 16, 32 threads (64 already measured)        -> explains CPU/speedup gap (~0.5 h)
#   profile  single-thread CPU Fibonacci with Plonky2's timing tree          -> paper Table 1 breakdown  (~5 min)
#   unit     cargo test of the artifact's 8 unit tests                       -> environment correctness  (~10 min)
#   all      everything above                                                (~3 h)
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

mode=${1:-run}
suite=${2:-all}
case "$mode" in
    prepare) ;;
    run)     case "$suite" in sha1|kbw|threads|profile|unit|all) ;;
                 *) echo "Unknown suite: $suite (sha1|kbw|threads|profile|unit|all)" >&2; exit 2 ;; esac ;;
    *)       echo "Usage: $0 [prepare | run [suite]]" >&2; exit 2 ;;
esac

: "${SCRATCH:?FASTER SCRATCH must be set}"
export CARGO_HOME="$SCRATCH/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
export RUSTUP_TOOLCHAIN=${UNIZK_RUST_TOOLCHAIN:-nightly-2025-02-01}
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[[ -d "$REPO/thirdparty/ramsim" ]] || { echo "Wrong REPO: $REPO" >&2; exit 1; }
WORK=${UNIZK_SWEEP_WORK:-$SCRATCH/unizk-sweep}     # same private source copy + builds as the sweeps
DEPS="$SCRATCH/unizk-deps"
TRACE_ROOT=${TRACE_ROOT:-$WORK/traces}
OUT=${EXTRAS_OUT:-$REPO/extras}

sync_source() {
    mkdir -p "$WORK"
    rsync -a --exclude=.git --exclude=target --exclude=traces --exclude=sweeps \
        --exclude=sweeps_followup --exclude=extras \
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
    printf '\nPreparation complete. Submit with:\nsbatch %q\n' "$REPO/extras.slurm"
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
    echo "Rust not installed in $SCRATCH. Run 'bash run_extras.sh prepare' on a login node first." >&2
    exit 1
fi
for dep in yaml-cpp spdlog argparse; do
    [[ -f "$DEPS/$dep/CMakeLists.txt" ]] || { echo "Missing $DEPS/$dep. Run prepare first." >&2; exit 1; }
done
[[ -f "$WORK/Cargo.lock" ]] || { echo "No fetched crates in $WORK. Run prepare first." >&2; exit 1; }
for tool in cargo rustc cmake g++ rsync flock taskset; do
    command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done

JOBS=${SLURM_CPUS_PER_TASK:-$(nproc)}
export CARGO_BUILD_JOBS=$JOBS
export CARGO_TARGET_DIR="$WORK/target"
export LD_LIBRARY_PATH="$WORK/thirdparty/ramsim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Examples needed by the selected suite.
APPS=()
want() { case "$suite" in "$1"|all) return 0 ;; *) return 1 ;; esac; }
want sha1    && APPS+=(sha256_starky sha256_starky_recursive)
want kbw     && APPS+=(fibonacci)
want threads && APPS+=(cpu_fibonacci cpu_fib_starky cpu_fac_starky cpu_sha256_starky cpu_aes_starky)
want profile && APPS+=(cpu_fibonacci_profile)

# Build under a lock (shared with run_sweep2.sh builds in the same $WORK).
(
    flock -x 9
    sync_source
    cd "$WORK"
    # The profile example is a copy of cpu_fibonacci that (a) logs at debug level and (b) calls
    # the prover with its own TimingTree and prints it. It lives only in $WORK, not in the repo.
    if want profile; then
        sed -e 's/LevelFilter::Info/LevelFilter::Debug/' \
            -e 's|let proof = data.prove(pw)?;|let mut timing = plonky2::util::timing::TimingTree::new("prove", log::Level::Debug); let proof = plonky2::plonk::prover::prove(\&data.prover_only, \&data.common, pw, \&mut timing)?; timing.print();|' \
            examples/cpu_fibonacci.rs > examples/cpu_fibonacci_profile.rs
        grep -q 'timing.print' examples/cpu_fibonacci_profile.rs \
            || { echo "Profile patch did not apply" >&2; rm -f examples/cpu_fibonacci_profile.rs; }
    fi
    if want sha1 || want kbw; then
        cmake -S thirdparty/ramsim -B thirdparty/ramsim/build -DCMAKE_BUILD_TYPE=Release \
            "-DFETCHCONTENT_SOURCE_DIR_YAML-CPP=$DEPS/yaml-cpp" \
            "-DFETCHCONTENT_SOURCE_DIR_SPDLOG=$DEPS/spdlog" \
            "-DFETCHCONTENT_SOURCE_DIR_ARGPARSE=$DEPS/argparse"
        cmake --build thirdparty/ramsim/build --parallel "$JOBS"
        [[ -x thirdparty/ramsim/build/ramulator2 ]] || { echo "ramulator2 was not built" >&2; exit 1; }
    fi
    for app in "${APPS[@]}"; do
        # A failed build of one example must not stop the others (the profile patch is the likeliest).
        cargo build --release --example "$app" || echo "BUILD FAILED for $app (that experiment will be skipped)" >&2
    done
) 9>"$SCRATCH/unizk-sweep-build.lock"
cd "$WORK"

run() {                                   # simulator run: [CHANNELS=<n>] run <app> <name> <args...>
    local app=$1 name=$2; shift 2
    local bin=$CARGO_TARGET_DIR/release/examples/$app
    local d=$OUT/$name
    [[ -x "$bin" ]] || { echo "Example $app was not built; skipping $name" >&2; return 0; }
    mkdir -p "$d/configs" "$TRACE_ROOT/$name"
    rm -rf "$d/traces"
    ln -sfn "$TRACE_ROOT/$name" "$d/traces"
    cp -r "$WORK/configs/." "$d/configs/"
    if [[ -n "${CHANNELS:-}" ]]; then
        sed -i -E "s/^([[:space:]]*channel:[[:space:]]*)[0-9]+/\1$CHANNELS/" "$d/configs/$app.yaml"
        grep -Eq "^[[:space:]]*channel:[[:space:]]*$CHANNELS\$" "$d/configs/$app.yaml" \
            || { echo "Could not set channel: $CHANNELS in $d/configs/$app.yaml" >&2; exit 1; }
    fi
    ln -sfn "$WORK/thirdparty" "$d/thirdparty"
    echo "=== $name ($app): $* ${CHANNELS:+[channels=$CHANNELS]} ==="
    (cd "$d" && "$bin" "$@" > stdout.txt 2>&1)
    rm -f "$TRACE_ROOT/$name"/*
}

# CPU runs are pinned to the first N CPUs this job may use; the examples size their thread pool
# from num_cpus::get(), which honours the affinity mask (the log line "Using N compute threads" confirms it).
ALLOWED=$(taskset -cp $$ | awk -F': ' '{print $2}')
first_cpus() {                            # first_cpus <n> -> comma list of the first n allowed CPUs
    local n=$1 out=() part a b i parts
    IFS=, read -ra parts <<<"$ALLOWED"
    for part in "${parts[@]}"; do
        a=${part%-*}; b=${part#*-}
        for ((i = a; i <= b; i++)); do out+=("$i"); done
    done
    ((${#out[@]} >= n)) || { echo "Job has only ${#out[@]} CPUs, need $n" >&2; return 1; }
    (IFS=,; echo "${out[*]:0:$n}")
}
cpu_run() {                               # cpu_run <name> <threads> <example> [args...]
    local name=$1 n=$2 app=$3; shift 3
    local bin=$CARGO_TARGET_DIR/release/examples/$app
    local d=$OUT/$name
    [[ -x "$bin" ]] || { echo "Example $app was not built; skipping $name" >&2; return 0; }
    mkdir -p "$d"
    echo "=== $name ($app) on $n CPU(s): $* ==="
    (cd "$d" && taskset -c "$(first_cpus "$n")" "$bin" "$@" > stdout.txt 2>&1)
    grep -hE "compute threads|prove.*took" "$d/stdout.txt" || true
}

suite_sha1() {
    run sha256_starky           sha1_base 1
    run sha256_starky_recursive sha1_rec  1
}
suite_kbw() {
    for c in 16 32 64; do
        CHANNELS=$c run fibonacci kbw_ntt_ch_$c  -r 8 -t 32 -e 0
        CHANNELS=$c run fibonacci kbw_hash_ch_$c -r 8 -t 32 -e 1
    done
}
suite_threads() {
    for n in 8 16 32; do
        cpu_run threads_fibonacci_$n   $n cpu_fibonacci
        cpu_run threads_fib_starky_$n  $n cpu_fib_starky
        cpu_run threads_fac_starky_$n  $n cpu_fac_starky
        cpu_run threads_sha256_126_$n  $n cpu_sha256_starky 126
        cpu_run threads_aes_starky_$n  $n cpu_aes_starky
    done
}
suite_profile() {
    cpu_run profile_fibonacci_1thread 1 cpu_fibonacci_profile
}
suite_unit() {
    mkdir -p "$OUT/unit"
    echo "=== unit tests ==="
    set +e
    timeout 3600 cargo test --release --lib > "$OUT/unit/stdout.txt" 2>&1
    echo "exit code: $?" | tee "$OUT/unit/exitcode.txt"
    set -e
    grep -E "^test |test result" "$OUT/unit/stdout.txt" || true
}

case "$suite" in
    sha1)    suite_sha1 ;;
    kbw)     suite_kbw ;;
    threads) suite_threads ;;
    profile) suite_profile ;;
    unit)    suite_unit ;;
    all)     suite_sha1; suite_kbw; suite_threads; suite_profile; suite_unit ;;
esac

echo; echo "---- simulator cycles ----"
grep -H memory_system_cycles "$OUT"/*/*.log 2>/dev/null || true
echo "---- CPU proof times ----"
grep -H "took" "$OUT"/*/stdout.txt 2>/dev/null || true
