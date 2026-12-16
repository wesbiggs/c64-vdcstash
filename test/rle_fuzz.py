#!/usr/bin/env python3
"""Fuzz lib/vdcstash_rle.inc in the simulator (tools/vdcsim.py) against a reference in Python.

For random data, lengths and VDC addresses it calls to_vdc_stash_rle and from_vdc_stash_rle in
build/RLETest.prg and checks that the stream in VDC RAM is the one the reference packer makes,
that it unpacks (by a separate reference unpacker) to the data, that from_vdc_stash_rle brings
the data back without writing past it, and that a stream that cannot fit is refused with VDC
RAM untouched.

    acme -f cbm -l build/RLETest.lbl -o build/RLETest.prg test/RLETest.asm
    python3 test/rle_fuzz.py [iterations]
"""
import io
import os
import random
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import vdcsim  # noqa: E402

SRC, DST = 0x2000, 0x6000


def pack(d):
    """The packer's greedy choice, written out plainly."""
    out, i, n = [n_ & 0xFF for n_ in (len(d), len(d) >> 8)], 0, len(d)
    while i < n:
        cap = min(n - i, 255)
        r = 1
        while r < cap and r < 130 and d[i + r] == d[i]:
            r += 1
        if r >= 3:
            out += [0x80 + r - 3, d[i]]
            i += r
            continue
        y = 1
        while y < cap and y < 128:
            if y + 2 < cap and d[i + y] == d[i + y + 1] == d[i + y + 2]:
                break
            y += 1
        out += [y - 1] + list(d[i:i + y])
        i += y
    return out


def unpack(s):
    """The stream format, as the library's header describes it."""
    n, i, out = s[0] | (s[1] << 8), 2, []
    while len(out) < n:
        c = s[i]
        if c < 0x80:
            out += s[i + 1:i + 2 + c]
            i += c + 2
        else:
            out += [s[i + 1]] * (c - 0x80 + 3)
            i += 2
    assert len(out) == n
    return out, i


def data(rng):
    n = rng.choice([0, 1, 2, 3, 4, rng.randint(0, 300), rng.randint(0, 3000), rng.randint(0, 8000)])
    alphabet = rng.choice([2, 3, 16, 256])
    d = []
    while len(d) < n:
        if rng.random() < 0.5:
            d += [rng.randrange(alphabet)] * rng.choice([1, 2, 3, 4, rng.randint(1, 300)])
        else:
            d += [rng.randrange(alphabet) for _ in range(rng.randint(1, 300))]
    return bytes(d[:n])


def main():
    iterations = int(sys.argv[1]) if len(sys.argv) > 1 else 300
    labels = {}
    for line in open("build/RLETest.lbl"):
        m = re.match(r"\s*(\w+)\s*=\s*\$([0-9a-fA-F]+)", line)
        if m:
            labels[m.group(1)] = int(m.group(2), 16)

    failures = 0
    for kb in (16, 64):
        rng = random.Random(kb)
        mpu, mem, vdc, _ = vdcsim.machine("build/RLETest.prg", kb, (0, 40), kb, io.StringIO())
        size = kb * 1024
        vdcsim.call(mpu, labels["vdc_stash_size_kb"])
        assert mpu.a == kb, mpu.a

        def word(name, value=None):
            a = labels[name]
            if value is None:
                return mem[a] | (mem[a + 1] << 8)
            mem[a], mem[a + 1] = value & 0xFF, (value >> 8) & 0xFF

        refused = 0
        for it in range(iterations):
            d = data(rng)
            want = pack(d)
            assert unpack(want)[0] == list(d)
            if rng.random() < 0.2:      # near the end: may not fit
                v = size - rng.randint(1, len(want) + 20)
                v = max(v, 0)
            else:
                v = rng.randrange(0, size - len(want) + 1)
            fits = v + len(want) <= size
            for i, b in enumerate(d):
                mem[SRC + i] = b
            before = bytes(vdc.ram[:size])
            word("vs_dram", SRC)
            word("vs_len", len(d))
            word("vs_vdc", v)
            vdcsim.call(mpu, labels["to_vdc_stash_rle"])
            carry = mpu.p & 1
            got = list(vdc.ram[v:v + len(want)]) if fits else None
            problem = None
            if word("vs_dram") != SRC or word("vs_len") != len(d) or word("vs_vdc") != v:
                problem = "parameters changed"
            elif not fits:
                refused += 1
                if not carry:
                    problem = "not refused"
                elif bytes(vdc.ram[:size]) != before:
                    problem = "refused, but VDC RAM changed"
            elif carry:
                problem = "refused, but fits"
            elif word("vs_packed") != len(want):
                problem = "vs_packed %d, want %d" % (word("vs_packed"), len(want))
            elif got != want:
                problem = "stream differs from the reference"
            else:
                for i in range(len(d) + 1):
                    mem[DST + i] = (d[i] ^ 0xFF) if i < len(d) else 0xEE
                word("vs_dram", DST)
                word("vs_packed", 0)
                vdcsim.call(mpu, labels["from_vdc_stash_rle"])
                back = bytes(mem[DST:DST + len(d)])
                if mpu.p & 1:
                    problem = "unpack refused"
                elif back != d:
                    problem = "unpacked data differs"
                elif mem[DST + len(d)] != 0xEE:
                    problem = "unpack wrote past the end"
                elif word("vs_unpacked") != len(d) or word("vs_packed") != len(want):
                    problem = "unpack counts wrong"
                elif len(d) > 0:        # one byte short: refused, nothing written
                    word("vs_len", len(d) - 1)
                    mem[DST] = d[0] ^ 0xFF
                    vdcsim.call(mpu, labels["from_vdc_stash_rle"])
                    if not mpu.p & 1 or mem[DST] != d[0] ^ 0xFF:
                        problem = "short vs_len not refused"
            if problem:
                failures += 1
                if failures > 20:
                    sys.exit("FAIL: too many failures")
                print("%d KB, #%d: %s (len %d at $%04X, packed %d)" % (kb, it, problem, len(d), v, len(want)))
        print("%d KB: %d round trips, %d refused as too big, %d VDC writes lost"
              % (kb, iterations, refused, vdc.lost))
    print("FAIL" if failures else "PASS")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
