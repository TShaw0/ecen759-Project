#!/bin/bash
# run_sweep.sh : Fibonacci parameter sweep for UniZK
# Save in the UniZK repo root. If using sbatch, cd into UniZK before submitting.
set -e

SCR=${SCR:-/scratch/user/$USER}
export RUSTUP_HOME=$SCR/rustup
export CARGO_HOME=$SCR/cargo
export PATH=$CARGO_HOME/bin:$PATH
export CARGO_NET_OFFLINE=true             # compute nodes: use the pre-fetched crates
command -v cargo >/dev/null || { echo "cargo not found in $CARGO_HOME; run setup_rust.sh on a login node"; exit 1; }

REPO=${SLURM_SUBMIT_DIR:-$(cd "$(dirname "$0")" && pwd)}
[ -d "$REPO/thirdparty/ramsim" ] || { echo "Wrong REPO: $REPO"; exit 1; }

# Optional: put trace files somewhere else on scratch, e.g.
#   TRACE_ROOT=$SCR/unizk_traces
TRACE_ROOT=${TRACE_ROOT:-}

cd "$REPO"
cp configs/Cargo.toml Cargo.toml
cargo build --release --example fibonacci
BIN=$REPO/target/release/examples/fibonacci

run() {                                   # usage: run <name> <flags...>
  name=$1; shift
  d=$REPO/sweeps/$name
  mkdir -p "$d"
  if [ -n "$TRACE_ROOT" ]; then
    mkdir -p "$TRACE_ROOT/$name"
    rm -rf "$d/traces"
    ln -s "$TRACE_ROOT/$name" "$d/traces"
  else
    mkdir -p "$d/traces"
  fi
  cp -r "$REPO/configs" "$d/configs"
  ln -sfn "$REPO/thirdparty" "$d/thirdparty"
  (cd "$d" && "$BIN" "$@" > stdout.txt 2>&1)
  rm -f "$d"/traces/*                     # traces are large; keep scratch tidy
}

for t in 4 8 16 32 64; do run tiles_$t -r 8 -t $t; done
for r in 1 2 4 8 16 32; do run ram_$r -r $r -t 32; done
run only_ntt  -e 0
run only_hash -e 1

grep -H memory_system_cycles "$REPO"/sweeps/*/fibonacci.log
