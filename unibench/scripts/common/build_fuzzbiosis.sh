#!/usr/bin/env bash
# Turns a target's whole-program bitcode into the Fuzzbiosis fuzzers. These
# are the steps of instrument/build.slurm and are the same for every program;
# the build scripts in unibench/build/ call it last.
#
# Usage: build_fuzzbiosis.sh <dir> [libraries the target needs]
#   <dir>/whole_program.bc   the input
#   <dir>/output/            IR, objects and fork-server targets
#   <dir>/AFLplusplus/       the in-process afl-fuzz, with the target inside
#
#   In-process (Fuzzbiosis, "fuzzbiosis" branch):
#     bitcode --[fuzzbiosis-redirect]--> --[edge -c all]--> libtarget.a
#             --[make in the AFL++ fork]--> afl-fuzz with the target in it
#   Fork server ("fuzzer" branch, a fresh process per input):
#     bitcode --[fuzzbiosis-rename]--> --[edge -c LEVEL]--> + harness
#             --> ipc_forkserver_LEVEL.elf      (LEVEL: block, edge, all)
#   Persistent fork server (ablation): ipc_persisent.elf
#
# The plain afl-fuzz that drives the fork-server targets does not depend on
# the target: scripts/build_fuzzers.sh builds it once.
set -euo pipefail

D="${1:?usage: build_fuzzbiosis.sh <dir> [libraries]}"; shift
TARGET_LIBS="-lstdc++ $*"            # -lstdc++: the closure runtime tracks the C++ heap

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WRAP="$ROOT/fuzzers/fuzzbiosis/instrument"         # passes, harnesses, runtime
FORK="$ROOT/fuzzers/fuzzbiosis/AFLplusplus"        # AFL++ fork, fuzzbiosis branch
HARNESS="$ROOT/unibench/harness"                   # target arguments (target_args.c)
OUT="$D/output"
AFLPP="$D/AFLplusplus"

: "${LLVM_CONFIG:=llvm-config-20}"
BIN_PATH="$("$LLVM_CONFIG" --bindir)"
PASSES="$WRAP/build/Fuzzbiosis.so"

FSRV_COVS="block edge all"           # coverage levels of the fork-server targets
REENTRANT_COV=all                    # coverage level of the in-process target
PERF_FLAGS="-O3 -funroll-loops -DNDEBUG -fno-stack-protector -fomit-frame-pointer -fno-semantic-interposition -fvisibility=hidden"
LINK_FLAGS="-no-pie"

[ -f "$D/whole_program.bc" ] \
    || { echo "ERROR: $D/whole_program.bc not found" >&2; exit 1; }
[ -f "$PASSES" ] \
    || { echo "ERROR: $PASSES not found (run scripts/build_fuzzers.sh fuzzbiosis)" >&2; exit 1; }

# ------------------------------------------------------------------ #
# Fresh output directory                                              #
# ------------------------------------------------------------------ #
rm -rf "${D:?}/output"
mkdir -p "$OUT"
cp "$D/whole_program.bc" "$OUT/whole_program.bc"

# ------------------------------------------------------------------ #
# In-process harness + trap runtime -> fuzzbiosis.o                   #
# ------------------------------------------------------------------ #
echo "Building harness and trap runtime"
for f in fuzzbiosis_shared fuzzbiosis_harness; do
    "$BIN_PATH/clang" -O2 -funroll-loops -I "$WRAP/include" \
        -c "$WRAP/wrapper/$f.c" -o "$OUT/$f.o"
done
"$BIN_PATH/clang++" -r -o "$OUT/fuzzbiosis.o" \
    "$OUT/fuzzbiosis_harness.o" "$OUT/fuzzbiosis_shared.o"

# ------------------------------------------------------------------ #
# Fork-server harnesses. They always pass "<input> /dev/null" to the  #
# target, which only suits pdftotext. target_args.c adds              #
# FUZZBIOSIS_TARGET_ARGS, as in the in-process harness: -D makes the  #
# harness call it, and it calls the real target_main. Merged into the #
# harness bitcode, so de-instrumentation rebuilds include it too.     #
# ------------------------------------------------------------------ #
echo "Building fork-server harnesses"
"$BIN_PATH/clang" -O2 -funroll-loops -I "$WRAP/include" \
    -c -emit-llvm "$WRAP/wrapper/shared.c" -o "$OUT/shared.bc"
