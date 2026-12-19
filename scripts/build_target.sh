#!/usr/bin/env bash
# Build one UniBench target for each fuzzer. Run inside the evaluation image:
#
#   scripts/lab/in-container.sh scripts/build_target.sh jq
#   scripts/lab/in-container.sh scripts/build_target.sh jq aflpp cov
#
# Builds (each from a fresh copy of targets/<prog>/src):
#   aflpp       afl-clang-fast (stock AFL++, PCGUARD, its default)      -> aflpp/<bin>
#   cov         afl-clang-fast, PCGUARD: the shared coverage build used
#               to replay every fuzzer's queue for RQ2/RQ3             -> cov/<bin>
#   hexcite     plain clang, non-PIE, no instrumentation: the input to
#               ZAFL (scripts/lab/zafl_target.sh rewrites it after)    -> hexcite/<bin>
#   fuzzbiosis  wllvm -> whole-program bitcode -> Fuzzbiosis passes ->
#               afl-fuzz with the target linked in, plus the fork-server
#               and persistent ELFs of ablation configs 2-9            -> fuzzbiosis/
#
# Every build uses the same optimization (OPT, default -O2) and no
# sanitizers. The recipe for each program is unibench/recipes/<prog>.sh.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
F="$root/fuzzers"
UB="$root/unibench"
export JOBS="${JOBS:-$(nproc)}"
: "${OPT:=-O2}"
: "${LLVM_CONFIG:=llvm-config-20}"
BIN_PATH="$("$LLVM_CONFIG" --bindir)"

