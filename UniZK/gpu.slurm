#!/bin/bash
#SBATCH --job-name=unizk-gpu
#SBATCH --partition=gpu
#SBATCH --gres=gpu:a100:1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=64G
#SBATCH --time=02:00:00
#SBATCH --output=gpu-%j.out
# Copy your "#SBATCH --account=..." line from sweep.slurm here if FASTER requires one.
# If "gpu:a100:1" is rejected, check the GRES name with:  sinfo -o "%P %G" | grep -i a100
# Submit from the UniZK directory:  sbatch gpu.slurm
set -euo pipefail
cd "$SLURM_SUBMIT_DIR"
bash run_gpu.sh run
