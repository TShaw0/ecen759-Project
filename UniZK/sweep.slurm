#!/bin/bash
#SBATCH --job-name=unizk-sweep
#SBATCH --partition=cpu
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=16
#SBATCH --mem=32G
#SBATCH --time=04:00:00
#SBATCH --output=sweep_%j.out

bash $HOME/ECEN-426-Project/UniZK/run_sweep.sh
