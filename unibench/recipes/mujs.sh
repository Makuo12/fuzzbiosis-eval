# mujs 1.0.2. UniBench builds it with: make
#
# Run by scripts/build_target.sh in a fresh copy of the source, with CC,
# CFLAGS and LDFLAGS set for the fuzzer being built.

# The binary (relative to the build directory), and the libraries it needs
# at the Fuzzbiosis link. extract-bc gives mujs's own code, not the libraries
# make linked it with. -lstdc++ is always added.
BIN=build/release/mujs
FB_LIBS="-lm"

recipe_build() {
    # The rule for the binary does not create its output directory.
    mkdir -p build/release

    # Set on the make command line, so they replace the makefile's own flags:
    # -Os (every fuzzer uses the same $OPT) and -Wl,-s (strips the symbols).
    echo "Building mujs"
    make -j"$JOBS" CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS" "$BIN"
}
