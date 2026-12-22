# cflow 1.6. UniBench builds it with: ./configure && make
#
# Run by scripts/build_target.sh in a fresh copy of the source, with CC,
# CFLAGS and LDFLAGS set for the fuzzer being built.

# The binary (relative to the build directory), and the libraries it needs
# at the Fuzzbiosis link: none (-lstdc++ is always added).
BIN=src/cflow
FB_LIBS=""

recipe_build() {
    # clang 16 and later reject an old function pointer in gnu/obstack.c;
    # make it a warning again instead of changing the source.
    local flags="$CFLAGS -Wno-error=incompatible-function-pointer-types"

    # --disable-nls: no translated messages. They are not part of parsing.
    echo "Configuring cflow"
    ./configure --disable-nls CC="$CC" CFLAGS="$flags" LDFLAGS="$LDFLAGS"

    # gnu/ is cflow's bundled library, src/ the program. The other
    # directories are only docs, translations and tests.
    echo "Building cflow"
    make -j"$JOBS" -C gnu
    make -j"$JOBS" -C src cflow
}
