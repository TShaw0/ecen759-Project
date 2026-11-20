#!/bin/bash
# run_extras2.sh : second round of extra UniZK experiments on FASTER (same layout as run_extras.sh).
# Only NEW measurements. Uses its OWN source copy and build ($SCRATCH/unizk-extras2*) because it patches the simulator.
#
#   1. Login node (internet):  bash run_extras2.sh prepare
#   2. Compute node:           sbatch extras2.slurm run <suite>      (suites are independent: submit several at once)
# Results go to $REPO/extras2/<name>/ (stdout.txt, and <app>.log for simulator runs).
#
# Simulator patch (applied only to the private copy, never to your repo):
#   -e 2  = enable only the "other" kernels (vector/polynomial ops, transposes, memcopies)    -> measures the remainder DIRECTLY
#   -e 3  = same, but with the transpose (layout) kernel disabled                              -> layout = (-e 2) - (-e 3)
#
# Suites                                                                                  est. time (single job)
#   other      -e 2 / -e 3 at several tiles and channels: direct remainder, poly vs layout   ~1 h
#   grid       hash-only, tiles {4..64} x channels {16,32,64}                                ~1.5 h
#   ramkernel  per-kernel scratchpad sweep (12..48 MB) with -e 0 / 1 / 2                     ~2 h
#   ramfine    full runs at 14,17-19,21-23 MB, plus 16/20/48 MB at 64 channels               ~1.5 h
#   ecdsa      second workload (needs the artifact's v0.1 Cargo.toml, separate build)        ~5 h
#   size       circuit size 2^18 / 2^22, FRI blowup 4 and 5, and ZK vs non-ZK config         ~2.5 h
#   cpuvar     CPU run-to-run variance (3 reps) and NUMA placement (one socket vs two)       ~0.5 h  (needs 64 CPUs)
#   cpurep     3 repeat CPU runs of Factorial, MVM, SHA-256, ECDSA, Image Crop (needs all CPUs)  ~0.5 h
#   faczkcpu   Factorial CPU, zero-knowledge on vs off, 3 reps each (needs all CPUs)           ~0.3 h
#   faczksim   Factorial simulator WITH zero-knowledge (not part of `all`; run with --time=16:00:00)  ~11 h
#   mechbase   "other" kernel (-e 2) at 17/18/19 MB: baseline for the scratchpad slow-region tests       ~0.3 h
#   mechmap    same kernel, 16/18/20/48 MB, with DRAM address mappers ChRaBaRoCo and MOP4CLXOR          ~1 h
#   mechpend   same, with the frontend pending-request limit raised from 16 to 64 and lowered to 4      ~1 h
#   mechorg    same, with the 8 Gb HBM2 organization (more rows per bank)                              ~0.6 h
#   (mech* suites test WHY the full run slows down between 17 and 18 MB; not part of `all`)
#   all        every suite above except faczkcpu/faczksim/mech*
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

mode=${1:-run}
suite=${2:-all}
case "$mode" in
    prepare) ;;
    run)     case "$suite" in other|grid|ramkernel|ramfine|ecdsa|size|cpuvar|cpurep|faczkcpu|faczksim|mechbase|mechmap|mechpend|mechorg|all) ;;
                 *) echo "Unknown suite: $suite (other|grid|ramkernel|ramfine|ecdsa|size|cpuvar|cpurep|faczkcpu|faczksim|mechbase|mechmap|mechpend|mechorg|all)" >&2; exit 2 ;; esac ;;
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
WORK=${UNIZK_EXTRAS2_WORK:-$SCRATCH/unizk-extras2}          # patched copy, current Cargo.toml (Plonky2 v0.2-style apps)
WORK_V01=${UNIZK_EXTRAS2_WORK_V01:-$SCRATCH/unizk-extras2-v01}   # patched copy, Cargo.toml.v0.1 (ecdsa/sha256/img_crop)
DEPS="$SCRATCH/unizk-deps"
TRACE_ROOT=${TRACE_ROOT:-$SCRATCH/unizk-extras2-traces}
OUT=${EXTRAS2_OUT:-$REPO/extras2}

