#!/bin/bash
#SBATCH --job-name=fb-build-fuzzers
#SBATCH --partition=normal_q
#SBATCH --account=fuzzing
#SBATCH --constraint=amd
#SBATCH --time=01:00:00
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mem-per-cpu=4G
#SBATCH --output=logs/slurm/build-fuzzers-%j.log
# Build all fuzzers in the image on an Owl node. From the repo root:
#   mkdir -p logs/slurm && sbatch scripts/owl/build_fuzzers.slurm
set -euo pipefail
cd "${SLURM_SUBMIT_DIR:-.}"
JOBS="${SLURM_CPUS_PER_TASK:-8}" exec scripts/owl/in-container.sh \
    env JOBS="${SLURM_CPUS_PER_TASK:-8}" scripts/build_fuzzers.sh
