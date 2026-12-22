# jq 1.5. UniBench builds it with: ./configure --disable-shared && make
#
# Run by scripts/build_target.sh in a fresh copy of the source, with CC,
# CFLAGS and LDFLAGS set for the fuzzer being built.

# The binary (relative to the build directory), and the libraries it needs
# at the Fuzzbiosis link. extract-bc gives jq's own code, not the libraries
# make linked it with. -lstdc++ is always added.
BIN=jq
FB_LIBS="-lm"

recipe_build() {
    # Oniguruma (regex builtins) is not in the image, so configure leaves it
    # out for every fuzzer alike: jq is then all its own code, which every
    # fuzzer instruments in full.
    echo "Configuring jq"
    ./configure --disable-shared --disable-docs --disable-maintainer-mode \
        CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS"

    echo "Building jq"
    make -j"$JOBS" jq
}
