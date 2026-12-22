#!/usr/bin/env bash
# Builds cflow 1.6 for every fuzzer. UniBench builds it with: ./configure && make
#
#   Fuzzer       Compiler          Result, in unibench/targets/cflow/
#   aflpp        afl-clang-fast    aflpp/cflow  (cov/cflow: a copy, to measure coverage)
#   hexcite      clang, non-PIE    hexcite/cflow  (ZAFL rewrites it, see below)
#   fuzzbiosis   wllvm, non-PIE    fuzzbiosis/, for both Fuzzbiosis modes:
#                                    in-process    AFLplusplus/afl-fuzz
#                                    fork server   output/ipc_forkserver_all.elf
#
# Usage, from the repo root:
#   scripts/lab/in-container.sh unibench/build/cflow.sh            all of them
#   scripts/lab/in-container.sh unibench/build/cflow.sh hexcite    only this one
# Then, for HeXcite (on the host, not in the container):
#   scripts/lab/zafl_target.sh cflow
#
# Every build uses -O2, no sanitizers, and a fresh copy of the source.
#
# --disable-nls: no translated messages; they are not part of parsing.
# gnu/ is cflow's bundled library and src/ the program; the other directories
# are only docs, translations and tests.
# clang 16 and later reject an old function pointer in gnu/obstack.c.
# $OLD_C makes that a warning again, instead of changing the source.
set -euo pipefail
source "$(dirname "$0")/../scripts/common/build_env.sh"

OLD_C="-Wno-error=incompatible-function-pointer-types"

# ------------------------------------------------------------------ #
# AFL++: compiled with afl-clang-fast (PCGUARD, its default).        #
# The coverage build is the same binary.                             #
# ------------------------------------------------------------------ #
build_aflpp() {
    echo "Building cflow for AFL++"
    fresh_copy aflpp
    ./configure --disable-nls \
        CC="$AFL_CC" CFLAGS="-O2 $OLD_C" LDFLAGS=""
    make -j"$JOBS" -C gnu
    make -j"$JOBS" -C src cflow

    cp src/cflow "$T/aflpp/cflow"
    check_instrumented "$T/aflpp/cflow"
    mkdir -p "$T/cov"
    cp src/cflow "$T/cov/cflow"
}

# ------------------------------------------------------------------ #
# HeXcite: plain clang, no instrumentation. ZAFL adds it to the      #
# binary afterwards, and supports only 64-bit non-PIE programs.      #
# ------------------------------------------------------------------ #
build_hexcite() {
    echo "Building cflow for HeXcite"
    fresh_copy hexcite
    ./configure --disable-nls \
        CC="$CLANG" CFLAGS="-O2 -fno-pie $OLD_C" LDFLAGS="-no-pie"
    make -j"$JOBS" -C gnu
    make -j"$JOBS" -C src cflow

    cp src/cflow "$T/hexcite/cflow"
    check_non_pie "$T/hexcite/cflow"
}

# ------------------------------------------------------------------ #
# Fuzzbiosis, in-process and fork server: whole-program bitcode      #
# first, then the steps of instrument/build.slurm, which are the     #
# same for every program (scripts/common/build_fuzzbiosis.sh).       #
# -fno-common: every global gets a real definition, so the redirect  #
# pass can place it in __cls_glob and the state reset restores it.   #
# ------------------------------------------------------------------ #
build_fuzzbiosis() {
    echo "Building cflow with wllvm"
    fresh_copy fuzzbiosis
    use_wllvm
    ./configure --disable-nls \
        CC="wllvm" CFLAGS="-O2 -fno-pie -fno-common $OLD_C" LDFLAGS=""
    make -j"$JOBS" -C gnu
    make -j"$JOBS" -C src cflow

    check_non_pie src/cflow

    echo "Extracting whole-program bitcode"
    extract-bc src/cflow -o "$T/fuzzbiosis/whole_program.bc"

    "$COMMON/build_fuzzbiosis.sh" "$T/fuzzbiosis"
}

run_builds "$@"
