#!/bin/bash
#SBATCH --job-name=unizk-gpu-diag
#SBATCH --partition=gpu
#SBATCH --gres=gpu:a100:1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=32
#SBATCH --mem=96G
#SBATCH --time=01:30:00
#SBATCH --output=gpu-diag-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
# Submit from the UniZK directory:  sbatch gpu_diag.slurm
set -euo pipefail
cd "$SLURM_SUBMIT_DIR"
bash run_gpu_diag.sh
