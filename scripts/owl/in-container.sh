#!/usr/bin/env bash
# Run a command in the evaluation image with Apptainer, repo bound at /bench.
#   scripts/owl/in-container.sh scripts/build_fuzzers.sh
#   sbatch ... --wrap "scripts/owl/in-container.sh <cmd>"
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/docker/versions.env"
command -v apptainer >/dev/null || module load apptainer 2>/dev/null || true
sif="$root/images/$EVAL_IMAGE.sif"
[[ -f "$sif" ]] || { echo "missing $sif (run scripts/owl/build_image.sh)" >&2; exit 1; }
exec apptainer exec --cleanenv --bind "$root:/bench" --pwd /bench "$sif" "${@:-bash}"
