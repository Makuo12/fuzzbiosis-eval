# ZAFL + Zipr as of September 2021, for HeXcite (released 26 Dec 2021).
#
# Why not the official ZAFL image: today's Zipr/IRDB gives inserted
# instrumentation new instruction IDs, so the first entry of each block in
# the tracer's zax.map is no longer the block's original instruction, and
# hexcite-mapper.py (which matches oracle zipr.map and tracer zax.map by
# that ID) maps nothing. HeXcite is evaluated as released, so it gets the
# rewriter of its time:
#   ZAFL    691d2c3e  2021-09-24  last ZAFL commit before HeXcite's release
#   libzafl ff34d1ce             (ZAFL's submodule at that commit)
#   Zipr    9aeedad8  2021-09-24  same-day Zipr ("speedup" merges of both)
# Base Ubuntu 20.04: one of the OSes Zipr's 2021 CI built on.
#
#   docker build --platform linux/amd64 -t fuzzbiosis-zafl2021 docker/zafl-2021
#   docker run --rm -v <dir>:/io fuzzbiosis-zafl2021 /io/bin /io/bin.zafl [zafl.sh args]
FROM ubuntu:20.04
# Zipr's and ZAFL's set_env_vars are bash ([[ ]]); /bin/sh (dash) leaves
# PS_INSTALL unset.
SHELL ["/bin/bash", "-c"]

ARG ZIPR_COMMIT=9aeedad8
ARG ZAFL_COMMIT=691d2c3e
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC

# build-essential: Zipr's SConscript builds capstone with `make` and keystone
# with CMake ("Unix Makefiles"); --no-install-recommends leaves make out.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates git sudo lsb-release rsync wget file time \
        python3 python-is-python3 build-essential make \
        scons bison flex gcc g++ nasm sharutils gcc-multilib g++-multilib \
        autoconf libelf-dev coreutils makeself cmake pkg-config \
        postgresql postgresql-client libpqxx-dev libxml2-dev dpkg fakeroot \
    && rm -rf /var/lib/apt/lists/*

# Zipr's scripts use $USER, sudo and `sudo -u postgres`, as in its CI.
RUN useradd -m -s /bin/bash zuser \
    && echo 'zuser ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/zuser \
    && mkdir -p /opt/ps_zipr && chown zuser:zuser /opt/ps_zipr
USER zuser
ENV USER=zuser HOME=/home/zuser
WORKDIR /home/zuser

# Zipr (peasoup) at the pinned commit, with the submodules it pinned.
RUN git clone https://git.zephyr-software.com/opensrc/zipr.git /opt/ps_zipr \
    && cd /opt/ps_zipr && git checkout -q ${ZIPR_COMMIT} \
    && git submodule sync --recursive && git submodule update --init --recursive \
    && git log -1 --format='zipr %H %ad' --date=short

# PEDI (Zipr's installer) needs manifest.txt.config, made by --setup; the labels
# are those of Zipr's 2021 cicd_testing/deploy.sh (ps, zipr, stars: no IDA).
RUN cd /opt/ps_zipr && . ./set_env_vars \
    && sudo -E ./get-peasoup-packages.sh all \
    && $PEDI_HOME/pedi --setup -m manifest.txt -l ps -l zipr -l stars -i $PS_INSTALL \
    && ./build-all.sh \
    && sudo service postgresql start \
    && ./postgres_setup.sh \
    && sudo service postgresql stop

# ZAFL at the pinned commit (libzafl comes as its submodule).
RUN git clone https://git.zephyr-software.com/opensrc/zafl.git /home/zuser/zafl \
    && cd /home/zuser/zafl && git checkout -q ${ZAFL_COMMIT} \
    && git submodule sync --recursive && git submodule update --init --recursive \
    && git log -1 --format='zafl %H %ad' --date=short \
    && git -C libzafl log -1 --format='libzafl %H %ad' --date=short
RUN cd /opt/ps_zipr && . ./set_env_vars \
    && cd /home/zuser/zafl && . ./set_env_vars \
    && scons -j"$(nproc)" \
    && ls -l libzafl/lib/libzafl.so

COPY --chown=zuser:zuser run_zafl.sh /home/zuser/run_zafl.sh
RUN chmod +x /home/zuser/run_zafl.sh
ENTRYPOINT ["/home/zuser/run_zafl.sh"]
