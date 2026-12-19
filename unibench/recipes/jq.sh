# jq 1.5. UniBench builds it with: ./configure --disable-shared && make
# Run by scripts/build_target.sh in a fresh copy of the source, with
# CC/CXX/CFLAGS/CXXFLAGS/LDFLAGS set for the fuzzer being built.
#
# Oniguruma (regex builtins) is not in the image, so configure leaves it
# out for every fuzzer alike: jq is then all its own code, which every
# fuzzer instruments in full.

BIN=jq            # binary, relative to the build directory
FB_LIBS="-lm"     # libraries the Fuzzbiosis link needs (extract-bc gives jq's own code only)

recipe_build() {
    ./configure --disable-shared --disable-docs --disable-maintainer-mode \
        CC="$CC" CFLAGS="$CFLAGS" LDFLAGS="$LDFLAGS"
    make -j"$JOBS" jq
}
