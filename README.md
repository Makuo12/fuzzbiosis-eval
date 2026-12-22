# Fuzzbiosis evaluation

Artifact for reproducing the Fuzzbiosis evaluation (UniBench and Magma v1.3).

```
docker/         Dockerfile of the evaluation image (Ubuntu 24.04, LLVM 20) + pinned image digests
scripts/        build_fuzzers.sh; lab/ (Docker) and owl/ (Apptainer + Slurm) wrappers
fuzzers/        all fuzzers compared in the paper
  aflplusplus/  stock AFL++ (baseline, default fork-server config)
  hexcite/      HeXcite (binary-only, coverage-guided tracing)
  fuzzbiosis/   Fuzzbiosis: instrument/, AFLplusplus/ (in-process, branch fuzzbiosis)
                and AFLplusplus-fuzzer/ (fork-server modes, branch fuzzer)
unibench/       UniBench, pinned versions from unifuzz/unibench
  build/        one build script per program: how it is built for every fuzzer
  harness/      target arguments for the fork-server harness
  targets/      extracted sources and per-fuzzer builds
  seeds/        filtered seeds (finish within 100 ms on every fuzzer)
  scripts/      common/ build+run logic, owl/ Slurm wrappers, lab/ local Linux runner
magma-v1.3/     Magma v1.3 (HexHive/magma PR #180)
```

## Get it

```bash
git clone https://github.com/Makuo12/fuzzbiosis-eval.git
cd fuzzbiosis-eval
git submodule update --init      # one level only: not --recursive
unibench/scripts/common/extract.sh
```

The fuzzers and UniBench are git submodules pinned to the commits in
`VERSIONS.md`. Do not use `--recursive`: AFL++ has its own submodules
(QEMU, Nyx, Unicorn, CoreSight, ...), several GB that the evaluation does not
use, since only AFL++'s LLVM mode is built.

## Quick start

Lab machine or your own (Docker, x86-64 Linux):

```bash
scripts/lab/build_image.sh
scripts/lab/in-container.sh scripts/build_fuzzers.sh
```

Then, per UniBench program (jq as the example):

```bash
unibench/scripts/common/fetch_seeds.sh jq                  # UniBench's seeds
scripts/lab/in-container.sh unibench/build/jq.sh           # AFL++, coverage, HeXcite, Fuzzbiosis builds
scripts/lab/zafl_target.sh jq                              # HeXcite: ZAFL rewrite + oracle/tracer map
scripts/lab/in-container.sh scripts/smoke.sh jq            # 2 min of each fuzzer
scripts/lab/in-container.sh scripts/run_trial.sh jq aflpp 1   # one 24 h trial
```

Owl cluster (Apptainer + Slurm): build the image with Docker elsewhere
(`SAVE=1 scripts/lab/build_image.sh`), copy `images/fuzzbiosis-eval.tar` to
`images/` on Owl, then:

```bash
scripts/owl/build_image.sh
mkdir -p logs/slurm && sbatch scripts/owl/build_fuzzers.slurm
```
