#!/usr/bin/env python3
"""Lay out a ZAFL/Zipr oracle so that file offset == vaddr - 0x400000.

HeXcite (hexcite-mapper.py and hexcite-afl) finds an oracle instruction in
c.out at file offset (vaddr - 0x400000). Zipr packs PT_LOAD segments back to
back in the file, so after a segment with no file bytes (filesz < memsz) every
later segment sits earlier in the file than that, and HeXcite would read and
patch the wrong bytes. This moves each loadable segment's bytes to
vaddr - 0x400000, filling the gaps with zeros, and updates the program and
section header offsets. Memory contents, entry point and all virtual addresses
are unchanged, so the program runs exactly as before; HeXcite itself is not
modified.

    python3 scripts/lab/hexcite_layout.py <oracle/c.out>

Rewrites the file in place (keeping <file>.packed), or leaves it alone when it
is already laid out this way. Exits non-zero if it cannot.
"""
import os, shutil, struct, sys

BASE = 0x400000
PT_LOAD = 1

def die(msg):
    sys.exit(f"hexcite_layout: {msg}")

path = sys.argv[1]
data = bytearray(open(path, "rb").read())
if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
    die(f"{path}: not a 64-bit little-endian ELF")

e_phoff, e_shoff = struct.unpack_from("<QQ", data, 0x20)
e_phentsize, e_phnum, e_shentsize, e_shnum = struct.unpack_from("<HHHH", data, 0x36)

def phdrs():
    for i in range(e_phnum):
        at = e_phoff + i * e_phentsize
        yield at, struct.unpack_from("<IIQQQQQQ", data, at)

# Loadable segments with file bytes: (file offset, size, wanted offset).
regions = []
for _, (p_type, _, off, vaddr, _, filesz, _, _) in phdrs():
    if p_type == PT_LOAD and filesz:
        if vaddr < BASE:
            die(f"PT_LOAD at {vaddr:#x} is below {BASE:#x}")
        regions.append((off, filesz, vaddr - BASE))
regions.sort()
if all(off == want for off, _, want in regions):
    print(f"hexcite_layout: {path}: already file offset == vaddr - {BASE:#x}")
    sys.exit(0)

# Each region moves forward by delta = want - off; deltas must not shrink and
# moved regions must not overlap, else the layout cannot be fixed by padding.
deltas = []
prev_end = 0
for off, size, want in regions:
    d = want - off
    if d < 0 or (deltas and d < deltas[-1][1]):
        die(f"segment at file offset {off:#x} would have to move backwards")
    if want < prev_end:
        die(f"segments would overlap at {want:#x}")
    deltas.append((off, d))
    prev_end = want + size

def shift(x):
    """New offset of original file offset x: the delta of the last region
    starting at or before x (bytes before the first region stay put)."""
    d = 0
    for start, dd in deltas:
        if start <= x:
            d = dd
    return x + d

# Copy each stretch between region starts to its new place; gaps stay zero.
cuts = sorted({0, len(data)} | {start for start, _ in deltas})
new = bytearray(shift(len(data) - 1) + 1)
for a, b in zip(cuts, cuts[1:]):
    new[shift(a):shift(a) + (b - a)] = data[a:b]

# Verify, before the headers change: every loadable segment's bytes are at vaddr - BASE and unchanged.
for _, (p_type, _, off, vaddr, _, filesz, _, _) in phdrs():
    if p_type == PT_LOAD and filesz:
        want = vaddr - BASE
        if new[want:want + filesz] != data[off:off + filesz]:
            die(f"segment {vaddr:#x} did not land at {want:#x}")

# Program headers (e_phoff is in the first region, so it does not move).
for at, (p_type, flags, off, vaddr, paddr, filesz, memsz, align) in phdrs():
    if p_type == PT_LOAD and not filesz:
        noff = vaddr - BASE           # no file bytes: just keep it congruent
    else:
        noff = shift(off)
    struct.pack_into("<Q", new, shift(at) + 8, noff)

# Section headers.
new_shoff = shift(e_shoff) if e_shoff else 0
struct.pack_into("<Q", new, 0x28, new_shoff)
for i in range(e_shnum if e_shoff else 0):
    at = new_shoff + i * e_shentsize
    sh_offset, = struct.unpack_from("<Q", new, at + 0x18)
    struct.pack_into("<Q", new, at + 0x18, shift(sh_offset))

shutil.copy2(path, path + ".packed")
tmp = path + ".tmp"
with open(tmp, "wb") as f:
    f.write(new)
os.chmod(tmp, os.stat(path).st_mode)
os.replace(tmp, path)
moved = sum(1 for _, d in deltas if d)
print(f"hexcite_layout: {path}: moved {moved} segment(s) to file offset == "
      f"vaddr - {BASE:#x} (+{deltas[-1][1]:#x} bytes; original kept as "
      f"{os.path.basename(path)}.packed)")
