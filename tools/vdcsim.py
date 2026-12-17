#!/usr/bin/env python3
"""Run a VDCStash .prg in a small simulation: a 6502 (py65), a C128's VDC as seen from C64 mode,
and just enough of the C64 for the programs in this repository.

It checks logic, not speed. The VDC's busy time after each data access is a model chosen on the
command line, not the 8563's, so cycle counts from here say nothing about real hardware.

    pip install py65
    python3 tools/vdcsim.py build/LibTest.prg
    python3 tools/vdcsim.py --kb 64 --busy 0-60 build/RLETest.prg

Modeled: VDC registers and 16 or 64 KB of VDC RAM ($D600/$D601) with a ready bit that drops for a
random number of cycles after each data access; a write while not ready is lost. $D030 reads as
a C128's (2 MHz is only a bit there: the clock does not change). CIA 2 timers A and B
(free-running, B counting A's underflows), the raster in $D011/$D012, and the jiffy clock at
$A1/$A2, all from the cycle count. CHROUT prints, and GETIN answers RETURN. Of BASIC, only
stand-ins for LINKPRG ($A533, relinks the program from TXTTAB) and LINPRT ($BDCD, prints A/X as a
number). Everything else is plain RAM: no ROMs, no interrupts.
"""
import argparse
import random
import sys

from py65.devices.mpu6502 import MPU
from py65.memory import ObservableMemory

CHROUT = 0xFFD2
GETIN = 0xFFE4                      # answers RETURN at once
LINKPRG = 0xA533                    # BASIC: relink the program's lines
LINPRT = 0xBDCD                     # BASIC: print A (high) X (low) as a number
DONE = 0xFFF0                       # the program's final RTS lands here


class VDC:
    def __init__(self, kb, busy, rng, cpu):
        self.mask = 0x3FFF if kb == 16 else 0xFFFF
        self.ram = bytearray(0x10000)
        self.regs = [0] * 38
        self.sel = 0
        self.busy = busy
        self.rng = rng
        self.cpu = cpu
        self.ready_at = 0
        self.lost = 0
        self.accesses = 0

    def now(self):
        return self.cpu().processorCycles

    def addr(self):
        return (self.regs[18] << 8) | self.regs[19]

    def bump(self):
        a = (self.addr() + 1) & 0xFFFF
        self.regs[18], self.regs[19] = a >> 8, a & 0xFF
        self.ready_at = self.now() + self.rng.randint(*self.busy)
        self.accesses += 1

    def read_status(self, _):
        ready = 0x80 if self.now() >= self.ready_at else 0
        return ready | 0x01         # revision 1

    def write_select(self, _, value):
        self.sel = value & 0x3F

    def read_data(self, _):
        if self.sel == 31:
            v = self.ram[self.addr() & self.mask]
            self.bump()
            return v
        return self.regs[self.sel] if self.sel < len(self.regs) else 0xFF

    def write_data(self, _, value):
        if self.sel == 31:
            if self.now() < self.ready_at:
                self.lost += 1
            else:
                self.ram[self.addr() & self.mask] = value
            self.bump()
        elif self.sel < len(self.regs):
            self.regs[self.sel] = value


class CIA2Timers:
    """Timers A and B as the benchmark uses them: latches $FFFF, B counting A's underflows."""

    def __init__(self, cpu):
        self.cpu = cpu
        self.start = None
        self.stopped_at = None

    def elapsed(self):
        if self.start is None:
            return 0
        end = self.stopped_at if self.stopped_at is not None else self.cpu().processorCycles
        return end - self.start

    def write_cra(self, _, value):
        if value & 1:
            self.start = self.cpu().processorCycles
            self.stopped_at = None
        elif self.start is not None and self.stopped_at is None:
            self.stopped_at = self.cpu().processorCycles

    def read(self, address):
        e = self.elapsed()
        ta = 0xFFFF - (e & 0xFFFF)
        tb = 0xFFFF - ((e >> 16) & 0xFFFF)
        return {0xDD04: ta & 0xFF, 0xDD05: ta >> 8, 0xDD06: tb & 0xFF, 0xDD07: tb >> 8}[address]


def petscii(c):
    if c == 13:
        return "\n"
    if c == 147:
        return "\n[clear screen]\n"
    if 0x41 <= c <= 0x5A:
        return chr(c + 0x20)
    if 0xC1 <= c <= 0xDA:
        return chr(c - 0x80)
    if 0x20 <= c < 0x7F:
        return chr(c)
    return ""


def load(prg_path):
    data = open(prg_path, "rb").read()
    load_addr = data[0] | (data[1] << 8)
    body = data[2:]
    start = load_addr
    if load_addr == 0x0801:         # BASIC stub: 10 SYS nnnn
        i = body.index(0x9E) + 1
        digits = bytearray()
        while body[i] != 0:
            if 0x30 <= body[i] <= 0x39:
                digits.append(body[i])
            i += 1
        start = int(digits)
    return load_addr, body, start