"$BIN_PATH/clang" -O2 -c -emit-llvm "$HARNESS/target_args.c" -o "$OUT/target_args.bc"
for f in forkserver persistent; do
    "$BIN_PATH/clang" -O2 -funroll-loops -I "$WRAP/include" \
        -Dtarget_main=target_main_with_args \
        -c -emit-llvm "$WRAP/wrapper/$f.c" -o "$OUT/$f.harness.bc"
    "$BIN_PATH/llvm-link" "$OUT/$f.harness.bc" "$OUT/target_args.bc" -o "$OUT/$f.bc"
done

# ------------------------------------------------------------------ #
# Closure runtime -> track.o (heap, C++ heap, files, mappings and     #
# globals are reset between inputs)                                   #
# ------------------------------------------------------------------ #
echo "Building closure runtime"
for f in global filer mem_track mmap log; do
    "$BIN_PATH/clang" -O2 -funroll-loops -I "$WRAP/include" \
        -c "$WRAP/track/fuzzbiosis_$f.c" -o "$OUT/fuzzbiosis_$f.o"
done
"$BIN_PATH/clang++" -O2 -funroll-loops -I "$WRAP/include" \
    -c "$WRAP/track/fuzzbiosis_mem_track.cpp" -o "$OUT/fuzzbiosis_cpp_mem_track.o"
"$BIN_PATH/clang" -r -o "$OUT/track.o" \
    "$OUT/fuzzbiosis_global.o" "$OUT/fuzzbiosis_filer.o" "$OUT/fuzzbiosis_log.o" \
    "$OUT/fuzzbiosis_mem_track.o" "$OUT/fuzzbiosis_mmap.o" "$OUT/fuzzbiosis_cpp_mem_track.o"

# ------------------------------------------------------------------ #
# Instrumentation and de-instrumentation tools                        #
# ------------------------------------------------------------------ #
# shellcheck disable=SC2046,SC2086
{
    echo "Building instrumentation tool"
    "$BIN_PATH/clang++" "$WRAP/src/EdgeCount.cc" "$WRAP/src/EdgeHandler.cc" \
        "$WRAP/src/Instrumentation.cc" \
        -I "$WRAP/include" -o "$OUT/edge" \
        $("$LLVM_CONFIG" --cxxflags --ldflags --libs core irreader analysis) \
        $("$LLVM_CONFIG" --system-libs) $PERF_FLAGS

    echo "Building de-instrumentation tool"
    "$BIN_PATH/clang++" "$WRAP/src/DeIntrumentation.cc" \
        -I "$WRAP/include" -o "$OUT/remove_edge" \
        $("$LLVM_CONFIG" --cxxflags --ldflags --libs core irreader analysis) \
        $("$LLVM_CONFIG" --system-libs) $PERF_FLAGS
}

# ------------------------------------------------------------------ #
# IR passes. fuzzbiosis-redirect: main -> target_main, globals into   #
# __cls_glob, libc/C++ calls to the closure runtime (in-process and   #
# persistent). fuzzbiosis-rename: main -> target_main only (fork      #
# server).                                                            #
# ------------------------------------------------------------------ #
echo "Running the Fuzzbiosis passes"
"$BIN_PATH/opt" -load-pass-plugin="$PASSES" -passes=fuzzbiosis-redirect \
    "$OUT/whole_program.bc" -o "$OUT/fuzzbiosis.bc"
"$BIN_PATH/opt" -load-pass-plugin="$PASSES" -passes=fuzzbiosis-rename \
    "$OUT/whole_program.bc" -o "$OUT/ipc_forkserver.bc"

