#!/usr/bin/env bash
# Run on a FASTER login node after both preparation commands have succeeded:
#   bash run_extras2.sh prepare
#   bash run_gpu.sh prepare
# Usage: bash submit_experiments.sh ACCOUNT [--dry-run]
# Alternatively: ACCOUNT=123456 bash submit_experiments.sh [--dry-run]
set -Eeuo pipefail

usage() {
    echo "Usage: bash $0 ACCOUNT [--dry-run]"
    echo "   or: ACCOUNT=123456 bash $0 [--dry-run]"
}

account=${ACCOUNT:-}
dry_run=false
account_argument=false
for arg in "$@"; do
    case "$arg" in
        --dry-run) dry_run=true ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
        *)
            if $account_argument; then
                usage >&2
                exit 2
            fi
            account=$arg
            account_argument=true
            ;;
    esac
done
if [[ -z "$account" ]]; then
    echo "Supply your FASTER allocation account." >&2
    usage >&2
    exit 2
fi

# The wrappers locate their runners relative to SLURM_SUBMIT_DIR.
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
for file in extras2.slurm run_extras2.sh gpu.slurm run_gpu.sh; do
    [[ -f "$file" ]] || { echo "Missing $PWD/$file" >&2; exit 1; }
done
if ! $dry_run; then
    command -v sbatch >/dev/null || { echo "sbatch not found; run this on FASTER." >&2; exit 1; }
    : "${SCRATCH:?FASTER SCRATCH must be set}"
fi

submitted=0
trap 'echo "Submission stopped after $submitted accepted jobs. Previously submitted jobs remain queued; do not blindly rerun the entire script." >&2' ERR

submit() {
    printf 'Submitting:'
    printf ' %q' sbatch --account="$account" "$@"
    printf '\n'
    if ! $dry_run; then
        sbatch --account="$account" "$@"
        submitted=$((submitted + 1))
    fi
}

for suite in other grid ramkernel ramfine size; do
    submit --job-name="extras2-$suite" extras2.slurm run "$suite"
done
submit --job-name=extras2-ecdsa --time=10:00:00 extras2.slurm run ecdsa
submit --job-name=extras2-cpuvar --cpus-per-task=64 --mem=128G extras2.slurm run cpuvar
submit gpu.slurm

if $dry_run; then
    echo "Dry run complete; no jobs submitted."
else
    echo "Submitted $submitted jobs. Monitor with: squeue -u \"\$USER\""
fi
