#!/bin/bash
#SBATCH --job-name=unizk-extras
#SBATCH --partition=cpu
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=32
#SBATCH --mem=96G
#SBATCH --time=05:00:00
#SBATCH --output=extras-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
#
# Submit from the UniZK directory, for example:
#   sbatch extras.slurm                  # everything (~3 h)
#   sbatch extras.slurm run sha1         # just the one-block SHA-256 simulation
#   sbatch extras.slurm run threads      # CPU thread-count sweep
# The thread sweep needs >= 32 CPUs in the job (it pins to the first 8/16/32).
set -euo pipefail
cd "$SLURM_SUBMIT_DIR"
if [[ $# -eq 0 ]]; then set -- run all; fi
bash run_extras.sh "$@"