sync_source() {                 # sync_source <dest> <cargo-toml-name>
    local dest=$1 toml=$2
    mkdir -p "$dest"
    rsync -a --exclude=.git --exclude=target --exclude=traces --exclude=sweeps \
        --exclude=sweeps_followup --exclude=extras --exclude=extras2 \
        --exclude='*.log' --exclude='*.out' --exclude=/Cargo.lock \
        --exclude=thirdparty/ramsim/build --exclude=thirdparty/ramsim/ext \
        --exclude=thirdparty/ramsim/libramulator.so \
        "$REPO/" "$dest/"
    cp "$dest/configs/$toml" "$dest/Cargo.toml"
}

if [[ "$mode" == prepare ]]; then
    export CARGO_NET_OFFLINE=false
    for tool in curl git rsync flock perl; do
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

    sync_source "$WORK"     Cargo.toml
    (cd "$WORK" && cargo fetch)
    sync_source "$WORK_V01" Cargo.toml.v0.1
    (cd "$WORK_V01" && cargo fetch)
    printf '\nPreparation complete. Submit suites with:\nsbatch %q run <suite>\n' "$REPO/extras2.slurm"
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
    echo "Rust not installed in $SCRATCH. Run 'bash run_extras2.sh prepare' on a login node first." >&2
    exit 1
fi
for dep in yaml-cpp spdlog argparse; do
    [[ -f "$DEPS/$dep/CMakeLists.txt" ]] || { echo "Missing $DEPS/$dep. Run prepare first." >&2; exit 1; }
done
[[ -f "$WORK/Cargo.lock" ]] || { echo "No fetched crates in $WORK. Run prepare first." >&2; exit 1; }
for tool in cargo rustc cmake g++ rsync flock taskset perl lscpu; do
    command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done

JOBS=${SLURM_CPUS_PER_TASK:-$(nproc)}
export CARGO_BUILD_JOBS=$JOBS
want() { case "$suite" in "$1"|all) return 0 ;; *) return 1 ;; esac; }

# ---- patches (applied to the private copies only) ----
patch_sim() {                   # patch_sim <dir>
    cd "$1"
    cat > src/config/enable_config.rs <<'RS'
pub struct EnableConfig {
    pub fft: bool,
    pub hash: bool,
    pub other: bool,
    pub transpose: bool,
}

pub static mut ENABLE_CONFIG: EnableConfig = EnableConfig {
    fft: true,
    hash: true,
    other: true,
    transpose: true,
};
RS
    perl -0pi -e 's/(                1 => \{\n                    ENABLE_CONFIG\.hash = true;\n                \}\n)/$1                2 => {\n                    ENABLE_CONFIG.other = true;\n                }\n                3 => {\n                    ENABLE_CONFIG.other = true;\n                    ENABLE_CONFIG.transpose = false;\n                }\n/' src/util.rs
    perl -0pi -e 's/if unsafe \{ ENABLE_CONFIG\.other \} \{\n            k\.init\(\);/if unsafe { ENABLE_CONFIG.other && ENABLE_CONFIG.transpose } {\n            k.init();/' src/kernel/transpose.rs
    grep -q 'ENABLE_CONFIG.transpose = false' src/util.rs \
        && grep -q 'other && ENABLE_CONFIG.transpose' src/kernel/transpose.rs \
        || { echo "Simulator patch did not apply in $1 (source changed?); -e 2/3 suites unavailable" >&2; return 1; }
}
mk_var() {                      # mk_var <src.rs> <dst.rs> <config-line-regex> <default-zk: true|false>
    local src=$1 dst=$2 pat=$3 def=$4
    sed -e 's#for _ in 0\.\.(1 << 20) - 1 {#for _ in 0..(1usize << std::env::var("FIB_LOG_STEPS").ok().and_then(|v| v.parse::<usize>().ok()).unwrap_or(20)) - 1 {#' \
        -e "s#$pat#let mut config = if std::env::var(\"FIB_ZK\").map(|v| v == \"1\").unwrap_or($def) { CircuitConfig::standard_recursion_zk_config() } else { CircuitConfig::standard_recursion_config() }; if let std::result::Result::Ok(r) = std::env::var(\"FRI_RATE_BITS\") { config.fri_config.rate_bits = r.parse().unwrap(); config.fri_config.num_query_rounds = std::env::var(\"FRI_QUERIES\").unwrap().parse().unwrap(); }#" \
        "$src" > "$dst"
    grep -q 'FIB_LOG_STEPS' "$dst" && grep -q 'FRI_RATE_BITS' "$dst" \
        || { echo "Variant patch failed for $src" >&2; rm -f "$dst"; return 1; }
}

