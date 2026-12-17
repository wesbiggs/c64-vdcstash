#!/usr/bin/env python3
"""Test source/BasicSwap.asm in the simulator (tools/vdcsim.py), with 16 and 64 KB of VDC RAM.

It runs the loader as RUN would, then swaps tokenized BASIC programs with SYS 49152 and checks
the program in memory, BASIC's pointers, the line links, VDC RAM and what was printed: the empty
start, program A and B back and forth, a directory listing, the refusals (a running program, too
big for the VDC, no room under MEMSIZ), SYS 49155, an invalid header, and a second install
keeping what the VDC holds.

    make basicswap
    python3 test/basicswap_test.py
"""
import io
import os
import random
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
import vdcsim  # noqa: E402

PRG = os.path.join(os.path.dirname(__file__), "..", "build", "BasicSwap.prg")
SWAP, EMPTY = 49152, 49155
TXTTAB, VARTAB, ARYTAB, STREND, FRETOP, MEMSIZ, CURLIN, OLDTXT, DATPTR = (
    0x2B, 0x2D, 0x2F, 0x31, 0x33, 0x37, 0x39, 0x3D, 0x41)
BASE = 0x0801
PROGRAM, HEADER = 0x0010, 0x0000

failures = []


def check(cond, what):
    if not cond:
        failures.append(what)
        print("  FAIL: " + what)


def tokenize(lines, base=BASE, links=True):
    """Lines (number, bytes) as BASIC stores them at base, ending in a zero link."""
    out = bytearray()
    for num, body in lines:
        start = base + len(out)
        line = bytearray([0, 0, num & 0xFF, num >> 8]) + bytes(body) + b"\0"
        nxt = start + len(line)
        if links:
            line[0], line[1] = nxt & 0xFF, nxt >> 8
        else:
            line[0], line[1] = 0x01, 0x01  # wrong, but not the end: LINKPRG has to fix them
        out += line
    return bytes(out + b"\0\0")


def pet(s):
    return s.upper().encode("ascii")


PRINT, REM = 0x99, 0x8F
PROG_A = tokenize([(10, bytes([PRINT]) + b'"' + pet("this is program a") + b'"')])
PROG_B = tokenize([(10, bytes([PRINT]) + b'"' + pet("this is program b") + b'"'),
                   (20, bytes([PRINT]) + b'"' + pet("and it is longer") + b'"')])
# LOAD"$",8 makes one of these: a line per file, its blocks as the line number
DIRECTORY = tokenize([(0, b'\x12"' + pet("my disk         ") + b'" 01 2a')]
                     + [(1 + i % 40, b'   "' + pet("file%03d" % i).ljust(16) + b'" prg')
                        for i in range(140)]
                     + [(400, pet("blocks free."))])


def word(mem, a):
    return mem[a] | (mem[a + 1] << 8)


def put_word(mem, a, v):
    mem[a], mem[a + 1] = v & 0xFF, v >> 8


def put_program(mem, prog, links=True):
    if not links:
        prog = bytes([0x01, 0x01]) + prog[2:]
    for i, b in enumerate(prog):
        mem[BASE + i] = b
    put_word(mem, VARTAB, BASE + len(prog))


def in_memory(mem):
    return bytes(mem[BASE + i] for i in range(word(mem, VARTAB) - BASE))


def held(vdc):
    h = vdc.ram[HEADER:HEADER + 6]
    if bytes(h[:4]) != b"BSWP":
        return None
    n = h[4] | (h[5] << 8)
    return bytes(vdc.ram[PROGRAM:PROGRAM + n])


def links_ok(mem):
    p = BASE
    while word(mem, p) >> 8:
        q = p + 4
        while mem[q]:
            q += 1
        if word(mem, p) != q + 1:
            return False
        p = q + 1
    return p + 2 == word(mem, VARTAB)


def pointers_ok(mem):
    v = word(mem, VARTAB)
    return (word(mem, ARYTAB) == v and word(mem, STREND) == v
            and word(mem, FRETOP) == word(mem, MEMSIZ)
            and mem[OLDTXT + 1] == 0 and word(mem, DATPTR) == BASE - 1)


def sys_call(mpu, address):
    out = io.StringIO()
    mpu.out = out
    vdcsim.call(mpu, address)
    return out.getvalue()


def install(mpu, mem):
    """LOAD"BASICSWAP",8 and RUN"""
    load_addr, body, start = vdcsim.load(PRG)
    for i, b in enumerate(body):
        mem[load_addr + i] = b
    put_word(mem, VARTAB, load_addr + len(body))
    return sys_call(mpu, start)


def swap(mpu, mem, vdc, expect_mem, expect_vdc, what):
    """SYS 49152, which should leave expect_mem in memory and expect_vdc in the VDC."""
    for a in (ARYTAB, STREND, FRETOP, OLDTXT, DATPTR):  # as a program that ran leaves them
        put_word(mem, a, 0x1234)
    out = sys_call(mpu, SWAP)
    check(in_memory(mem) == expect_mem, what + ": the program in memory")
    check(held(vdc) == expect_vdc, what + ": the program in the VDC")
    check(links_ok(mem), what + ": line links")
    check(pointers_ok(mem), what + ": BASIC's pointers")
    check(("in memory: %d\n" % len(expect_mem)) in out
          and ("in the vdc: %d bytes" % len(expect_vdc)) in out, what + ": printed " + repr(out))
    return out


