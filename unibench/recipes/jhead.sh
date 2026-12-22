# jhead 3.00. UniBench builds it with: make
#
# Run by scripts/build_target.sh in a fresh copy of the source, with CC,
# CFLAGS and LDFLAGS set for the fuzzer being built.

# The binary (relative to the build directory), and the libraries it needs
# at the Fuzzbiosis link. extract-bc gives jhead's own code, not the libraries
# make linked it with. -lstdc++ is always added.
BIN=jhead
FB_LIBS="-lm"

recipe_build() {
    # CFLAGS on the make command line replaces the makefile's own -O3, so
    # every fuzzer uses the same $OPT.
    # The makefile has no LDFLAGS, so the link flags go in with CC (HeXcite
    # needs -no-pie at the link; compile steps ignore it).
    echo "Building jhead"
    make -j"$JOBS" CC="$CC $LDFLAGS" CFLAGS="$CFLAGS" jhead
}
