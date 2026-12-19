# Fuzzbiosis evaluation environment: one image for Owl (via Apptainer),
# the lab machine and readers (via Docker).
#
# The image holds only the toolchain. The fuzzers and targets live in the
# repo, which is mounted at /bench; scripts/build_fuzzers.sh builds them there.
# (Fuzzbiosis's afl-fuzz relinks itself during fuzzing, so its build tree
# must be writable, which the mount is and the image is not under Apptainer.)
#
# HeXcite's binary rewriting (ZAFL/Zipr) runs in the official ZAFL image,
# pinned in docker/versions.env; it is only a build step, done before trials.
#
#   docker build --platform linux/amd64 -t fuzzbiosis-eval docker/
FROM ubuntu:24.04

ARG LLVM_VERSION=20
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC

# Base tools and the build dependencies of the UniBench and Magma targets.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl wget gnupg git unzip xz-utils file time sudo \
        build-essential gcc g++ gcc-multilib make cmake ninja-build \
        autoconf automake autopoint libtool pkg-config m4 gettext texinfo \
        bison flex gawk nasm yasm tcl \
        python3 python3-pip python3-venv python3-capstone python3-pyelftools \
        gdb strace linux-tools-common \
        zlib1g-dev libexpat1-dev libglib2.0-dev libpng-dev libjpeg-dev \
        libtiff-dev libgif-dev libfreetype-dev libfontconfig-dev \
        libncurses-dev libreadline-dev libxml2-dev liblzma-dev libssl-dev \
    && rm -rf /var/lib/apt/lists/*

# LLVM 20 from apt.llvm.org: the same major version as Owl's
# LLVM/20.1.8 module, so the Fuzzbiosis pass plugin, opt and clang agree.
RUN wget -qO- https://apt.llvm.org/llvm-snapshot.gpg.key \
        | gpg --dearmor -o /usr/share/keyrings/llvm.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/llvm.gpg] http://apt.llvm.org/noble/ llvm-toolchain-noble-${LLVM_VERSION} main" \
        > /etc/apt/sources.list.d/llvm.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        clang-${LLVM_VERSION} llvm-${LLVM_VERSION} llvm-${LLVM_VERSION}-dev \
        lld-${LLVM_VERSION} libclang-rt-${LLVM_VERSION}-dev \
    && rm -rf /var/lib/apt/lists/*

# wllvm: whole-program bitcode for the Fuzzbiosis pass.
RUN pip3 install --no-cache-dir --break-system-packages wllvm==1.3.1

ENV PATH=/usr/lib/llvm-${LLVM_VERSION}/bin:$PATH \
    LLVM_CONFIG=llvm-config-${LLVM_VERSION} \
    LLVM_CC_NAME=clang-${LLVM_VERSION} \
    LLVM_CXX_NAME=clang++-${LLVM_VERSION} \
    LLVM_COMPILER=clang

WORKDIR /bench
CMD ["/bin/bash"]
