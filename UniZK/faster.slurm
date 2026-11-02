#!/bin/bash
#SBATCH --job-name=ECEN-426-Project
#SBATCH --partition=cpu
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=64
#SBATCH --mem=248G
#SBATCH --time=24:00:00
#SBATCH --output=unizk-%j.out
#SBATCH --account=142702803503

# FASTER: https://hprc.tamu.edu/kb/User-Guides/FASTER/Batch/
# Submit from prepared UniZK: sbatch faster.slurm [all|cpu|cpu-starky|plonky2|starky|unit|remaining]
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

suite=${1:-all}
case "$suite" in all|cpu|cpu-starky|plonky2|starky|unit|remaining) ;; *) echo "Unknown suite: $suite" >&2; exit 2 ;; esac

# Override these module names after checking `module spider` on FASTER.
module purge
module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}"
module load "${UNIZK_CMAKE_MODULE:-CMake}"
export CARGO_HOME="${SCRATCH:?FASTER SCRATCH must be set}/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
# Dated nightly avoids the compiler crash seen with 2026-10-04 nightly.
export RUSTUP_TOOLCHAIN=${UNIZK_RUST_TOOLCHAIN:-nightly-2025-02-01}
export CARGO_RESOLVER_INCOMPATIBLE_RUST_VERSIONS=fallback
export RUSTUP_AUTO_INSTALL=0
export CARGO_NET_OFFLINE=true
if [[ ! -x "$CARGO_HOME/bin/rustup" ]] || ! rustup run "$RUSTUP_TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    echo "Run bash prepare_faster.sh on the login node before submitting this job." >&2
    exit 1
fi

export CARGO_BUILD_JOBS="$SLURM_CPUS_PER_TASK"
export RAYON_NUM_THREADS="$SLURM_CPUS_PER_TASK"
export OMP_NUM_THREADS="$SLURM_CPUS_PER_TASK"
for tool in cargo rustc cmake g++ rsync; do
    command -v "$tool" >/dev/null || { echo "Missing prerequisite: $tool" >&2; exit 1; }
done

# The upstream scripts overwrite Cargo.toml and remove traces. Give each job
# its own complete source copy, fresh build directory, and persistent results.
source_dir=${UNIZK_SOURCE_DIR:-$SLURM_SUBMIT_DIR}
[[ -f "$source_dir/run_cpu_test.sh" ]] || { echo "Submit from UniZK or set UNIZK_SOURCE_DIR" >&2; exit 1; }
run_root=${UNIZK_RUN_ROOT:-${SCRATCH:?FASTER SCRATCH must be set}/unizk-runs}
mkdir -p "$run_root"
run_dir="$run_root/$SLURM_JOB_ID"
mkdir "$run_dir"
printf 'Suite: %s\nResults and working copy: %s\n' "$suite" "$run_dir"
rsync -a --exclude=.git --exclude=target --exclude=traces --exclude='*.log' \
    --exclude='unizk-*.out' --exclude=thirdparty/ramsim/build \
    --exclude=thirdparty/ramsim/libramulator.so "$source_dir/" "$run_dir/"
cd "$run_dir"
mkdir -p traces logs
export CARGO_TARGET_DIR="$run_dir/target"
export LD_LIBRARY_PATH="$run_dir/thirdparty/ramsim${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Normalize existing Windows checkout scripts in the private copy only.
sed -i 's/\r$//' run_cpu_test.sh run_plonky2_test.sh run_starky_test.sh
{ date; hostname; module list; rustc --version; cargo --version; g++ --version; cmake --version; } > logs/environment.log 2>&1

for dep in yaml-cpp spdlog argparse; do
    [[ -f "thirdparty/ramsim/ext/$dep/CMakeLists.txt" ]] || {
        echo "Missing cached $dep. Run bash prepare_faster.sh on the login node, then submit from its prepared directory." >&2
        exit 1
    }
done
cmake -S thirdparty/ramsim -B thirdparty/ramsim/build -DCMAKE_BUILD_TYPE=Release \
    "-DFETCHCONTENT_SOURCE_DIR_YAML-CPP=$run_dir/thirdparty/ramsim/ext/yaml-cpp" \
    "-DFETCHCONTENT_SOURCE_DIR_SPDLOG=$run_dir/thirdparty/ramsim/ext/spdlog" \
    "-DFETCHCONTENT_SOURCE_DIR_ARGPARSE=$run_dir/thirdparty/ramsim/ext/argparse" \
    2>&1 | tee logs/cmake.log
cmake --build thirdparty/ramsim/build --parallel "$SLURM_CPUS_PER_TASK" 2>&1 | tee logs/build.log

# Library unit tests are opt-in; all runs the three application suites only.
# Serial test execution avoids collisions between tests that write trace files.
if [[ "$suite" == cpu-starky ]]; then
    cp configs/Cargo.toml Cargo.toml
    for example in cpu_aes_starky cpu_fib_starky cpu_fac_starky; do
        cargo run -r --example "$example" 2>&1 | tee "logs/$example.log"
    done
    for blocks in 126 1; do
        cargo run -r --example cpu_sha256_starky -- "$blocks" 2>&1 | tee "logs/cpu_sha256_starky_${blocks}_block.log"
    done
fi
if [[ "$suite" == unit ]]; then
    cp configs/Cargo.toml Cargo.toml
    cargo test --release --lib -- --test-threads=1 2>&1 | tee logs/unit.log
fi
if [[ "$suite" == remaining ]]; then
    # Workloads not completed by job 3197669. Restart SHA-256 from scratch;
    # the simulator has no checkpoint-resume support in this workflow.
    cp configs/Cargo.toml.v0.1 Cargo.toml
    for example in sha256 ecdsa img_crop; do
        cargo run -r --example "$example" 2>&1 | tee "logs/$example-run.log"
        trace_name=$example
        if [[ "$example" == img_crop ]]; then trace_name=crop; fi
        rm -f -- "traces/$trace_name.bin" "traces/$trace_name.txt"
    done
    cargo clean
fi
for name in cpu plonky2 starky; do
    if [[ "$suite" == all || "$suite" == "$name" || ( "$suite" == remaining && "$name" == starky ) ]]; then
        # -e makes failures stop the suite; pipefail propagates them through tee.
        bash -e -o pipefail "run_${name}_test.sh" 2>&1 | tee "logs/$name.log"
    fi
done
printf 'Completed %s. Results: %s\n' "$suite" "$run_dir"
date
