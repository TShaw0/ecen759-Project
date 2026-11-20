#!/bin/bash
#SBATCH --job-name=unizk-gpu-prof
#SBATCH --partition=gpu
#SBATCH --gres=gpu:a100:1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=64G
#SBATCH --time=01:00:00
#SBATCH --output=gpu-prof-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
# Submit from the UniZK directory:  sbatch gpu_prof.slurm
set -uo pipefail
cd "$SLURM_SUBMIT_DIR"
bash run_gpu_prof.sh
