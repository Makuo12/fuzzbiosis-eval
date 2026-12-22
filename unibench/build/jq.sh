#!/usr/bin/env bash
# Builds jq 1.5 for every fuzzer. UniBench builds it with: ./configure --disable-shared && make
#
#   Fuzzer       Compiler          Result, in unibench/targets/jq/
#   aflpp        afl-clang-fast    aflpp/jq  (cov/jq: a copy, to measure coverage)
#   hexcite      clang, non-PIE    hexcite/jq  (ZAFL rewrites it, see below)
#   fuzzbiosis   wllvm, non-PIE    fuzzbiosis/, for both Fuzzbiosis modes:
#                                    in-process    AFLplusplus/afl-fuzz
#                                    fork server   output/ipc_forkserver_all.elf
#
# Usage, from the repo root:
#   scripts/lab/in-container.sh unibench/build/jq.sh            all of them
#   scripts/lab/in-container.sh unibench/build/jq.sh hexcite    only this one
# Then, for HeXcite (on the host, not in the container):
#   scripts/lab/zafl_target.sh jq
#
# Every build uses -O2, no sanitizers, and a fresh copy of the source.
#
# Oniguruma (regex builtins) is not in the image, so configure leaves it out
# for every fuzzer alike: jq is then all its own code, which every fuzzer
# instruments in full.
set -euo pipefail
source "$(dirname "$0")/../scripts/common/build_env.sh"

# ------------------------------------------------------------------ #
# AFL++: compiled with afl-clang-fast (PCGUARD, its default).        #
# The coverage build is the same binary.                             #
# ------------------------------------------------------------------ #
build_aflpp() {
    echo "Building jq for AFL++"
    fresh_copy aflpp
    ./configure --disable-shared --disable-docs --disable-maintainer-mode \
        CC="$AFL_CC" CFLAGS="-O2" LDFLAGS=""
    make -j"$JOBS" jq

    cp jq "$T/aflpp/jq"
    check_instrumented "$T/aflpp/jq"
    mkdir -p "$T/cov"
    cp jq "$T/cov/jq"
}

# ------------------------------------------------------------------ #
# HeXcite: plain clang, no instrumentation. ZAFL adds it to the      #
# binary afterwards, and supports only 64-bit non-PIE programs.      #
# ------------------------------------------------------------------ #
build_hexcite() {
    echo "Building jq for HeXcite"
    fresh_copy hexcite
    ./configure --disable-shared --disable-docs --disable-maintainer-mode \
        CC="$CLANG" CFLAGS="-O2 -fno-pie" LDFLAGS="-no-pie"
    make -j"$JOBS" jq

    cp jq "$T/hexcite/jq"
    check_non_pie "$T/hexcite/jq"
}

# ------------------------------------------------------------------ #
# Fuzzbiosis, in-process and fork server: whole-program bitcode      #
# first, then the steps of instrument/build.slurm, which are the     #
# same for every program (scripts/common/build_fuzzbiosis.sh).       #
# -fno-common: every global gets a real definition, so the redirect  #
# pass can place it in __cls_glob and the state reset restores it.   #
# ------------------------------------------------------------------ #
build_fuzzbiosis() {
    echo "Building jq with wllvm"
    fresh_copy fuzzbiosis
    use_wllvm
    ./configure --disable-shared --disable-docs --disable-maintainer-mode \
        CC="wllvm" CFLAGS="-O2 -fno-pie -fno-common" LDFLAGS=""
    make -j"$JOBS" jq

    check_non_pie jq

    echo "Extracting whole-program bitcode"
    extract-bc jq -o "$T/fuzzbiosis/whole_program.bc"

    # -lm: extract-bc gives jq's own code, not the libraries make linked
    # it with, so the shared script needs them for its own links.
    "$COMMON/build_fuzzbiosis.sh" "$T/fuzzbiosis" -lm
}

run_builds "$@"
