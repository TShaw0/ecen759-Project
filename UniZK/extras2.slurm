#!/bin/bash
#SBATCH --job-name=unizk-extras2
#SBATCH --partition=cpu
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=64G
#SBATCH --time=06:00:00
#SBATCH --output=extras2-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
#
# Suites are independent, so submit several at once (the build is protected by a lock). Run `prepare` first on a login node.
#   sbatch extras2.slurm run other                                  # ~1 h
#   sbatch extras2.slurm run grid                                   # ~1.5 h
#   sbatch extras2.slurm run ramkernel                              # ~2 h
#   sbatch extras2.slurm run ramfine                                # ~1.5 h
#   sbatch --time=10:00:00 extras2.slurm run ecdsa                  # ~5 h
#   sbatch extras2.slurm run size                                   # ~2.5 h
#   sbatch --cpus-per-task=64 --mem=128G extras2.slurm run cpuvar   # ~0.5 h, needs all 64 cores
set -euo pipefail
cd "$SLURM_SUBMIT_DIR"
if [[ $# -eq 0 ]]; then echo "Usage: sbatch extras2.slurm run <suite>" >&2; exit 2; fi
bash run_extras2.sh "$@"
