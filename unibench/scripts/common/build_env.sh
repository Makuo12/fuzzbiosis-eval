# Settings and small helpers for the build scripts in unibench/build/.
# Not run on its own: each build script sources it.
#
# Sets:
#   PROG      the program (the name of the build script, e.g. jq)
#   T         unibench/targets/$PROG, where src/ is and the builds go
#   COMMON    unibench/scripts/common
#   AFL_CC, AFL_CXX    afl-clang-fast of stock AFL++
#   CLANG, CLANGXX     clang 20, no instrumentation
#   JOBS      parallel make jobs

PROG="$(basename "$0" .sh)"
UB="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$UB/.." && pwd)"
T="$UB/targets/$PROG"
COMMON="$UB/scripts/common"
LOGS="$ROOT/logs/build/$PROG"
JOBS="${JOBS:-$(nproc)}"

: "${LLVM_CONFIG:=llvm-config-20}"
BIN_PATH="$("$LLVM_CONFIG" --bindir)" \
    || { echo "ERROR: $LLVM_CONFIG not found (run this in the image: scripts/lab/in-container.sh)" >&2; exit 1; }
CLANG="$BIN_PATH/clang"
CLANGXX="$BIN_PATH/clang++"

AFL_CC="$ROOT/fuzzers/aflplusplus/afl-clang-fast"
AFL_CXX="$ROOT/fuzzers/aflplusplus/afl-clang-fast++"
export AFL_LLVM_INSTRUMENT=PCGUARD                 # AFL++'s default coverage
export AFL_QUIET=1

[ -d "$T/src" ] \
    || { echo "ERROR: no source in $T/src (run unibench/scripts/common/extract.sh $PROG)" >&2; exit 1; }

# ------------------------------------------------------------------ #
# fresh_copy <fuzzer>: copy the original source to                    #
# targets/<prog>/<fuzzer>/build and go there, so no build sees the    #
# objects of another. ${x:?} stops with an error if x is empty, so    #
# the rm can never reach outside that directory.                      #
# ------------------------------------------------------------------ #
fresh_copy() {
    local fuzzer="$1"
    rm -rf "${T:?}/${fuzzer:?}/build"
    mkdir -p "$T/$fuzzer/build"
    cp -a "$T/src/." "$T/$fuzzer/build/"
    cd "$T/$fuzzer/build"
}

# ------------------------------------------------------------------ #
# use_wllvm: let "wllvm" and "wllvm++" compile with clang 20 and link #
# non-PIE. wllvm drops -no-pie from the link line and Ubuntu's clang  #
# links PIE by default, so wllvm gets a small clang wrapper that adds #
# -no-pie to every link and leaves compile-only calls alone.          #
# ------------------------------------------------------------------ #
use_wllvm() {
    local tools="$T/fuzzbiosis/toolbin" c
    mkdir -p "$tools"
    for c in clang clang++; do
        cat > "$tools/$c-nopie" <<WRAPPER
#!/bin/sh
for a in "\$@"; do
    case "\$a" in -c|-S|-E|-emit-llvm) exec $BIN_PATH/$c "\$@" ;; esac
done
exec $BIN_PATH/$c "\$@" -no-pie
WRAPPER
        chmod +x "$tools/$c-nopie"
    done
    export PATH="$tools:$PATH"
    export LLVM_COMPILER=clang LLVM_CC_NAME=clang-nopie LLVM_CXX_NAME=clang++-nopie
}

# ------------------------------------------------------------------ #
# Checks: fail the build now rather than at fuzzing time              #
# ------------------------------------------------------------------ #
check_instrumented() {
    grep -qa '__AFL_SHM_ID' "$1" \
        || { echo "ERROR: no AFL++ instrumentation in $1" >&2; exit 1; }
}

check_non_pie() {
    file "$1" | grep 'LSB executable' >/dev/null \
        || { echo "ERROR: $1 is not a non-PIE executable" >&2; exit 1; }
}

# ------------------------------------------------------------------ #
# run_builds [fuzzers]: run build_<fuzzer> for each one (default all),#
# with its output in logs/build/<prog>/<fuzzer>.log.                  #
# ------------------------------------------------------------------ #
run_builds() {
    local f status=0
    [ $# -gt 0 ] || set -- aflpp hexcite fuzzbiosis
    mkdir -p "$LOGS"
    for f in "$@"; do
        case "$f" in
            aflpp|hexcite|fuzzbiosis) ;;
            *) echo "ERROR: unknown build '$f' (aflpp, hexcite or fuzzbiosis)" >&2; exit 1 ;;
        esac
        printf '%-10s %-11s ... ' "$PROG" "$f"
        # In the background, so "set -e" stays on inside build_<fuzzer>:
        # bash turns it off for a function called as an "if" condition.
        "build_$f" > "$LOGS/$f.log" 2>&1 &
        if wait $!; then
            echo "ok"
        else
            echo "FAILED (see logs/build/$PROG/$f.log)"
            status=1
        fi
    done
    exit $status
}
