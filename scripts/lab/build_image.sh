#!/usr/bin/env bash
# Build the evaluation image with Docker (lab machine or a reader's machine).
#   scripts/lab/build_image.sh
#   SAVE=1 scripts/lab/build_image.sh   also write images/fuzzbiosis-eval.tar
#                                       (copy it to Owl for Apptainer)
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/docker/versions.env"
docker build --platform linux/amd64 -t "$EVAL_IMAGE" "$root/docker"
docker build --platform linux/amd64 -t "$ZAFL_IMAGE" "$root/docker/zafl-2021"
if [[ "${SAVE:-0}" == 1 ]]; then
    mkdir -p "$root/images"
    docker save "$EVAL_IMAGE" -o "$root/images/$EVAL_IMAGE.tar"
    echo "wrote images/$EVAL_IMAGE.tar"
fi