"$BIN_PATH/llvm-dis" "$OUT/fuzzbiosis.bc" -o "$OUT/fuzzbiosis.ll"
"$BIN_PATH/llvm-dis" "$OUT/ipc_forkserver.bc" -o "$OUT/ipc_forkserver.ll"
cp "$OUT/fuzzbiosis.ll" "$OUT/ipc_persisent.ll"

# A leftover declaration of one of these would bypass the reset (or, for
# exit, end the process: in-process that is afl-fuzz itself).
if grep -E '^declare .*@(malloc|calloc|realloc|free|exit|_exit|_Exit|fopen|_Znwm|_ZdlPv|mmap)\(' \
        "$OUT/fuzzbiosis.ll"; then
    echo "ERROR: fuzzbiosis.ll still declares the libc functions above (redirect pass not applied?)" >&2
    exit 1
fi
grep -q '^define .*@target_main(' "$OUT/ipc_forkserver.ll" \
    || { echo "ERROR: ipc_forkserver.ll has no target_main (rename pass not applied?)" >&2; exit 1; }

# ------------------------------------------------------------------ #
# Insert traps, after the passes above so no probe state ends up in   #
# the __cls_glob snapshot                                             #
# ------------------------------------------------------------------ #
echo "Instrumenting (in-process: $REENTRANT_COV; fork server: $FSRV_COVS)"
"$OUT/edge" -c "$REENTRANT_COV" "$OUT/fuzzbiosis.ll" "$OUT/fuzzbiosis.ll"
"$OUT/edge" -c "$REENTRANT_COV" "$OUT/ipc_persisent.ll" "$OUT/ipc_persisent.ll"
for lvl in $FSRV_COVS; do
    "$OUT/edge" -c "$lvl" "$OUT/ipc_forkserver.ll" "$OUT/ipc_forkserver_$lvl.ll"
done
rm -f "$OUT/ipc_forkserver.ll"       # uninstrumented: must not be linked by mistake

# ------------------------------------------------------------------ #
# In-process: target + harness + closure runtime -> libtarget.a       #
# ------------------------------------------------------------------ #
echo "Building libtarget.a"
# shellcheck disable=SC2086
"$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes \
    -c "$OUT/fuzzbiosis.ll" -o "$OUT/fuzzbiosis_target.o"
"$WRAP/fuzzbiosis-archive.sh" -o "$OUT/libtarget.a" \
    "$OUT/fuzzbiosis_target.o" "$OUT/fuzzbiosis.o" "$OUT/track.o"

# ------------------------------------------------------------------ #
# In-process: afl-fuzz with the target linked in. Every target gets   #
# its own copy of the fork (the pinned commit), because this afl-fuzz #
# relinks itself from that copy's src/*.o during fuzzing.             #
# ------------------------------------------------------------------ #
echo "Building afl-fuzz with the target linked in"
rm -rf "${D:?}/AFLplusplus"
mkdir -p "$AFLPP"
git -C "$FORK" archive --format=tar HEAD | tar -x -C "$AFLPP"
make -C "$AFLPP" afl-fuzz NO_PYTHON=1 NO_NYX=1 \
    CC="$(command -v gcc)" \
    TARGET_LIB="$OUT/libtarget.a" \
    FUZZBIOSIS_LDFLAGS="$LINK_FLAGS" \
    FUZZBIOSIS_LIBS="$TARGET_LIBS"

nm "$AFLPP/afl-fuzz" | grep " T LLVMFuzzerTestOneInput$" >/dev/null \
    || { echo "ERROR: LLVMFuzzerTestOneInput not linked into afl-fuzz" >&2; exit 1; }
[ -x "$AFLPP/afl-fuzz-relink.sh" ] \
    || { echo "ERROR: $AFLPP/afl-fuzz-relink.sh was not generated" >&2; exit 1; }

# ------------------------------------------------------------------ #
# Fork-server targets, one per coverage level, and the persistent one #
# ------------------------------------------------------------------ #
# shellcheck disable=SC2086
for lvl in $FSRV_COVS; do
    echo "Building ipc_forkserver_$lvl"
    "$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes \
        "$OUT/ipc_forkserver_$lvl.ll" "$OUT/shared.bc" "$OUT/forkserver.bc" \
        $LINK_FLAGS $TARGET_LIBS \
        -o "$OUT/ipc_forkserver_$lvl.elf"
