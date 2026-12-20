#!/usr/bin/env python3
"""Check HeXcite's address -> file-offset assumption on a ZAFL oracle.

hexcite-mapper.py and hexcite-afl locate an oracle instruction in c.out at
file offset (vaddr - 0x400000). That holds only where Zipr laid the output
out so that every PT_LOAD has p_offset == p_vaddr - 0x400000. For each
Jump Mistargeting candidate (an unsplit critical edge, matched exactly as the
mapper matches it) this prints how the naive offset compares with the real
one from the program headers and what Capstone decodes at each.

    python3 scripts/lab/hexcite_check.py unibench/targets/jq/hexcite
"""
import importlib.util, os, struct, sys
from collections import Counter
from capstone import Cs, CS_ARCH_X86, CS_MODE_64

d = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "mapper", os.path.join(here, "../../fuzzers/hexcite/hexcite-mapper.py"))
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)

cout = os.path.join(d, "oracle/c.out")
data = open(cout, "rb").read()

# PT_LOAD segments of the 64-bit little-endian oracle.
e_phoff, = struct.unpack_from("<Q", data, 0x20)
e_phentsize, e_phnum = struct.unpack_from("<HH", data, 0x36)
loads = []
print("PT_LOAD segments of oracle/c.out:")
for i in range(e_phnum):
    p_type, p_flags, p_off, p_vaddr, _, p_filesz, p_memsz, _ = \
        struct.unpack_from("<IIQQQQQQ", data, e_phoff + i * e_phentsize)
    if p_type == 1:
        loads.append((p_vaddr, p_off, p_filesz))
        ok = "ok" if p_off == p_vaddr - 0x400000 else "DIFFERS"
        print(f"  vaddr {p_vaddr:#x} off {p_off:#x} filesz {p_filesz:#x} "
              f"memsz {p_memsz:#x}  off==vaddr-0x400000: {ok}")
print(f"  file size {len(data):#x}")

def real_off(va):
    for v, o, sz in loads:
        if v <= va < v + sz:
            return o + va - v
    return None

md = Cs(CS_ARCH_X86, CS_MODE_64)
def dec(off):
    if off is None or off >= len(data):
        return "outside file"
    ins = list(md.disasm(data[off:off + 15], 0))
    return f"{ins[0].mnemonic} ({ins[0].size}B)" if ins else "undecodable"

ozipr = m.load_zipr_map(os.path.join(d, "oracle/zipr.map"))
tzax = m.load_zax_map(os.path.join(d, "tracer/zax.map"))
oceb = m.load_ceb_map(os.path.join(d, "oracle/ceb.map"))
tceb = m.load_ceb_map(os.path.join(d, "tracer/ceb.map"))
ziprByInsn = {}
for z in ozipr:
    ziprByInsn.setdefault(z.insn, []).append(z)
zaxInsns = Counter(z.insn for z in tzax)

stats = Counter(); samples = []
for o in oceb:
    if o.broken == "true":
        continue
    tc = [t for t in tceb if t.insnOld == o.insnOld and t.etype == o.etype]
    if len(tc) != 1 or zaxInsns[tc[0].insnNew] != 1:
        continue
    zs = ziprByInsn.get(o.insnOld, [])
    if len(zs) != 1:
        continue
    z = zs[0]; va = int(z.addr, 16)
    naive = va - 0x400000 if va > 0x400000 else va
    real = real_off(va)
    naiveD, realD = dec(naive), dec(real)
    key = ("same offset" if naive == real else "offset differs",
           "real: " + realD.split(" (")[0] + (" 6B" if "(6B)" in realD else " not-6B"),
           "naive: " + ("6B" if "(6B)" in naiveD else naiveD if "(" not in naiveD else "not-6B"))
    stats[key] += 1
    if (naive != real or "(6B)" not in naiveD) and len(samples) < 8:
        samples.append(f"  {z.addr} zipr.map mnem={z.mnem}: naive@{naive:#x} {naiveD}; "
                       f"real@{real if real is None else hex(real)} {realD}")

print(f"\nJump Mistargeting candidates: {sum(stats.values())}")
for k, n in stats.most_common():
    print(f"  {n:6d}  {k[0]:15s} {k[1]:24s} {k[2]}")
if samples:
    print("examples:"); print("\n".join(samples))