mk_fac_var() {                  # mk_fac_var <src.rs> <dst.rs> <config-regex> <replacement-config-expr>
    local src=$1 dst=$2 pat=$3 repl=$4
    sed -e "s#$pat#$repl#" "$src" > "$dst"
    grep -q 'FAC_ZK' "$dst" || { echo "Factorial variant patch failed for $src" >&2; rm -f "$dst"; return 1; }
}

APPS=(); APPS_V01=()
want other     && APPS+=(fibonacci)
want grid      && APPS+=(fibonacci)
want ramkernel && APPS+=(fibonacci)
want ramfine   && APPS+=(fibonacci)
want size      && APPS+=(fibonacci_var cpu_fibonacci_var)
want cpuvar    && APPS+=(cpu_fibonacci cpu_fib_starky)
want ecdsa     && APPS_V01+=(ecdsa)
want mechbase  && APPS+=(fibonacci)
want mechmap   && APPS+=(fibonacci)
want mechpend  && APPS+=(fibonacci)
want mechorg   && APPS+=(fibonacci)
want faczkcpu  && APPS+=(cpu_factorial_var)
want faczksim  && APPS+=(factorial_var)
want cpurep    && APPS+=(cpu_factorial cpu_mvm)
want cpurep    && APPS_V01+=(cpu_sha256 cpu_ecdsa cpu_img_crop)

