#!/usr/bin/env bash
# Fetch UniBench's seeds (unifuzz/seeds, general_evaluation/<folder>, at the
# pinned commit in VERSIONS.md) into unibench/seeds/<program>/.
#
#   unibench/scripts/common/fetch_seeds.sh            # all programs
#   unibench/scripts/common/fetch_seeds.sh jq nm      # some
#
# The seed folder of each program is the last column of unibench/targets.tsv.
# Runs on the host or in the container (needs curl and tar). FORCE=1 refetches.
set -euo pipefail
SEEDS_COMMIT=aa9538866cd9b611ed063e857b8a504c1bf4a4cc   # unifuzz/seeds master, 2021-03-17
ub="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tsv="$ub/targets.tsv"
out="$ub/seeds"
cache="$out/.cache/seeds-$SEEDS_COMMIT.tar.gz"

progs=("$@")
if [[ ${#progs[@]} -eq 0 ]]; then
    while read -r p; do progs+=("$p"); done < <(grep -v '^#' "$tsv" | cut -f1)
fi

mkdir -p "$out/.cache"
if [[ ! -s "$cache" ]]; then
    echo "downloading unifuzz/seeds @ ${SEEDS_COMMIT:0:8}"
    curl -fsSL "https://codeload.github.com/unifuzz/seeds/tar.gz/$SEEDS_COMMIT" -o "$cache.part"
    mv "$cache.part" "$cache"
fi

for p in "${progs[@]}"; do
    folder="$(awk -F'\t' -v p="$p" '$1 == p { print $6 }' "$tsv")"
    [[ -n "$folder" ]] || { echo "$p: not in targets.tsv" >&2; exit 1; }
    dst="$out/$p"
    if [[ -d "$dst" && -n "$(ls -A "$dst")" && "${FORCE:-0}" != 1 ]]; then
        echo "$p: seeds already there ($(ls "$dst" | wc -l | tr -d ' ') files)"
        continue
    fi
    rm -rf "$dst"; mkdir -p "$dst"
    tar -xzf "$cache" -C "$dst" --strip-components=3 \
        "seeds-$SEEDS_COMMIT/general_evaluation/$folder"
    n=$(find "$dst" -type f | wc -l | tr -d ' ')
    [[ "$n" -gt 0 ]] || { echo "$p: no seeds in general_evaluation/$folder" >&2; exit 1; }
    echo "$p: $n seeds from general_evaluation/$folder"
done
