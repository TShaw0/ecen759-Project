#!/bin/bash
# run_sweep.sh : Fibonacci parameter sweep for UniZK
set -e
REPO=/scratch/user/$USER/UniZK        # change if your clone is elsewhere

cd $REPO
cp configs/Cargo.toml Cargo.toml
cargo build --release --example fibonacci
BIN=$REPO/target/release/examples/fibonacci

run() {                               # usage: run <name> <flags...>
  name=$1; shift
  d=$REPO/sweeps/$name
  mkdir -p $d/traces
  cp -r $REPO/configs $d/configs
  ln -sfn $REPO/thirdparty $d/thirdparty
  (cd $d && $BIN "$@" > stdout.txt 2>&1)
  rm -f $d/traces/*                   # traces are large; protects your quota
}

for t in 4 8 16 32 64; do run tiles_$t -r 8 -t $t; done
for r in 1 2 4 8 16 32; do run ram_$r -r $r -t 32; done
run only_ntt  -e 0
run only_hash -e 1

grep -H memory_system_cycles sweeps/*/fibonacci.log
