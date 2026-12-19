#!/bin/bash
# Entry point of the 2021 ZAFL image: start PostgreSQL (IRDB), set up
# Zipr's and ZAFL's environments, run zafl.sh with the given arguments.
# `run_zafl.sh --shell '<cmd>'` runs a shell command in that environment.
set -e
sudo service postgresql start >/dev/null
for _ in $(seq 60); do pg_isready -q && break; sleep 1; done

cd /opt/ps_zipr && . ./set_env_vars
cd /home/zuser/zafl && . ./set_env_vars
cd /tmp

if [[ "${1:-}" == --shell ]]; then
    shift
    exec bash -c "$*"
fi
if ! zafl.sh "$@"; then
    echo "zafl.sh failed; Zipr logs:" >&2
    cat peasoup*/logs/* >&2 2>/dev/null || true
    exit 1
fi
