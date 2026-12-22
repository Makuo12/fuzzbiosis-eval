#!/usr/bin/env bash
# One fuzzing trial of one fuzzer on one UniBench program. Run inside the
# container (scripts/lab/in-container.sh or scripts/owl/in-container.sh):
#
#   scripts/run_trial.sh <program> <aflpp|hexcite|fuzzbiosis> <trial> [seconds]
#
# seconds defaults to 86400 (24 h). Output: results/<program>/<fuzzer>/trial-<N>/
#   out/       the fuzzer's output directory (queue, crashes, fuzzer_stats, ...)
#   run.log    the fuzzer's console output
#   cmd.txt    the exact command line, environment and versions
#
# Settings from the evaluation plan, identical for every fuzzer:
#   fixed 100 ms timeout: -t 100 (AFL++ and Fuzzbiosis), -t 100+ (HeXcite, AFL
#     2.52b: "+" = do not auto-scale, skip seeds that time out)
#   no memory limit inside the fuzzer (-m none): the 6 GB per trial is enforced
#     by the scheduler / container, the same way for all fuzzers
#   every fuzzer runs in its default mode (no -z / -d). Deterministic stages
#     are therefore on for AFL++ and HeXcite; Fuzzbiosis's trap mode turns
#     them off itself (afl-fuzz-trap.c)
#   seeds: unibench/seeds/<program>/ (unibench/scripts/common/fetch_seeds.sh)
# Pin a trial to a core with CORE=<n> (taskset).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prog="${1:?usage: run_trial.sh <program> <aflpp|hexcite|fuzzbiosis> <trial> [seconds]}"
fuzzer="${2:?fuzzer}"
trial="${3:?trial number}"
secs="${4:-86400}"

UB="$root/unibench"
T="$UB/targets/$prog"
seeds="$UB/seeds/$prog"
row="$(awk -F'\t' -v p="$prog" '$1 == p' "$UB/targets.tsv")"
[[ -n "$row" ]] || { echo "$prog: not in unibench/targets.tsv" >&2; exit 1; }
bin="$(basename "$(cut -f4 <<<"$row")")"
args="$(cut -f5 <<<"$row")"
[[ -d "$seeds" && -n "$(ls -A "$seeds")" ]] \
    || { echo "no seeds: run unibench/scripts/common/fetch_seeds.sh $prog" >&2; exit 1; }

# Target arguments. "< @@" (sqlite3) means the input comes on stdin: AFL
# feeds stdin when the command line has no @@.
stdin_input=0
if [[ "$args" == "< @@" ]]; then stdin_input=1; args=""; fi
read -r -a targs <<<"$args"

res="$root/results/$prog/$fuzzer/trial-$trial"
[[ -e "$res" ]] && { echo "$res exists: remove it or pick another trial number" >&2; exit 1; }
mkdir -p "$res"
out="$res/out"

# Common AFL settings: no UI, no CPU-governor or core_pattern checks (we
# cannot change those inside a container), pinning done by taskset.
export AFL_NO_UI=1 AFL_SKIP_CPUFREQ=1 AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1
export AFL_NO_AFFINITY=1
pin=(); [[ -n "${CORE:-}" ]] && pin=(taskset -c "$CORE")

case "$fuzzer" in
aflpp)
    sut="$T/aflpp/$bin"
    [[ -x "$sut" ]] || { echo "missing $sut: run build_target.sh $prog aflpp" >&2; exit 1; }
    cmd=("$root/fuzzers/aflplusplus/afl-fuzz" -i "$seeds" -o "$out" -t 100 -m none
         -- "$sut" "${targs[@]}")
    ;;
