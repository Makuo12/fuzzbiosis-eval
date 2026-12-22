#!/usr/bin/env bash
# Builds jhead 3.00 for every fuzzer. UniBench builds it with: make
#
#   Fuzzer       Compiler          Result, in unibench/targets/jhead/
#   aflpp        afl-clang-fast    aflpp/jhead  (cov/jhead: a copy, to measure coverage)
#   hexcite      clang, non-PIE    hexcite/jhead  (ZAFL rewrites it, see below)
#   fuzzbiosis   wllvm, non-PIE    fuzzbiosis/, for both Fuzzbiosis modes:
#                                    in-process    AFLplusplus/afl-fuzz
#                                    fork server   output/ipc_forkserver_all.elf
#
# Usage, from the repo root:
#   scripts/lab/in-container.sh unibench/build/jhead.sh            all of them
#   scripts/lab/in-container.sh unibench/build/jhead.sh hexcite    only this one
# Then, for HeXcite (on the host, not in the container):
#   scripts/lab/zafl_target.sh jhead
#
# Every build uses -O2, no sanitizers, and a fresh copy of the source.
#
# CFLAGS on the make command line replaces the makefile's own -O3, so every
# fuzzer gets the same -O2. The makefile has no LDFLAGS, so a link flag has to
# go in with CC (compile steps ignore it).
set -euo pipefail
source "$(dirname "$0")/../scripts/common/build_env.sh"

# ------------------------------------------------------------------ #
# AFL++: compiled with afl-clang-fast (PCGUARD, its default).        #
# The coverage build is the same binary.                             #
# ------------------------------------------------------------------ #
build_aflpp() {
    echo "Building jhead for AFL++"
    fresh_copy aflpp
    make -j"$JOBS" jhead \
        CC="$AFL_CC" CFLAGS="-O2"

    cp jhead "$T/aflpp/jhead"
    check_instrumented "$T/aflpp/jhead"
    mkdir -p "$T/cov"
    cp jhead "$T/cov/jhead"
}

# ------------------------------------------------------------------ #
# HeXcite: plain clang, no instrumentation. ZAFL adds it to the      #
# binary afterwards, and supports only 64-bit non-PIE programs.      #
# ------------------------------------------------------------------ #
build_hexcite() {
    echo "Building jhead for HeXcite"
    fresh_copy hexcite
    make -j"$JOBS" jhead \
        CC="$CLANG -no-pie" CFLAGS="-O2 -fno-pie"

    cp jhead "$T/hexcite/jhead"
    check_non_pie "$T/hexcite/jhead"
}

# ------------------------------------------------------------------ #
# Fuzzbiosis, in-process and fork server: whole-program bitcode      #
# first, then the steps of instrument/build.slurm, which are the     #
# same for every program (scripts/common/build_fuzzbiosis.sh).       #
# -fno-common: every global gets a real definition, so the redirect  #
# pass can place it in __cls_glob and the state reset restores it.   #
# ------------------------------------------------------------------ #
build_fuzzbiosis() {
    echo "Building jhead with wllvm"
    fresh_copy fuzzbiosis
    use_wllvm
    make -j"$JOBS" jhead \
        CC="wllvm" CFLAGS="-O2 -fno-pie -fno-common"

    check_non_pie jhead

    echo "Extracting whole-program bitcode"
    extract-bc jhead -o "$T/fuzzbiosis/whole_program.bc"

    # -lm: extract-bc gives jhead's own code, not the libraries make linked
    # it with, so the shared script needs them for its own links.
    "$COMMON/build_fuzzbiosis.sh" "$T/fuzzbiosis" -lm
}

run_builds "$@"
