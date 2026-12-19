#!/usr/bin/env bash
# Run a command in the evaluation image with Docker, repo mounted at /bench.
#   scripts/lab/in-container.sh scripts/build_fuzzers.sh
#   scripts/lab/in-container.sh            (interactive shell)
# Runs as your user so files in the repo stay yours.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/docker/versions.env"
tty=(); [[ -t 0 && -t 1 ]] && tty=(-it)
exec docker run --rm "${tty[@]}" --platform linux/amd64 \
    --user "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$root:/bench" -w /bench "$EVAL_IMAGE" "${@:-bash}"
