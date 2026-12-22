#!/usr/bin/env bash
# Builds mujs 1.0.2 for every fuzzer. UniBench builds it with: make
#
#   Fuzzer       Compiler          Result, in unibench/targets/mujs/
#   aflpp        afl-clang-fast    aflpp/mujs  (cov/mujs: a copy, to measure coverage)
#   hexcite      clang, non-PIE    hexcite/mujs  (ZAFL rewrites it, see below)
#   fuzzbiosis   wllvm, non-PIE    fuzzbiosis/, for both Fuzzbiosis modes:
#                                    in-process    AFLplusplus/afl-fuzz
#                                    fork server   output/ipc_forkserver_all.elf
#
# Usage, from the repo root:
#   scripts/lab/in-container.sh unibench/build/mujs.sh            all of them
#   scripts/lab/in-container.sh unibench/build/mujs.sh hexcite    only this one
# Then, for HeXcite (on the host, not in the container):
#   scripts/lab/zafl_target.sh mujs
#
# Every build uses -O2, no sanitizers, and a fresh copy of the source.
#
# CFLAGS and LDFLAGS on the make command line replace the makefile's own -Os
# and -Wl,-s (strip), so every fuzzer gets the same -O2. The makefile does not
# create build/release when only the binary is asked for, so mkdir does.
set -euo pipefail
source "$(dirname "$0")/../scripts/common/build_env.sh"

# ------------------------------------------------------------------ #
# AFL++: compiled with afl-clang-fast (PCGUARD, its default).        #
# The coverage build is the same binary.                             #
# ------------------------------------------------------------------ #
build_aflpp() {
    echo "Building mujs for AFL++"
    fresh_copy aflpp
    mkdir -p build/release
    make -j"$JOBS" build/release/mujs \
        CC="$AFL_CC" CFLAGS="-O2" LDFLAGS=""

    cp build/release/mujs "$T/aflpp/mujs"
    check_instrumented "$T/aflpp/mujs"
    mkdir -p "$T/cov"
    cp build/release/mujs "$T/cov/mujs"
}

# ------------------------------------------------------------------ #
# HeXcite: plain clang, no instrumentation. ZAFL adds it to the      #
# binary afterwards, and supports only 64-bit non-PIE programs.      #
# ------------------------------------------------------------------ #
build_hexcite() {
    echo "Building mujs for HeXcite"
    fresh_copy hexcite
    mkdir -p build/release
    make -j"$JOBS" build/release/mujs \
        CC="$CLANG" CFLAGS="-O2 -fno-pie" LDFLAGS="-no-pie"

    cp build/release/mujs "$T/hexcite/mujs"
    check_non_pie "$T/hexcite/mujs"
}

# ------------------------------------------------------------------ #
# Fuzzbiosis, in-process and fork server: whole-program bitcode      #
# first, then the steps of instrument/build.slurm, which are the     #
# same for every program (scripts/common/build_fuzzbiosis.sh).       #
# -fno-common: every global gets a real definition, so the redirect  #
# pass can place it in __cls_glob and the state reset restores it.   #
# ------------------------------------------------------------------ #
build_fuzzbiosis() {
    echo "Building mujs with wllvm"
    fresh_copy fuzzbiosis
    use_wllvm
    mkdir -p build/release
    make -j"$JOBS" build/release/mujs \
        CC="wllvm" CFLAGS="-O2 -fno-pie -fno-common" LDFLAGS=""

    check_non_pie build/release/mujs

    echo "Extracting whole-program bitcode"
    extract-bc build/release/mujs -o "$T/fuzzbiosis/whole_program.bc"

    # -lm: extract-bc gives mujs's own code, not the libraries make linked
    # it with, so the shared script needs them for its own links.
    "$COMMON/build_fuzzbiosis.sh" "$T/fuzzbiosis" -lm
}

run_builds "$@"
