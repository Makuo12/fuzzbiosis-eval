#!/usr/bin/env bash
# Make the Apptainer images on Owl (no root needed).
#
# Owl cannot run `docker build`, so the evaluation image is built with Docker
# elsewhere and copied over:
#   (lab/laptop)  SAVE=1 scripts/lab/build_image.sh
#                 scp images/fuzzbiosis-eval.tar owl:<repo>/images/
#   (Owl)         scripts/owl/build_image.sh
# No ZAFL image on Owl: HeXcite's rewriting needs Docker (PostgreSQL via
# sudo) and runs on the lab machine; its outputs are copied with the builds.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/docker/versions.env"
command -v apptainer >/dev/null || module load apptainer 2>/dev/null || true
command -v apptainer >/dev/null || { echo "apptainer not found (module avail apptainer)" >&2; exit 1; }
mkdir -p "$root/images"
tar="$root/images/$EVAL_IMAGE.tar"
[[ -f "$tar" ]] || { echo "missing $tar: build and copy it first (see header)" >&2; exit 1; }
apptainer build --force "$root/images/$EVAL_IMAGE.sif" "docker-archive://$tar"