def run(kb, seed):
    print("%d KB, seed %d" % (kb, seed))
    rng = random.Random(seed)
    mpu, mem, vdc, _ = vdcsim.machine(PRG, kb=kb, busy=(0, 40), seed=seed)
    for i in range(len(vdc.ram)):
        vdc.ram[i] = rng.randrange(256)        # whatever VDC RAM held at power on
    put_word(mem, TXTTAB, BASE)
    put_word(mem, MEMSIZ, 0xA000)
    mem[CURLIN + 1] = 0xFF                     # direct mode
    cap = (0x4000 if kb == 16 else 0x10000) - PROGRAM
    empty = b"\0\0"

    out = install(mpu, mem)
    check("in the vdc: 2 bytes" in out, "install: printed " + repr(out))
    check(in_memory(mem) == empty and pointers_ok(mem), "install: NEW")
    check(held(vdc) == empty, "install: the VDC starts empty")

    put_program(mem, PROG_A)
    swap(mpu, mem, vdc, empty, PROG_A, "A out")
    swap(mpu, mem, vdc, PROG_A, empty, "A back")
    swap(mpu, mem, vdc, empty, PROG_A, "A out again")
    put_program(mem, PROG_B, links=False)      # B in memory, A out of the way in the VDC
    unlinked = bytes([0x01, 0x01]) + PROG_B[2:]
    swap(mpu, mem, vdc, PROG_A, unlinked, "A in, B out")  # B's wrong links stay as they were...
    swap(mpu, mem, vdc, PROG_B, PROG_A, "B in, A out")  # ...until it comes back in, relinked
    swap(mpu, mem, vdc, PROG_A, PROG_B, "A in again")

    put_program(mem, DIRECTORY)
    swap(mpu, mem, vdc, PROG_B, DIRECTORY, "directory out")
    swap(mpu, mem, vdc, DIRECTORY, PROG_B, "directory in")
    swap(mpu, mem, vdc, PROG_B, DIRECTORY, "directory out again")

    def refused(what, message):
        basic = lambda: bytes(mem[0x2B:0x43]) + bytes(mem[BASE:0xA000])
        before_mem, before_vdc = basic(), bytes(vdc.ram)
        out = sys_call(mpu, SWAP)
        check(message in out, what + ": printed " + repr(out))
        check(basic() == before_mem and bytes(vdc.ram) == before_vdc,
              what + ": changed nothing")

    mem[CURLIN + 1] = 0x00
    refused("running", "only in direct mode")
    mem[CURLIN + 1] = 0xFF
    put_word(mem, MEMSIZ, BASE + len(DIRECTORY) - 1)
    refused("no room", "does not")
    put_word(mem, MEMSIZ, 0xA000)

    if kb == 16:                               # 64 KB holds anything under $A000
        big = bytes(rng.randrange(1, 256) for _ in range(cap - 2)) + b"\0\0"
        put_program(mem, big[:-2] + b"\0\0\0")  # one byte more than fits
        refused("too big", "too big")
    # exactly as much as fits
    n = min(cap, 0xA000 - BASE)
    body = bytes(rng.randrange(1, 256) for _ in range(n - 7))
    full = bytes([0, 0, 1, 0]) + body + b"\0\0\0"
    full = bytes([(BASE + len(full) - 2) & 0xFF, (BASE + len(full) - 2) >> 8]) + full[2:]
    put_program(mem, full)
    swap(mpu, mem, vdc, DIRECTORY, full, "full size out")
    swap(mpu, mem, vdc, full, DIRECTORY, "full size in")

    out = sys_call(mpu, EMPTY)
    check(held(vdc) == empty and "in the vdc: 2 bytes" in out, "SYS 49155")
    check(in_memory(mem) == full, "SYS 49155 leaves memory alone")

    put_program(mem, PROG_A)
    swap(mpu, mem, vdc, empty, PROG_A, "A out after empty")
    put_program(mem, PROG_B)
    out = install(mpu, mem)                    # loading BasicSwap again keeps A
    check(held(vdc) == PROG_A and "in the vdc: %d bytes" % len(PROG_A) in out, "reinstall keeps")
    swap(mpu, mem, vdc, PROG_A, empty, "after reinstall")

    vdc.ram[HEADER] ^= 0xFF                    # a header that is not BasicSwap's
    put_program(mem, PROG_B)
    swap(mpu, mem, vdc, empty, PROG_B, "invalid header")
    vdc.ram[HEADER + 4], vdc.ram[HEADER + 5] = (cap + 1) & 0xFF, (cap + 1) >> 8
    swap(mpu, mem, vdc, empty, empty, "length past the end")  # B is lost: the header was bad

    check(vdc.lost == 0, "%d VDC writes lost" % vdc.lost)


def main():
    if not os.path.exists(PRG):
        sys.exit("build/BasicSwap.prg is missing: make basicswap")
    for kb in (16, 64):
        for seed in (1, 2):
            run(kb, seed)
    if failures:
        print("basicswap: %d failed" % len(failures))
        sys.exit(1)
    print("basicswap: all pass")


if __name__ == "__main__":
    main()