prog="${1:?usage: build_target.sh <program> [aflpp cov hexcite fuzzbiosis]}"; shift
which=("$@")
[[ ${#which[@]} -gt 0 ]] || which=(aflpp cov hexcite fuzzbiosis)

recipe="$UB/recipes/$prog.sh"
[[ -f "$recipe" ]] || { echo "no recipe: $recipe" >&2; exit 1; }
T="$UB/targets/$prog"
[[ -d "$T/src" ]] || { echo "no source: run unibench/scripts/common/extract.sh $prog" >&2; exit 1; }
logs="$root/logs/build/$prog"
mkdir -p "$logs"

# fresh_src <dir>: a clean copy of the pristine source to build in.
fresh_src() {
    rm -rf "$1"; mkdir -p "$1"
    cp -a "$T/src/." "$1/"
}

# run_recipe <fuzzer-dir>: build the program in <fuzzer-dir>/build with the
# current CC/CFLAGS/..., copy the binary to <fuzzer-dir>/<bin>.
run_recipe() {
    local d="$1"
    fresh_src "$d/build"
    (
        unset BIN FB_LIBS
        # shellcheck source=/dev/null
        source "$recipe"
        cd "$d/build"
        recipe_build
        cp "$BIN" "$d/$(basename "$BIN")"
    )
}
recipe_var() { ( source "$recipe"; eval "echo \"\${$1:-}\"" ); }
BIN_NAME="$(basename "$(recipe_var BIN)")"

# ------------------------------------------------------------------ #
build_aflpp() {
    local d="$T/aflpp"
    CC="$F/aflplusplus/afl-clang-fast" CXX="$F/aflplusplus/afl-clang-fast++" \
    CFLAGS="$OPT" CXXFLAGS="$OPT" LDFLAGS="" \
    AFL_LLVM_INSTRUMENT=PCGUARD AFL_QUIET=1 \
        run_recipe "$d"
    grep -qa '__AFL_SHM_ID' "$d/$BIN_NAME" || { echo "no AFL++ instrumentation in $d/$BIN_NAME" >&2; return 1; }
}

build_cov() {
    local d="$T/cov"
    CC="$F/aflplusplus/afl-clang-fast" CXX="$F/aflplusplus/afl-clang-fast++" \
    CFLAGS="$OPT" CXXFLAGS="$OPT" LDFLAGS="" \
    AFL_LLVM_INSTRUMENT=PCGUARD AFL_QUIET=1 \
        run_recipe "$d"
    grep -qa '__AFL_SHM_ID' "$d/$BIN_NAME" || { echo "no coverage instrumentation in $d/$BIN_NAME" >&2; return 1; }
}

build_hexcite() {
    # HeXcite supports 64-bit non-PIE ELF only. ZAFL rewrites this binary
    # (oracle + tracer) in the ZAFL image afterwards: scripts/lab/zafl_target.sh.
    local d="$T/hexcite"
    CC="$BIN_PATH/clang" CXX="$BIN_PATH/clang++" \
    CFLAGS="$OPT -fno-pie" CXXFLAGS="$OPT -fno-pie" LDFLAGS="-no-pie" \
        run_recipe "$d"
    file "$d/$BIN_NAME" | grep -q 'LSB executable' \
        || { echo "$d/$BIN_NAME is not a non-PIE executable" >&2; return 1; }
}

# ------------------------------------------------------------------ #
# Fuzzbiosis: the steps of instrument/build.slurm, for any target.    #
# Each target gets its own copy of the AFL++ fork, because the        #
# Fuzzbiosis afl-fuzz has the target linked in and relinks itself     #
# from that tree's src/*.o during fuzzing.                            #
# ------------------------------------------------------------------ #
build_fuzzbiosis() {
    local wrap="$F/fuzzbiosis/instrument" fork="$F/fuzzbiosis/AFLplusplus"
    local d="$T/fuzzbiosis" OUT="$T/fuzzbiosis/output" AFLPP="$T/fuzzbiosis/AFLplusplus"
    local PERF_FLAGS="-O3 -funroll-loops -DNDEBUG -fno-stack-protector -fomit-frame-pointer -fno-semantic-interposition -fvisibility=hidden"
    local FSRV_COVS="${FSRV_COVS:-block edge all}" REENTRANT_COV="${REENTRANT_COV:-all}"
    # -lstdc++ always: the closure runtime (track.o) tracks the C++ heap.
    # The recipe adds what the target itself links with.
    local TARGET_LIBS; TARGET_LIBS="-lstdc++ $(recipe_var FB_LIBS)"
    local LINK_FLAGS=(-no-pie)
    [[ -f "$wrap/build/Fuzzbiosis.so" ]] || { echo "run scripts/build_fuzzers.sh fuzzbiosis first" >&2; return 1; }

    # 1. whole-program bitcode. -fno-common: every global gets a real
    # definition, so the redirect pass can place it in __cls_glob.
    # Non-PIE: wllvm drops -no-pie (not in its flag table) and Ubuntu's
    # clang links PIE by default, so wllvm calls a clang wrapper that adds
    # -no-pie to every link (and leaves compile-only calls alone).
    local tb="$d/toolbin"; mkdir -p "$tb"
    for c in clang clang++; do
        cat > "$tb/$c-nopie" <<WRAP
#!/bin/sh
for a in "\$@"; do case "\$a" in -c|-S|-E|-emit-llvm) exec $BIN_PATH/$c "\$@" ;; esac; done
exec $BIN_PATH/$c "\$@" -no-pie
WRAP
        chmod +x "$tb/$c-nopie"
    done
    PATH="$tb:$PATH" LLVM_CC_NAME=clang-nopie LLVM_CXX_NAME=clang++-nopie \
    CC=wllvm CXX=wllvm++ \
    CFLAGS="$OPT -I$wrap/include -fno-pie -fno-common" \
    CXXFLAGS="$OPT -I$wrap/include -fno-pie -fno-common" LDFLAGS="" \
        run_recipe "$d"
    file "$d/$(basename "$(recipe_var BIN)")" | grep -q 'LSB executable' \
        || { echo "wllvm build is not a non-PIE executable" >&2; return 1; }
    rm -rf "$OUT"; mkdir -p "$OUT"
    extract-bc "$d/build/$(recipe_var BIN)" -o "$OUT/whole_program.bc"

    # 2. harness, trap runtime, closure runtime (target-independent code).
    for f in fuzzbiosis_shared fuzzbiosis_harness; do
        "$BIN_PATH/clang" -O2 -funroll-loops -I "$wrap/include" -c "$wrap/wrapper/$f.c" -o "$OUT/$f.o"
    done
    for f in shared forkserver persistent; do
        "$BIN_PATH/clang" -O2 -funroll-loops -I "$wrap/include" -c -emit-llvm "$wrap/wrapper/$f.c" -o "$OUT/$f.bc"
    done
    "$BIN_PATH/clang++" -r -o "$OUT/fuzzbiosis.o" "$OUT/fuzzbiosis_harness.o" "$OUT/fuzzbiosis_shared.o"
    for f in global filer mem_track mmap log; do
        [[ $f == mem_track ]] && "$BIN_PATH/clang++" -O2 -funroll-loops -I "$wrap/include" \
            -c "$wrap/track/fuzzbiosis_$f.cpp" -o "$OUT/fuzzbiosis_cpp_$f.o"
        "$BIN_PATH/clang" -O2 -funroll-loops -I "$wrap/include" \
            -c "$wrap/track/fuzzbiosis_$f.c" -o "$OUT/fuzzbiosis_$f.o"
    done
    "$BIN_PATH/clang" -r -o "$OUT/track.o" "$OUT"/fuzzbiosis_{global,filer,log,mem_track,mmap,cpp_mem_track}.o

    # 3. instrumentation tools.
    local llflags; llflags="$("$LLVM_CONFIG" --cxxflags --ldflags --libs core irreader analysis) $("$LLVM_CONFIG" --system-libs)"
    # shellcheck disable=SC2086
    "$BIN_PATH/clang++" "$wrap/src/EdgeCount.cc" "$wrap/src/EdgeHandler.cc" "$wrap/src/Instrumentation.cc" \
        -I "$wrap/include" -o "$OUT/edge" $llflags $PERF_FLAGS
    # shellcheck disable=SC2086
    "$BIN_PATH/clang++" "$wrap/src/DeIntrumentation.cc" -I "$wrap/include" -o "$OUT/remove_edge" $llflags $PERF_FLAGS

    # 4. IR passes: redirect (re-entrant, 8-10 and 7), rename (fork server, 2-7).
    "$BIN_PATH/opt" -load-pass-plugin="$wrap/build/Fuzzbiosis.so" -passes=fuzzbiosis-redirect \
        "$OUT/whole_program.bc" -o "$OUT/fuzzbiosis.bc"
    cp "$OUT/fuzzbiosis.bc" "$OUT/ipc_persisent.bc"
    "$BIN_PATH/opt" -load-pass-plugin="$wrap/build/Fuzzbiosis.so" -passes=fuzzbiosis-rename \
        "$OUT/whole_program.bc" -o "$OUT/ipc_forkserver.bc"
    for n in fuzzbiosis ipc_persisent ipc_forkserver; do
        "$BIN_PATH/llvm-dis" "$OUT/$n.bc" -o "$OUT/$n.ll"
    done
    if grep -E '^declare .*@(malloc|calloc|realloc|free|exit|_exit|_Exit|fopen|_Znwm|_ZdlPv|mmap)\(' "$OUT/fuzzbiosis.ll"; then
        echo "fuzzbiosis.ll still declares the libc functions above (redirect pass not applied?)" >&2; return 1
    fi
    grep -q '^define .*@target_main(' "$OUT/ipc_forkserver.ll" \
        || { echo "ipc_forkserver.ll has no target_main (rename pass not applied?)" >&2; return 1; }

    # 5. traps.
    "$OUT/edge" -c "$REENTRANT_COV" "$OUT/fuzzbiosis.ll" "$OUT/fuzzbiosis.ll"
    "$OUT/edge" -c "$REENTRANT_COV" "$OUT/ipc_persisent.ll" "$OUT/ipc_persisent.ll"
    for lvl in $FSRV_COVS; do
        "$OUT/edge" -c "$lvl" "$OUT/ipc_forkserver.ll" "$OUT/ipc_forkserver_$lvl.ll"
    done
    rm -f "$OUT/ipc_forkserver.ll"

    # 6. libtarget.a and the Fuzzbiosis afl-fuzz, in this target's own copy
    # of the fork (the pinned commit, exported clean).
    # shellcheck disable=SC2086
    "$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes -c "$OUT/fuzzbiosis.ll" -o "$OUT/fuzzbiosis_target.o"
    "$wrap/fuzzbiosis-archive.sh" -o "$OUT/libtarget.a" "$OUT/fuzzbiosis_target.o" "$OUT/fuzzbiosis.o" "$OUT/track.o"
    rm -rf "$AFLPP"; mkdir -p "$AFLPP"
    git -C "$fork" archive --format=tar HEAD | tar -x -C "$AFLPP"
    make -C "$AFLPP" afl-fuzz NO_PYTHON=1 NO_NYX=1 CC="$(command -v gcc)" \
        TARGET_LIB="$OUT/libtarget.a" FUZZBIOSIS_LDFLAGS="${LINK_FLAGS[*]}" FUZZBIOSIS_LIBS="$TARGET_LIBS"
    nm "$AFLPP/afl-fuzz" | grep " T LLVMFuzzerTestOneInput$" >/dev/null \
        || { echo "LLVMFuzzerTestOneInput not linked into afl-fuzz" >&2; return 1; }
    [[ -x "$AFLPP/afl-fuzz-relink.sh" ]] || { echo "afl-fuzz-relink.sh not generated" >&2; return 1; }

    # 7. ablation ELFs: persistent fork server (8) and fork server per level (2-7).
    # shellcheck disable=SC2086
    "$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes \
        "$OUT/ipc_persisent.ll" "$OUT/shared.bc" "$OUT/persistent.bc" "$OUT/track.o" \
        "${LINK_FLAGS[@]}" $TARGET_LIBS -o "$OUT/ipc_persisent.elf"
    for lvl in $FSRV_COVS; do
        # shellcheck disable=SC2086
        "$BIN_PATH/clang++" $PERF_FLAGS -Xclang -disable-llvm-passes \
            "$OUT/ipc_forkserver_$lvl.ll" "$OUT/shared.bc" "$OUT/forkserver.bc" \
            "${LINK_FLAGS[@]}" $TARGET_LIBS -o "$OUT/ipc_forkserver_$lvl.elf"
    done

    # 8. de-instrumentation settings ($OUTPUT_HOME is set by the run script
    # to the trial's own copy of output/).
    for lvl in $FSRV_COVS; do
        { echo "# Generated by build_target.sh: de-instrumentation for ipc_forkserver_$lvl.elf"
          echo "export DE_IR_FILE='ipc_forkserver_$lvl.ll'"
          echo "export DE_CLANGXX='$BIN_PATH/clang++'"
          echo "export DE_LINK_EXTRA=\"\$OUTPUT_HOME/shared.bc \$OUTPUT_HOME/forkserver.bc $TARGET_LIBS\""
          echo "unset DE_EDGE_ARC"
        } > "$OUT/ipc_forkserver_$lvl.deinstr.env"
    done
    cp "$wrap/fuzzbiosis-archive.sh" "$OUT/fuzzbiosis-archive.sh"
    { echo "# Generated by build_target.sh: de-instrumentation for the Fuzzbiosis afl-fuzz"
      echo "export DE_IR_FILE='fuzzbiosis.ll'"
      echo "export DE_CLANGXX='$BIN_PATH/clang++'"
      echo "export DE_LINK_EXTRA=\"\$OUTPUT_HOME/fuzzbiosis.o \$OUTPUT_HOME/track.o\""
      echo "export FUZZBIOSIS_ARCHIVE=\"\$OUTPUT_HOME/fuzzbiosis-archive.sh\""
      echo "export FUZZBIOSIS_RELINK='$AFLPP/afl-fuzz-relink.sh'"
      echo "export FUZZBIOSIS_CC='$BIN_PATH/clang'"
    } > "$OUT/fuzzbiosis.deinstr.env"

    # 9. sanity checks (as build.slurm).
    for bin in "$OUT/ipc_persisent.elf" "$AFLPP/afl-fuzz"; do
        objdump -h "$bin" | grep "__cls_glob" >/dev/null || { echo "no __cls_glob in $bin" >&2; return 1; }
    done
    grep -a "##SIG_AFL_PERSISTENT##" "$OUT/ipc_persisent.elf" >/dev/null \
        || { echo "persistent marker missing in ipc_persisent.elf" >&2; return 1; }
    for lvl in $FSRV_COVS; do
        local elf="$OUT/ipc_forkserver_$lvl.elf"
        objdump -h "$elf" | grep "__cls_glob" >/dev/null && { echo "$elf has __cls_glob" >&2; return 1; }
        grep -a "##SIG_AFL_PERSISTENT##" "$elf" >/dev/null && { echo "$elf has the persistent marker" >&2; return 1; }
        objdump -h "$elf" | grep " __traps " >/dev/null || { echo "$elf has no __traps section" >&2; return 1; }
    done
}

status=0
for f in "${which[@]}"; do
    printf '%-10s %-11s ... ' "$prog" "$f"
    # In the background so `set -e` stays in force inside build_$f (bash
    # turns it off for a function called as an `if` condition).
    "build_$f" >"$logs/$f.log" 2>&1 &
    if wait $!; then echo ok; else echo "FAILED (see ${logs#$root/}/$f.log)"; status=1; fi
done
exit $status