done

echo "Building ipc_persisent"
# shellcheck disable=SC2086
"$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes \
    "$OUT/ipc_persisent.ll" "$OUT/shared.bc" "$OUT/persistent.bc" "$OUT/track.o" \
    $LINK_FLAGS $TARGET_LIBS \
    -o "$OUT/ipc_persisent.elf"

# ------------------------------------------------------------------ #
# De-instrumentation settings: the same links as above, for afl-fuzz  #
# to repeat during fuzzing. $OUTPUT_HOME stays literal: run_trial.sh  #
# sets it to the trial's own copy of output/ and sources the file.    #
# ------------------------------------------------------------------ #
for lvl in $FSRV_COVS; do
    {
        echo "# Generated by build_fuzzbiosis.sh: de-instrumentation for ipc_forkserver_$lvl.elf"
        echo "export DE_IR_FILE='ipc_forkserver_$lvl.ll'"
        echo "export DE_CLANGXX='$BIN_PATH/clang++'"
        echo "export DE_LINK_EXTRA=\"\$OUTPUT_HOME/shared.bc \$OUTPUT_HOME/forkserver.bc $TARGET_LIBS\""
        echo "unset DE_EDGE_ARC"
    } > "$OUT/ipc_forkserver_$lvl.deinstr.env"
done

cp "$WRAP/fuzzbiosis-archive.sh" "$OUT/fuzzbiosis-archive.sh"
{
    echo "# Generated by build_fuzzbiosis.sh: de-instrumentation for the in-process afl-fuzz"
    echo "export DE_IR_FILE='fuzzbiosis.ll'"
    echo "export DE_CLANGXX='$BIN_PATH/clang++'"
    echo "export DE_LINK_EXTRA=\"\$OUTPUT_HOME/fuzzbiosis.o \$OUTPUT_HOME/track.o\""
    echo "export FUZZBIOSIS_ARCHIVE=\"\$OUTPUT_HOME/fuzzbiosis-archive.sh\""
    echo "export FUZZBIOSIS_RELINK='$AFLPP/afl-fuzz-relink.sh'"
    echo "export FUZZBIOSIS_CC='$BIN_PATH/clang'"
} > "$OUT/fuzzbiosis.deinstr.env"

# ------------------------------------------------------------------ #
# Sanity checks: fail the build now rather than at fuzzing time       #
# ------------------------------------------------------------------ #
for bin in "$OUT/ipc_persisent.elf" "$AFLPP/afl-fuzz"; do
    objdump -h "$bin" | grep "__cls_glob" >/dev/null \
        || { echo "ERROR: no __cls_glob section in $bin (globals pass did not run)" >&2; exit 1; }
done
grep -a "##SIG_AFL_PERSISTENT##" "$OUT/ipc_persisent.elf" >/dev/null \
    || { echo "ERROR: persistent-mode marker missing in ipc_persisent.elf" >&2; exit 1; }
for lvl in $FSRV_COVS; do
    elf="$OUT/ipc_forkserver_$lvl.elf"
    if objdump -h "$elf" | grep "__cls_glob" >/dev/null; then
        echo "ERROR: $elf has __cls_glob: it was built from redirected IR" >&2
        exit 1
    fi
    if grep -a "##SIG_AFL_PERSISTENT##" "$elf" >/dev/null; then
        echo "ERROR: $elf carries the persistent-mode marker" >&2
        exit 1
    fi
    objdump -h "$elf" | grep " __traps " >/dev/null \
        || { echo "ERROR: $elf has no __traps section (no probes inserted?)" >&2; exit 1; }
    grep -a "FUZZBIOSIS_TARGET_ARGS" "$elf" >/dev/null \
        || { echo "ERROR: $elf cannot take target arguments (target_args.c not linked?)" >&2; exit 1; }
done

echo "Done: $AFLPP/afl-fuzz (in-process), $OUT/ipc_forkserver_all.elf (fork server)"