hexcite)
    h="$T/hexcite"
    for f in oracle/c.out tracer/c.out hexcite.map libzafl; do
        [[ -e "$h/$f" ]] || { echo "missing $h/$f: run scripts/lab/zafl_target.sh $prog" >&2; exit 1; }
    done
    export LD_LIBRARY_PATH="$h/libzafl${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    # HeXcite as released accepts only Mach-O (macOS) files in check_binary()
    # and rejects every Linux binary. Its own switch skips that check, which
    # otherwise only looks for AFL instrumentation, ASan and persistent mode
    # (none used here), so HeXcite's code stays unmodified.
    export AFL_SKIP_BIN_CHECK=1
    # The binary after "--" is only a placeholder: hexcite-afl runs the
    # oracle (-O) and tracer (-T) it copies into its output directory.
    cmd=("$root/fuzzers/hexcite/hexcite-afl" -i "$seeds" -o "$out" -t 100+ -m none
         -O "$h/oracle/c.out" -T "$h/tracer/c.out" -B "$h/hexcite.map"
         -- "$h/oracle/c.out" "${targs[@]}")
    ;;
fuzzbiosis)
    # As instrument/run_trap.sh ("fuzzbiosis" = config 9: in-process target,
    # state reset, de-instrumentation). The target is linked into afl-fuzz;
    # de-instrumentation rebuilds it from a private copy of the build output.
    [[ $stdin_input == 0 ]] || { echo "$prog: stdin targets are not supported by Fuzzbiosis yet" >&2; exit 1; }
    O="$T/fuzzbiosis/output"
    fb="$T/fuzzbiosis/AFLplusplus"
    run="$res/run"
    mkdir -p "$run/bin"
    for f in fuzzbiosis.ll remove_edge fuzzbiosis.o track.o fuzzbiosis-archive.sh fuzzbiosis.deinstr.env; do
        cp "$O/$f" "$run/" || { echo "missing $O/$f: run build_target.sh $prog fuzzbiosis" >&2; exit 1; }
    done
    cp "$fb/afl-fuzz" "$fb/afl-fuzz-relink.sh" "$run/bin/"
    records="$res/trap_records"; mkdir -p "$records"
    export AFL_TRAP_MODE=1 AFL_MAP_SIZE=65536 AFL_NO_FASTRESUME=1
    export LOG_FILE="$res/fuzzer_log_file"
    export FOR_DE_INSTRUMENT=1
    export META_DATA_FILE="$records/fuzzer_meta_data.txt"
    export LOOP_THRESHOLD_FILE="$records/fuzzer_loop_threshold.txt"
    export FUZZBIOSIS_RESET_LOG="$records/fuzzer_reset_log.txt"
    : >"$META_DATA_FILE"; : >"$LOOP_THRESHOLD_FILE"
    export OUTPUT_HOME="$run"
    # shellcheck source=/dev/null
    source "$run/fuzzbiosis.deinstr.env"
    export DE_EDGE_MAX=4000
    export FUZZBIOSIS_TARGET_ARGS="${targs[*]}"   # @@ = the in-memory input
    cmd=("$run/bin/afl-fuzz" -i "$seeds" -o "$out" -t 100 -m none -- /proc/self/exe)
    cd "$run"
    ;;
*)
    echo "unknown fuzzer: $fuzzer (aflpp, hexcite, fuzzbiosis)" >&2; exit 1 ;;
esac

{
    echo "date: $(date -u +%FT%TZ)  host: $(hostname)  core: ${CORE:-any}  seconds: $secs"
    echo "repo: $(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "seeds: $(ls "$seeds" | wc -l) files in ${seeds#$root/}"
    echo "stdin input: $stdin_input"
    echo "cmd: ${pin[*]} ${cmd[*]}"
    env | grep -E '^(AFL_|FUZZBIOSIS_|DE_|FOR_DE|OUTPUT_HOME|META_DATA|LOOP_THRESHOLD|LD_LIBRARY_PATH)' | sort
} >"$res/cmd.txt"

echo "$prog $fuzzer trial $trial: ${secs}s -> ${res#$root/}"
rc=0
"${pin[@]}" timeout -s INT --kill-after=120 "$secs" "${cmd[@]}" >"$res/run.log" 2>&1 </dev/null || rc=$?
# 124 = time limit reached (the normal end of a trial).
echo "$prog $fuzzer trial $trial: afl-fuzz exited with $rc$([[ $rc == 124 ]] && echo ' (time limit)')"
[[ $rc == 0 || $rc == 124 ]]
