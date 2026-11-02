#!/bin/bash
# Run on a FASTER login node. Downloads only; compilation stays in Slurm.
set -euo pipefail
trap 'printf "Preparation failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
suite=${1:-all}
case "$suite" in
    all|cpu-starky) ;;
    -h|--help) echo "Usage: bash prepare_faster.sh [all|cpu-starky]"; exit 0 ;;
    *) echo "Usage: bash prepare_faster.sh [all|cpu-starky]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "Expected at most one suite argument" >&2; exit 2; }
export CARGO_HOME="${SCRATCH:?FASTER SCRATCH must be set}/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
export RUSTUP_TOOLCHAIN=${UNIZK_RUST_TOOLCHAIN:-nightly-2025-02-01}
# Prefer dependency versions supported by the selected older compiler.
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback
export CARGO_NET_OFFLINE=false
for tool in curl git rsync flock; do command -v "$tool" >/dev/null; done
mkdir -p "$CARGO_HOME" "$RUSTUP_HOME"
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

source_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
prepared=$(mktemp -d "$SCRATCH/unizk-prepared.XXXXXX")
echo "Preparing source in $prepared"
rsync -a --exclude=.git --exclude=target --exclude=traces --exclude='*.log' \
    --exclude=/Cargo.lock \
    --exclude='unizk-*.out' --exclude=thirdparty/ramsim/build \
    --exclude=thirdparty/ramsim/ext --exclude=thirdparty/ramsim/libramulator.so \
    "$source_dir/" "$prepared/"
cd "$prepared"
mkdir -p thirdparty/ramsim/ext
git clone --depth 1 --branch yaml-cpp-0.7.0 https://github.com/jbeder/yaml-cpp.git thirdparty/ramsim/ext/yaml-cpp
git clone --depth 1 --branch v1.11.0 https://github.com/gabime/spdlog.git thirdparty/ramsim/ext/spdlog
git clone --depth 1 --branch v2.9 https://github.com/p-ranav/argparse.git thirdparty/ramsim/ext/argparse

# Resolve and cache dependencies for both manifests used by the test suites.
# The original lockfile is excluded from this private copy so dependencies
# previously resolved with a newer Rust can be selected again for this build.
manifests=(configs/Cargo.toml)
if [[ "$suite" == all ]]; then manifests+=(configs/Cargo.toml.v0.1); fi
for manifest in "${manifests[@]}"; do
    cp "$manifest" Cargo.toml
    cargo fetch
done
cp configs/Cargo.toml Cargo.toml
cargo fetch
printf '\nPreparation complete. Submit with:\n'
printf 'cd %q\n' "$prepared"
printf 'UNIZK_RUST_TOOLCHAIN=%q sbatch faster.slurm %q\n' "$RUSTUP_TOOLCHAIN" "$suite"
