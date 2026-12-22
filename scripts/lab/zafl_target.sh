#!/usr/bin/env bash
# Rewrite a target for HeXcite with ZAFL, then map oracle to tracer.
# Run on the host (needs Docker), after unibench/build/<prog>.sh hexcite:
#
#   scripts/lab/zafl_target.sh jq
#
# Uses the 2021 ZAFL+Zipr image (docker/zafl-2021, built by
# scripts/lab/build_image.sh): HeXcite's mapper needs the rewriter of its time.
# Docker only: the ZAFL image starts PostgreSQL with sudo, which Apptainer
# cannot do, so this step runs on the lab machine and its output
# (unibench/targets/<prog>/hexcite/) is copied to Owl with the other builds.
#
# Coverage: HeXcite's full configuration, Jump Mistargeting edge coverage +
# Bucketed Unrolling hit counts (README "Configuring desired coverage mode"),
# matching AFL++'s edges + hit counts.
#   oracle: zafl.sh <bin> oracle.zafl -t oracle -f -c fallthroughs -j
#   tracer: zafl.sh <bin> tracer.zafl -t tracer -u -c all -j
# Produces in targets/<prog>/hexcite/:
#   oracle/c.out (laid out by hexcite_layout.py; Zipr's file is c.out.packed)
#   tracer/c.out  hexcite.map  hexcite.maplog  libzafl/
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$root/docker/versions.env"
prog="${1:?usage: zafl_target.sh <program>}"
d="$root/unibench/targets/$prog/hexcite"
bin="$(awk -F'\t' -v p="$prog" '$1 == p { print $4 }' "$root/unibench/targets.tsv")"
[[ -n "$bin" ]] || { echo "$prog: not in unibench/targets.tsv" >&2; exit 1; }
[[ -x "$d/$bin" ]] || { echo "missing $d/$bin: run unibench/build/$prog.sh hexcite first" >&2; exit 1; }
mkdir -p "$root/logs/build/$prog"
log="$root/logs/build/$prog/zafl.log"

zafl() { docker run --rm --platform linux/amd64 -v "$d:/io" "$ZAFL_IMAGE" "$@"; }
zafl_sh() { docker run --rm --platform linux/amd64 -v "$d:/io" "$ZAFL_IMAGE" --shell "$1"; }

{
    rm -rf "$d/oracle" "$d/tracer" "$d/oracle.zafl" "$d/tracer.zafl" "$d/libzafl"
    echo "== oracle"; zafl "/io/$bin" /io/oracle.zafl -t /io/oracle -f -c fallthroughs -j
    echo "== tracer"; zafl "/io/$bin" /io/tracer.zafl -t /io/tracer -u -c all -j
    echo "== libzafl"
    zafl_sh 'mkdir -p /io/libzafl && cp -L "$ZAFL_HOME"/libzafl/lib/*.so /io/libzafl/ && ls /io/libzafl'
    # The ZAFL image writes as its own user: hand the files back.
    zafl_sh 'chmod -R a+rwX /io/oracle /io/tracer /io/libzafl /io/*.zafl'
} >"$log" 2>&1 || { echo "zafl FAILED (see ${log#$root/})"; exit 1; }

for f in oracle/c.out tracer/c.out; do
    [[ -f "$d/$f" ]] || { echo "zafl: no $f (see ${log#$root/})" >&2; exit 1; }
done

rel="${d#$root/}"

# HeXcite finds oracle code in c.out at file offset vaddr - 0x400000, but Zipr
# packs segments back to back, so after a segment with no file bytes the rest
# sit earlier in the file. Lay the oracle out the way HeXcite expects (same
# memory image; HeXcite untouched), then check that it behaves as before.
"$root/scripts/lab/in-container.sh" python3 scripts/lab/hexcite_layout.py \
    "$rel/oracle/c.out" >>"$log" 2>&1 \
    || { echo "hexcite layout FAILED (see ${log#$root/})"; exit 1; }
if [[ -f "$d/oracle/c.out.packed" ]]; then
    same=$("$root/scripts/lab/in-container.sh" bash -c '
        cd "$1"; export LD_LIBRARY_PATH="$PWD/../libzafl"
        # Same argv[0] for both: programs print their own name in usage text.
        a=$(timeout 10 bash -c "exec -a target ./c.out.packed" </dev/null 2>&1; echo "rc=$?")
        b=$(timeout 10 bash -c "exec -a target ./c.out"        </dev/null 2>&1; echo "rc=$?")
        [[ "$a" == "$b" ]] && echo same || printf "packed: %s\nfixed:  %s\n" "$a" "$b"' \
        _ "$rel/oracle")
    [[ "$same" == same ]] || { echo "hexcite layout: oracle behaves differently after the fix:"; echo "$same"; exit 1; }
fi

# Oracle-to-tracer mapping, in the evaluation image (needs capstone).
"$root/scripts/lab/in-container.sh" python3 fuzzers/hexcite/hexcite-mapper.py \
    "$rel/oracle" "$rel/tracer" "$rel/hexcite.map" "$rel/hexcite.maplog" >>"$log" 2>&1 \
    || { echo "hexcite-mapper FAILED (see ${log#$root/})"; exit 1; }
# The maplog lists every mapped block ("Found ...") as well as the
# discrepancies (ERR_ZERO / ERR_MULT): count them separately.
found=$(grep -c '^Found' "$d/hexcite.maplog" || true)
errs=$(grep -c '^ERR_' "$d/hexcite.maplog" || true)
entries=$(grep -vc '^#' "$d/hexcite.map" || true)
if [[ "$found" -eq 0 || "$errs" -gt "$found" ]]; then
    echo "$prog hexcite ... FAILED mapping (mapped: $found; errors: $errs; see ${d#$root/}/hexcite.maplog)"
    exit 1
fi
echo "$prog hexcite ... ok (map entries: $entries; mapped: $found; mapping errors: $errs)"
