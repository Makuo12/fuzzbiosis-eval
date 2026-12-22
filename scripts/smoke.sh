#!/usr/bin/env bash
# Smoke test: run each fuzzer briefly on one program and summarise its stats.
# Run inside the container:
#
#   scripts/smoke.sh <program> [seconds per fuzzer, default 120] [fuzzers...]
#
# Default fuzzers: aflpp, hexcite, fuzzbiosis (in-process) and cgt_all_crit_de
# (fork-server Fuzzbiosis with deterministic stages and de-instrumentation).
# scripts/run_trial.sh lists the others.
#
# Uses scripts/run_trial.sh with trial name "smoke" (results/<program>/<fuzzer>/
# trial-smoke/, replaced on every smoke run). The fuzzers run one after another.
set -uo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prog="${1:?usage: smoke.sh <program> [seconds] [fuzzers...]}"
secs="${2:-120}"
shift $(( $# >= 2 ? 2 : 1 ))
fuzzers=("$@"); [[ ${#fuzzers[@]} -gt 0 ]] || fuzzers=(aflpp hexcite fuzzbiosis cgt_all_crit_de)

stat() { grep -m1 "^$2 *:" "$1" 2>/dev/null | sed 's/^[^:]*: *//'; }

summary=()
for f in "${fuzzers[@]}"; do
    rm -rf "$root/results/$prog/$f/trial-smoke"
    "$root/scripts/run_trial.sh" "$prog" "$f" smoke "$secs"; rc=$?
    d="$root/results/$prog/$f/trial-smoke"
    s="$d/out/default/fuzzer_stats"; [[ -f "$s" ]] || s="$d/out/fuzzer_stats"   # AFL++ / AFL 2.52b
    if [[ -f "$s" ]]; then
        execs=$(stat "$s" execs_done); eps=$(stat "$s" execs_per_sec)
        corpus=$(stat "$s" corpus_count); [[ -n "$corpus" ]] || corpus=$(stat "$s" paths_total)
        crashes=$(stat "$s" saved_crashes); [[ -n "$crashes" ]] || crashes=$(stat "$s" unique_crashes)
        hangs=$(stat "$s" saved_hangs); [[ -n "$hangs" ]] || hangs=$(stat "$s" unique_hangs)
        st=ok; note=""
        [[ "${corpus:-0}" -gt "$(ls "$root/unibench/seeds/$prog" | wc -l)" ]] || note="no new paths"
        [[ $rc == 0 ]] || { st=FAIL; note="exit $rc"; }
    else
        st=FAIL; execs=-; eps=-; corpus=-; crashes=-; hangs=-
        note="no fuzzer_stats: see ${d#$root/}/run.log"
    fi
    summary+=("$(printf '%-15s %-6s %10s %10s %8s %8s %8s  %s' "$f" "$st" "$execs" "$eps" "$corpus" "$crashes" "$hangs" "$note")")
done
echo
printf '%-15s %-6s %10s %10s %8s %8s %8s  %s\n' fuzzer status execs exec/s corpus crashes hangs note
printf '%s\n' "${summary[@]}"