build_tree() {                  # build_tree <dir> <toml> <apps...>
    local dir=$1 toml=$2; shift 2
    (( $# )) || return 0
    sync_source "$dir" "$toml"
    ( patch_sim "$dir" ) || true
    if [[ " $* " == *" fibonacci_var "* ]]; then
        ( cd "$dir" && mk_var examples/fibonacci.rs     examples/fibonacci_var.rs     'let config = CircuitConfig::standard_recursion_config();'    false ) || true
        ( cd "$dir" && mk_var examples/cpu_fibonacci.rs examples/cpu_fibonacci_var.rs 'let config = CircuitConfig::standard_recursion_zk_config();' true  ) || true
    fi
    if [[ " $* " == *" factorial_var "* ]]; then
        ( cd "$dir" && mk_fac_var examples/factorial.rs examples/factorial_var.rs '\.\.CircuitConfig::standard_recursion_config()' '..(if std::env::var("FAC_ZK").map(|v| v == "1").unwrap_or(false) { CircuitConfig::standard_recursion_zk_config() } else { CircuitConfig::standard_recursion_config() })' ) || true
    fi
    if [[ " $* " == *" cpu_factorial_var "* ]]; then
        ( cd "$dir" && mk_fac_var examples/cpu_factorial.rs examples/cpu_factorial_var.rs 'let config = CircuitConfig::standard_recursion_zk_config();' 'let config = if std::env::var("FAC_ZK").map(|v| v == "0").unwrap_or(false) { CircuitConfig::standard_recursion_config() } else { CircuitConfig::standard_recursion_zk_config() };' ) || true
    fi
    cd "$dir"
    export CARGO_TARGET_DIR="$dir/target"
    if [[ " $* " == *" fibonacci "* || " $* " == *" fibonacci_var "* || " $* " == *" factorial_var "* || " $* " == *" ecdsa "* ]]; then
        cmake -S thirdparty/ramsim -B thirdparty/ramsim/build -DCMAKE_BUILD_TYPE=Release \
            "-DFETCHCONTENT_SOURCE_DIR_YAML-CPP=$DEPS/yaml-cpp" \
            "-DFETCHCONTENT_SOURCE_DIR_SPDLOG=$DEPS/spdlog" \
            "-DFETCHCONTENT_SOURCE_DIR_ARGPARSE=$DEPS/argparse"
        cmake --build thirdparty/ramsim/build --parallel "$JOBS"
        [[ -x thirdparty/ramsim/build/ramulator2 ]] || { echo "ramulator2 was not built" >&2; exit 1; }
    fi
    local app
    for app in "$@"; do
        cargo build --release --example "$app" || echo "BUILD FAILED for $app (that experiment will be skipped)" >&2
    done
}
(
    flock -x 9
    # the same app name must not be built twice in one tree
    mapfile -t uniq_apps < <(printf '%s\n' "${APPS[@]}" | awk 'NF && !s[$0]++')
    build_tree "$WORK" Cargo.toml "${uniq_apps[@]}"
    build_tree "$WORK_V01" Cargo.toml.v0.1 "${APPS_V01[@]}"
) 9>"$SCRATCH/unizk-extras2-build.lock"

mkdir -p "$OUT"

# ---- runners ----
run() {                         # [TREE=<dir>] [CHANNELS=<n>] [CFG=<yaml app>] run <app> <name> <args...>   (simulator)
    local app=$1 name=$2; shift 2
    local tree=${TREE:-$WORK} cfg=${CFG:-$app}
    local bin=$tree/target/release/examples/$app
    local d=$OUT/$name
    [[ -x "$bin" ]] || { echo "Example $app was not built; skipping $name" >&2; return 0; }
    grep -qs memory_system_cycles "$d"/*.log && { echo "=== $name already done; skipping ==="; return 0; }
    mkdir -p "$d/configs" "$TRACE_ROOT/$name"
    rm -rf "$d/traces"
    ln -sfn "$TRACE_ROOT/$name" "$d/traces"
    cp -r "$tree/configs/." "$d/configs/"
    if [[ -n "${CHANNELS:-}" ]]; then
        sed -i -E "s/^([[:space:]]*channel:[[:space:]]*)[0-9]+/\1$CHANNELS/" "$d/configs/$cfg.yaml"
        grep -Eq "^[[:space:]]*channel:[[:space:]]*$CHANNELS\$" "$d/configs/$cfg.yaml" \
            || { echo "Could not set channel: $CHANNELS in $d/configs/$cfg.yaml" >&2; return 1; }
    fi
    if [[ -n "${CFG_SED:-}" ]]; then   # generic config edit for mechanism tests: CFG_SED=<sed -E expr> CFG_EXPECT=<grep -E pattern that must match afterwards>
        sed -i -E "$CFG_SED" "$d/configs/$cfg.yaml"
        grep -Eq "${CFG_EXPECT:?CFG_EXPECT required with CFG_SED}" "$d/configs/$cfg.yaml" \
            || { echo "Config edit '$CFG_SED' did not produce '$CFG_EXPECT' in $d/configs/$cfg.yaml" >&2; return 1; }
    fi
    ln -sfn "$tree/thirdparty" "$d/thirdparty"
    echo "=== $name ($app): $* ${CHANNELS:+[channels=$CHANNELS]} ==="
    # A failed run is reported and skipped so the rest of the suite still finishes.
    ( cd "$d" && LD_LIBRARY_PATH="$tree/thirdparty/ramsim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$bin" "$@" > stdout.txt 2>&1 ) \
        || echo "RUN FAILED: $name (see $d/stdout.txt)" >&2
    rm -f "$TRACE_ROOT/$name"/*
    grep -H memory_system_cycles "$d"/*.log 2>/dev/null || true
}

ALLOWED=$(taskset -cp $$ | awk -F': ' '{print $2}')
expand_allowed() {              # one allowed CPU per line
    local part a b i parts
    IFS=, read -ra parts <<<"$ALLOWED"
    for part in "${parts[@]}"; do
        a=${part%-*}; b=${part#*-}
        for ((i = a; i <= b; i++)); do echo "$i"; done
    done
}
mapfile -t ALLOWED_ARR < <(expand_allowed)
first_cpus() {                  # first_cpus <n> -> comma list
    ((${#ALLOWED_ARR[@]} >= $1)) || { echo "Job has only ${#ALLOWED_ARR[@]} CPUs, need $1" >&2; return 1; }
    (IFS=,; echo "${ALLOWED_ARR[*]:0:$1}")
}
node_cpus() {                   # node_cpus <numa-node> -> allowed CPUs on that node, one per line
    lscpu -p=CPU,NODE | awk -F, -v n="$1" '!/^#/ && $2==n {print $1}' | grep -x -F -f <(printf '%s\n' "${ALLOWED_ARR[@]}") || true
}
cpu_run() {                     # cpu_run <name> <cpulist> <example> [args...]
    local name=$1 list=$2 app=$3; shift 3
    local bin=${CPU_TREE:-$WORK}/target/release/examples/$app
    local d=$OUT/$name
    [[ -x "$bin" ]] || { echo "Example $app was not built; skipping $name" >&2; return 0; }
    mkdir -p "$d"
    echo "=== $name ($app) on CPUs $list: $* ==="
    ( cd "$d" && taskset -c "$list" "$bin" "$@" > stdout.txt 2>&1 ) || echo "RUN FAILED: $name" >&2
    grep -hE "compute threads|Number of CPUs|prove.*took" "$d/stdout.txt" || true
}

suite_other() {
    for t in 4 32 64; do run fibonacci other_t$t -r 8 -t $t -e 2; done
    run fibonacci nolayout_t32 -r 8 -t 32 -e 3
    for c in 16 32 64; do CHANNELS=$c run fibonacci other_ch$c -r 8 -t 32 -e 2; done
    CHANNELS=64 run fibonacci nolayout_ch64 -r 8 -t 32 -e 3
}
suite_grid() {
    for c in 16 32 64; do
        for t in 4 8 16 32 64; do CHANNELS=$c run fibonacci grid_hash_ch${c}_t$t -r 8 -t $t -e 1; done
    done
}
suite_ramkernel() {
    for r in 12 16 20 24 32 48; do
        for e in 0 1 2; do run fibonacci rk_e${e}_ram$r -r $r -t 32 -e $e; done
    done
}
suite_ramfine() {
    for r in 14 17 18 19 21 22 23; do run fibonacci rf_ram$r -r $r -t 32; done
    for r in 16 20 48; do CHANNELS=64 run fibonacci rf_ch64_ram$r -r $r -t 32; done
}
suite_ecdsa() {
    export TREE=$WORK_V01
    run ecdsa ecdsa_full_t32 -r 8 -t 32
    run ecdsa ecdsa_ntt_t32   -r 8 -t 32 -e 0
    run ecdsa ecdsa_hash_t32  -r 8 -t 32 -e 1
    run ecdsa ecdsa_other_t32 -r 8 -t 32 -e 2
    run ecdsa ecdsa_hash_t4   -r 8 -t 4  -e 1
    run ecdsa ecdsa_hash_t64  -r 8 -t 64 -e 1
    run ecdsa ecdsa_full_t4   -r 8 -t 4
    run ecdsa ecdsa_full_t64  -r 8 -t 64
    CHANNELS=16 run ecdsa ecdsa_full_ch16 -r 8 -t 32
    CHANNELS=64 run ecdsa ecdsa_full_ch64 -r 8 -t 32
    unset TREE
}
suite_size() {
    # Circuit size (CPU: all cores; simulator: default config). Defaults are 2^20 steps, rate_bits 3, 28 queries.
    for s in 18 22; do
        FIB_LOG_STEPS=$s run fibonacci_var size_steps${s}_sim -r 8 -t 32
        FIB_LOG_STEPS=$s cpu_run size_steps${s}_cpu "$(first_cpus "${#ALLOWED_ARR[@]}")" cpu_fibonacci_var
    done
    # FRI blowup 2^4 / 2^5, queries chosen to keep about 100 bits (rate_bits x queries + 16 = 100 / 101).
    FRI_RATE_BITS=4 FRI_QUERIES=21 run fibonacci_var size_rate4_sim -r 8 -t 32
    FRI_RATE_BITS=4 FRI_QUERIES=21 cpu_run size_rate4_cpu "$(first_cpus "${#ALLOWED_ARR[@]}")" cpu_fibonacci_var
    FRI_RATE_BITS=5 FRI_QUERIES=17 run fibonacci_var size_rate5_sim -r 8 -t 32
    FRI_RATE_BITS=5 FRI_QUERIES=17 cpu_run size_rate5_cpu "$(first_cpus "${#ALLOWED_ARR[@]}")" cpu_fibonacci_var
    # Zero-knowledge: the artifact's CPU Fibonacci uses the ZK config, its simulator example does not.
    FIB_ZK=1 run fibonacci_var size_zk_sim -r 8 -t 32
    FIB_ZK=0 cpu_run size_nozk_cpu "$(first_cpus "${#ALLOWED_ARR[@]}")" cpu_fibonacci_var
    # Reference points at the defaults with the same binaries, so ratios are like for like.
    run fibonacci_var size_default_sim -r 8 -t 32
    cpu_run size_default_cpu "$(first_cpus "${#ALLOWED_ARR[@]}")" cpu_fibonacci_var
}
suite_cpuvar() {
    local all; all=$(first_cpus "${#ALLOWED_ARR[@]}")
    for i in 1 2 3; do
        cpu_run var_fibonacci_$i   "$all" cpu_fibonacci
        cpu_run var_fib_starky_$i  "$all" cpu_fib_starky
    done
    mapfile -t n0 < <(node_cpus 0); mapfile -t n1 < <(node_cpus 1)
    if (( ${#n0[@]} >= 32 && ${#n1[@]} >= 16 )); then
        local one two
        one=$(IFS=,; echo "${n0[*]:0:32}")
        two=$(IFS=,; echo "${n0[*]:0:16},${n1[*]:0:16}")
        for i in 1 2 3; do
            cpu_run numa_one_socket_fibonacci_$i  "$one" cpu_fibonacci
            cpu_run numa_two_socket_fibonacci_$i  "$two" cpu_fibonacci
            cpu_run numa_one_socket_fib_starky_$i "$one" cpu_fib_starky
            cpu_run numa_two_socket_fib_starky_$i "$two" cpu_fib_starky
        done
    else
        echo "Need 32 allowed CPUs on NUMA node 0 and 16 on node 1 (request 64 CPUs); skipping NUMA runs" >&2
    fi
    lscpu > "$OUT/lscpu.txt"
}

mech_variant() {                # mech_variant <tag> <sed-expr> <expect-pattern>
    local tag=$1 sedx=$2 expect=$3 r
    for r in 16 18 20 48; do
        CFG_SED="$sedx" CFG_EXPECT="$expect" run fibonacci mech_${tag}_e2_ram$r -r $r -t 32 -e 2
    done
}
suite_mechbase() { for r in 17 18 19; do run fibonacci mech_base_e2_ram$r -r $r -t 32 -e 2; done; }
suite_mechmap() {
    mech_variant mapChRaBaRoCo 's/^([[:space:]]*impl:[[:space:]]*)RoBaRaCoCh/\1ChRaBaRoCo/' '^[[:space:]]*impl:[[:space:]]*ChRaBaRoCo'
    mech_variant mapMOP4CLXOR  's/^([[:space:]]*impl:[[:space:]]*)RoBaRaCoCh/\1MOP4CLXOR/'  '^[[:space:]]*impl:[[:space:]]*MOP4CLXOR'
}
suite_mechpend() {
    mech_variant pend64 's/^([[:space:]]*maxPendEntry:[[:space:]]*)16/\164/' '^[[:space:]]*maxPendEntry:[[:space:]]*64'
    mech_variant pend4  's/^([[:space:]]*maxPendEntry:[[:space:]]*)16/\14/'  '^[[:space:]]*maxPendEntry:[[:space:]]*4$'
}
suite_mechorg() {
    mech_variant org8Gb 's/^([[:space:]]*preset:[[:space:]]*)HBM2_4Gb/\1HBM2_8Gb/' '^[[:space:]]*preset:[[:space:]]*HBM2_8Gb'
}
suite_faczkcpu() {
    local all i; all=$(first_cpus "${#ALLOWED_ARR[@]}")
    for i in 1 2 3; do
        FAC_ZK=0 cpu_run faczk_cpu_off_$i "$all" cpu_factorial_var
        FAC_ZK=1 cpu_run faczk_cpu_on_$i  "$all" cpu_factorial_var
    done
}
suite_faczksim() {
    FAC_ZK=1 run factorial_var faczk_sim_on -r 8 -t 32
}
suite_cpurep() {
    local all; all=$(first_cpus "${#ALLOWED_ARR[@]}")
    local i
    for i in 1 2 3; do
        cpu_run rep_factorial_$i "$all" cpu_factorial
        cpu_run rep_mvm_$i       "$all" cpu_mvm
        CPU_TREE=$WORK_V01 cpu_run rep_sha256_$i   "$all" cpu_sha256
        CPU_TREE=$WORK_V01 cpu_run rep_ecdsa_$i    "$all" cpu_ecdsa
        mkdir -p "$OUT/rep_img_crop_$i" && cp "$REPO/random_color.png" "$OUT/rep_img_crop_$i/"   # cpu_img_crop reads ./random_color.png
        CPU_TREE=$WORK_V01 cpu_run rep_img_crop_$i "$all" cpu_img_crop
    done
    lscpu > "$OUT/lscpu_cpurep.txt"
}

case "$suite" in
    other)     suite_other ;;
    grid)      suite_grid ;;
    ramkernel) suite_ramkernel ;;
    ramfine)   suite_ramfine ;;
    ecdsa)     suite_ecdsa ;;
    size)      suite_size ;;
    cpuvar)    suite_cpuvar ;;
    cpurep)    suite_cpurep ;;
    faczkcpu)  suite_faczkcpu ;;
    mechbase)  suite_mechbase ;;
    mechmap)   suite_mechmap ;;
    mechpend)  suite_mechpend ;;
    mechorg)   suite_mechorg ;;
    faczksim)  suite_faczksim ;;
    all)       suite_other; suite_grid; suite_ramkernel; suite_ramfine; suite_size; suite_cpuvar; suite_cpurep; suite_ecdsa ;;
esac

echo; echo "---- simulator cycles ----"
grep -H memory_system_cycles "$OUT"/*/*.log 2>/dev/null || true
echo "---- CPU proof times ----"
grep -H "took" "$OUT"/*/stdout.txt 2>/dev/null || true
