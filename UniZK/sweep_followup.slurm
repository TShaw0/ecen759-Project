#!/bin/bash
#SBATCH --job-name=unizk-followup
#SBATCH --partition=cpu
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=64G
#SBATCH --time=04:00:00
#SBATCH --output=followup-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
#
# Submit from the UniZK directory, for example:
#   sbatch sweep_followup.slurm                         # run all   (~3-4 h)
#   sbatch sweep_followup.slurm run kernels             # one suite
#   sbatch --time=08:00:00 --mem=96G sweep_followup.slurm one mvm mvm_tiles_16 -r 8 -t 16
set -euo pipefail
cd "$SLURM_SUBMIT_DIR"
if [[ $# -eq 0 ]]; then set -- run all; fi
bash run_sweep2.sh "$@"
