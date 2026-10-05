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
# Submit from UniZK: sbatch --account=YOUR_ALLOCATION faster.slurm [all|cpu|plonky2|starky|unit]
set -euo pipefail
trap 'printf "FAILED at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

suite=${1:-all}
case "$suite" in all|cpu|plonky2|starky|unit) ;; *) echo "Unknown suite: $suite" >&2; exit 2 ;; esac

# Override these module names after checking `module spider` on FASTER.
module purge
module load "${UNIZK_GCC_MODULE:-GCC/11.3.0}"
module load "${UNIZK_CMAKE_MODULE:-CMake}"
export CARGO_HOME="${SCRATCH:?FASTER SCRATCH must be set}/cargo"
export RUSTUP_HOME="$SCRATCH/rustup"
export PATH="$CARGO_HOME/bin:$PATH"
export RUSTUP_TOOLCHAIN=${UNIZK_RUST_TOOLCHAIN:-nightly}

# Share the scratch installation between jobs. Lock setup so simultaneous
# submissions cannot install into the same directories at the same time.
command -v flock >/dev/null || { echo "Missing prerequisite: flock" >&2; exit 1; }
mkdir -p "$CARGO_HOME" "$RUSTUP_HOME"
(
    flock -x 9
    if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
        echo "Installing minimal Rust toolchain $RUSTUP_TOOLCHAIN in $SCRATCH"
        command -v curl >/dev/null || { echo "Missing prerequisite: curl" >&2; exit 1; }
        installer=$(mktemp "$SCRATCH/unizk-rustup.XXXXXX")
        trap 'rm -f -- "$installer"' EXIT
        curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs -o "$installer"
        sh "$installer" -y --profile minimal --default-toolchain "$RUSTUP_TOOLCHAIN" --no-modify-path
    fi
    if ! rustup run "$RUSTUP_TOOLCHAIN" rustc --version >/dev/null 2>&1; then
        echo "Installing missing toolchain: $RUSTUP_TOOLCHAIN"
        rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
    fi
) 9>"$SCRATCH/unizk-rustup.lock"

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

cmake -S thirdparty/ramsim -B thirdparty/ramsim/build -DCMAKE_BUILD_TYPE=Release 2>&1 | tee logs/cmake.log
cmake --build thirdparty/ramsim/build --parallel "$SLURM_CPUS_PER_TASK" 2>&1 | tee logs/build.log

# Run library tests separately: examples require different Cargo manifests.
# Serial test execution avoids collisions between tests that write trace files.
if [[ "$suite" == all || "$suite" == unit ]]; then
    cp configs/Cargo.toml Cargo.toml
    cargo test --release --lib -- --test-threads=1 2>&1 | tee logs/unit.log
fi
for name in cpu plonky2 starky; do
    if [[ "$suite" == all || "$suite" == "$name" ]]; then
        # -e makes failures stop the suite; pipefail propagates them through tee.
        bash -e -o pipefail "run_${name}_test.sh" 2>&1 | tee "logs/$name.log"
    fi
done
printf 'Completed %s. Results: %s\n' "$suite" "$run_dir"
date
