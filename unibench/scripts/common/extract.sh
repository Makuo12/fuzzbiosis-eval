#!/usr/bin/env bash
# Unpack the pinned UniBench sources into unibench/targets/<program>/src.
#
#   scripts/common/extract.sh            all 20 programs
#   scripts/common/extract.sh jq mujs    only these
#   FORCE=1 scripts/common/extract.sh    re-extract over existing sources
#
# tcpdump also gets libpcap 1.8.1 in targets/tcpdump/libpcap, next to src/,
# where tcpdump's configure looks for it (../libpcap).
#
# Run on Linux (Owl or the lab machine): some archives (binutils) hold paths
# that differ only in case and do not unpack cleanly on a case-insensitive
# macOS file system.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ub="$(cd "$here/../.." && pwd)"
archives="$ub/unibench"
targets="$ub/targets"
manifest="$ub/targets.tsv"

[[ -d "$archives" ]] || { echo "missing $archives (clone unifuzz/unibench there)" >&2; exit 1; }

# unpack <archive> <dest>: extract, then strip the single top-level directory.
unpack() {
    local archive="$1" dest="$2" tmp
    tmp="$(mktemp -d "$targets/.extract.XXXXXX")"
    case "$archive" in
        *.zip)    unzip -qn "$archive" -d "$tmp" ;;
        *.tar.gz) tar -xzf "$archive" -C "$tmp" ;;
        *) echo "unknown archive type: $archive" >&2; rm -rf "$tmp"; return 1 ;;
    esac
    local top=("$tmp"/*)
    if [[ ${#top[@]} -eq 1 && -d "${top[0]}" ]]; then
        mv "${top[0]}" "$dest"
        rmdir "$tmp"
    else
        mv "$tmp" "$dest"
    fi
}

mkdir -p "$targets"
want=("$@")
n=0
while IFS=$'\t' read -r prog _cat archive _rest; do
    [[ -z "$prog" || "$prog" == \#* ]] && continue
    if [[ ${#want[@]} -gt 0 && ! " ${want[*]} " == *" $prog "* ]]; then continue; fi

    dir="$targets/$prog"
    if [[ -d "$dir/src" && "${FORCE:-0}" != 1 ]]; then
        echo "skip     $prog (already extracted; FORCE=1 to redo)"
        continue
    fi
    rm -rf "$dir/src"
    mkdir -p "$dir"
    unpack "$archives/$archive" "$dir/src"

    if [[ "$prog" == tcpdump ]]; then
        rm -rf "$dir/libpcap"
        unpack "$archives/libpcap-1.8.1.tar.gz" "$dir/libpcap"
    fi
    echo "ok       $prog <- $archive"
    n=$((n + 1))
done < "$manifest"
echo "extracted $n program(s) into $targets"