def machine(prg_path, kb=16, busy=(0, 40), seed=1, out=sys.stdout):
    """A simulated C128 in C64 mode with the program loaded: (mpu, mem, vdc, start address)."""
    rng = random.Random(seed)
    mem = ObservableMemory()
    cpu_ref = [None]
    cpu = lambda: cpu_ref[0]

    vdc = VDC(kb, busy, rng, cpu)
    mem.subscribe_to_read([0xD600], vdc.read_status)
    mem.subscribe_to_write([0xD600], vdc.write_select)
    mem.subscribe_to_read([0xD601], vdc.read_data)
    mem.subscribe_to_write([0xD601], vdc.write_data)
    d030 = [0]                      # bits 0-1 writable: 2 MHz (not modeled beyond the bit), test
    mem.subscribe_to_write([0xD030], lambda _, v: d030.__setitem__(0, v & 3))
    mem.subscribe_to_read([0xD030], lambda _: 0xFC | d030[0])

    timers = CIA2Timers(cpu)
    mem.subscribe_to_write([0xDD0E], timers.write_cra)
    mem.subscribe_to_read(range(0xDD04, 0xDD08), timers.read)

    raster = lambda: (cpu().processorCycles // 63) % 312
    d011 = [0x1B]
    mem.subscribe_to_write([0xD011], lambda _, v: d011.__setitem__(0, v & 0x7F))
    mem.subscribe_to_read([0xD011], lambda _: (d011[0] & 0x7F) | (0x80 if raster() >= 256 else 0))
    mem.subscribe_to_read([0xD012], lambda _: raster() & 0xFF)
    jiffies = lambda: cpu().processorCycles // 16_667
    mem.subscribe_to_read([0xA2], lambda _: jiffies() & 0xFF)
    mem.subscribe_to_read([0xA1], lambda _: (jiffies() >> 8) & 0xFF)

    load_addr, body, start = load(prg_path)
    for i, b in enumerate(body):
        mem[load_addr + i] = b
    mem[CHROUT] = 0x60              # RTS
    mem[GETIN] = 0x60
    mem[LINKPRG] = 0x60
    mem[LINPRT] = 0x60
    mem[0x01] = 0x37

    mpu = MPU(memory=mem, pc=start)
    mpu.out = out
    cpu_ref[0] = mpu
    return mpu, mem, vdc, start


def linkprg(mem):
    """What BASIC's LINKPRG does: each line's link to the next, from TXTTAB to a link of $00xx."""
    p = mem[0x2B] | (mem[0x2C] << 8)
    while mem[p + 1] != 0:
        q = p + 4
        while mem[q] != 0:
            q += 1
        q += 1
        mem[p], mem[p + 1] = q & 0xFF, q >> 8
        p = q


def call(mpu, address, max_cycles=200_000_000):
    """JSR to address and run until it returns."""
    mem = mpu.memory
    mpu.pc = address
    mpu.sp = 0xFD
    mem[0x01FE] = (DONE - 1) & 0xFF
    mem[0x01FF] = (DONE - 1) >> 8
    limit = mpu.processorCycles + max_cycles
    while mpu.pc != DONE:
        if mpu.pc == CHROUT:
            mpu.out.write(petscii(mpu.a))
        elif mpu.pc == GETIN:
            mpu.out.write("\n[a key]\n")
            mpu.a = 13
            mpu.p &= ~mpu.ZERO
        elif mpu.pc == LINKPRG:
            linkprg(mem)
        elif mpu.pc == LINPRT:
            mpu.out.write(str((mpu.a << 8) | mpu.x))
        mpu.step()
        if mpu.processorCycles > limit:
            raise RuntimeError("no return after %d cycles, PC=$%04X" % (max_cycles, mpu.pc))


def run(prg_path, kb=16, busy=(0, 40), seed=1, max_cycles=200_000_000, out=sys.stdout):
    """Run the program from its SYS address to its final RTS."""
    mpu, mem, vdc, start = machine(prg_path, kb, busy, seed, out)
    call(mpu, start, max_cycles)
    return mpu, mem, vdc


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("prg")
    ap.add_argument("--kb", type=int, choices=(16, 64), default=16, help="VDC RAM size")
    ap.add_argument("--busy", default="0-40", help="cycles not ready after each data access, as MIN-MAX")
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()
    lo, hi = (int(x) for x in args.busy.split("-"))
    mpu, _, vdc = run(args.prg, args.kb, (lo, hi), args.seed)
    print("\n[vdcsim: %d cycles, %d VDC data accesses, %d writes lost]"
          % (mpu.processorCycles, vdc.accesses, vdc.lost))


if __name__ == "__main__":
    main()
