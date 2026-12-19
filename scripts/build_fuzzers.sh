#!/usr/bin/env bash
# Build the fuzzers in fuzzers/. Run inside the evaluation image:
#
#   scripts/lab/in-container.sh scripts/build_fuzzers.sh          (Docker)
#   scripts/owl/in-container.sh scripts/build_fuzzers.sh          (Apptainer)
#
#   scripts/build_fuzzers.sh aflplusplus hexcite    only these
#
# What this builds (target-independent parts only):
#   aflplusplus  stock AFL++ v5.03c with LLVM mode (afl-fuzz, afl-clang-fast,
#                afl-showmap; afl-clang-fast also gives the PCGuard coverage
#                build used to measure RQ3)
#   hexcite      hexcite-afl (AFL 2.52b based) and its tools. The ZAFL
#                rewriting of each target happens per target, later.
#   fuzzbiosis   the instrument/ LLVM pass plugin and tools. Fuzzbiosis's
#                afl-fuzz links the target in, so it is built per target.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
F="$root/fuzzers"
jobs="${JOBS:-$(nproc)}"
logs="$root/logs/build"
mkdir -p "$logs"

[[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] \
    || { echo "build_fuzzers.sh: needs x86-64 Linux (run it in the image)" >&2; exit 1; }
: "${LLVM_CONFIG:=llvm-config-20}"
command -v "$LLVM_CONFIG" >/dev/null \
    || { echo "build_fuzzers.sh: $LLVM_CONFIG not found (run it in the image)" >&2; exit 1; }

build_aflplusplus() {
    make -C "$F/aflplusplus" -j"$jobs" source-only \
        LLVM_CONFIG="$LLVM_CONFIG" NO_NYX=1 NO_UNICORN_ARM64=1
    for b in afl-fuzz afl-clang-fast afl-clang-fast++ afl-showmap; do
        [[ -x "$F/aflplusplus/$b" ]] || { echo "missing $b" >&2; return 1; }
    done
}

build_hexcite() {
    make -C "$F/hexcite" clean
    make -C "$F/hexcite" -j"$jobs" all CC=gcc
    [[ -x "$F/hexcite/hexcite-afl" ]] || { echo "missing hexcite-afl" >&2; return 1; }
    python3 -c 'import capstone' || { echo "python3 capstone missing" >&2; return 1; }
}

build_fuzzbiosis() {
    local wrap="$F/fuzzbiosis/instrument" aflpp="$F/fuzzbiosis/AFLplusplus"
    [[ -d "$wrap" && -d "$aflpp" ]] \
        || { echo "clone AFLplusplus and instrument into fuzzers/fuzzbiosis" >&2; return 1; }
    # Submodules are checked out detached at the pinned commit, so check the
    # commit, not the branch name: it must be the one this repo pins.
    for d in "$wrap" "$aflpp"; do
        local rel="${d#$root/}" have want
        have="$(git -C "$d" rev-parse HEAD)"
        want="$(git -C "$root" rev-parse "HEAD:$rel")"
        [[ "$have" == "$want" ]] || {
            echo "$rel is at $have, but this repo pins $want" >&2
            echo "  run: git submodule update --init $rel" >&2
            return 1; }
    done
    cmake -S "$wrap" -B "$wrap/build" -DCMAKE_BUILD_TYPE=Release \
        -DLLVM_DIR="$("$LLVM_CONFIG" --libdir)/cmake/llvm"
    cmake --build "$wrap/build" -j"$jobs"
    [[ -f "$wrap/build/Fuzzbiosis.so" ]] || { echo "missing Fuzzbiosis.so" >&2; return 1; }
}

which=("$@")
[[ ${#which[@]} -gt 0 ]] || which=(aflplusplus hexcite fuzzbiosis)
status=0
for f in "${which[@]}"; do
    log="$logs/$f.log"
    printf '%-12s ... ' "$f"
    if "build_$f" >"$log" 2>&1; then
        echo "ok"
    else
        echo "FAILED (see ${log#$root/})"; status=1
    fi
done
exit $status
