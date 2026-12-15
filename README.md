# VDCStash

An ACME library for using a C128's 8563 VDC RAM as a stash from C64 mode, with no
cartridge. On a C128 in C64 mode the MMU is locked and the second RAM bank is out of reach,
but the VDC still answers at `$D600`, so its 16 KB (64 KB on a C128DCR or an upgraded board)
can hold data a program would otherwise reload from disk: a title screen, a level to restart,
an overlay.

A C64 has no VDC, so a program has to treat the stash as an optional cache: ask for its size,
and fall back to the disk when it is 0.

## The library: `lib/vdcstash.inc`

```asm
!source "lib/vdcstash.inc"

        jsr vdc_stash_size_kb       ; A = 16 or 64, or 0 (Z set): no stash
        beq no_stash
        +to_vdc_stash   $2000, 8000, $0000    ; dramStart, len, vdcStart
        ...
        +from_vdc_stash $0000, 8000, $2000    ; vdcStart, len, dramStart
        bcs failed                  ; carry set: nothing was copied
```

| Call | Does |
|---|---|
| `vdc_stash_size_kb` | Returns the stash size in KB in A: 16, 64, or 0 (Z set) when this is not a C128, no VDC answers, or the VDC never reports ready. The first call detects and sets up the VDC. |
| `to_vdc_stash` | Copies `vs_len` bytes from C64 memory at `vs_dram` to VDC RAM at `vs_vdc`. |
| `from_vdc_stash` | Copies `vs_len` bytes from VDC RAM at `vs_vdc` to C64 memory at `vs_dram`. |
| `vdc_stash_init` | Detects and sets up again. `vdc_stash_size_kb` does this once by itself. |
| `+to_vdc_stash dram, len, vdc` | Sets the three parameters from constants and calls `to_vdc_stash`. |
| `+from_vdc_stash vdc, len, dram` | Sets the three parameters from constants and calls `from_vdc_stash`. |

- **Results:** the copies return carry clear when done. They return carry set and copy nothing
  when there is no stash, or when `vdcStart + len` runs past the end of VDC RAM.
- **Parameters:** `vs_dram`, `vs_vdc` and `vs_len` are words in the library. For addresses known
  only at run time, store them there and `JSR` the routine. The copies leave them unchanged, so
  a second copy only needs the parameters that differ.
- **Registers:** every call changes A, X and Y.
- **Zero page:** two bytes, `$FB`/`$FC` by default. Define `VDCSTASH_ZP` before the `!source` to
  move them.
- **Speed:** about 20 cycles a byte, because each byte waits for the VDC's ready bit. In VICE, a
  9000-byte hi-res screen takes about a third of a second each way.

**Detection.** It checks `$D030` for a C128's VIC-IIe before touching `$D600`, which on a C64 is
a SID mirror. Then it waits, for at most about 0.7 s, for the VDC's ready bit, before and
after selecting a register: on one real C128 in C64 mode the VDC never reported ready until C128
mode had set it up, and without the time limit every access waited forever. Then it checks that
a VDC holds what is written to its update address. Then it
loads the C128 KERNAL's VDC register table (318020-05, `$E2F8`, with its revision and PAL
patches). Nothing guarantees the VDC was set up before C64 mode, and its DRAM refresh depends
on its display timing. Last it sizes the RAM. It probes address 0 and each single address bit,
first in 64 KB mode and then in 16 KB mode, and writes the probed bytes back afterwards. So
detection keeps whatever a stash already holds, and a program that is loaded again finds its
data still there.

**Speed.** On my flat C128 (with its original 16 KB VDC chip), the demo program (below) takes
about 24 jiffies (0.4 seconds) to either read or write 9,000 bytes. The VDC registers are not
accessible for DMA writes, so the copy is done at the speed of the CPU. The library therefore
bitbangs its little heart out at the rate of about 22 KB/sec.

**The library owns the VDC.** Loading the register table resets an 80-column display set up
before `GO64` to the C128's defaults. An interrupt handler that also uses the VDC must not run
during a call, because `$D600` holds the selected register between the two halves of an
access. The KERNAL's own interrupt handler doesn't touch the VDC.

## The demo: `source/VDCStashDemo.asm`

Run it on a C128 in C64 mode. It:

1. asks for the stash size.
2. restores a splash image that an earlier run left in VDC RAM, if it finds one. Load and run it
   twice without a reset to see that.
3. shows that a copy past the end of VDC RAM is refused.
4. draws a test card (a frame, a grid, both diagonals, eight color bars and a label), stashes
   the bitmap and colors (9000 bytes) with a small header, wipes the screen, copies the card
   back and compares checksums.

## The test: `test/LibTest.asm`

Round trips of awkward lengths (1, 255, 256, 257, 700) at awkward VDC addresses, a zero
length, and copies that end exactly at the end of VDC RAM or one byte past it. It prints
`LIBTEST: PASS`, or the number of the first check that failed. It overwrites VDC RAM.

## Build

With [ACME](https://sourceforge.net/projects/acme-crossass/) 0.97, from the repository root:

```bash
mkdir -p build && acme -f cbm -o build/VDCStashDemo.prg source/VDCStashDemo.asm && acme -f cbm -o build/LibTest.prg test/LibTest.asm
```

## Tested

On a real C128 in C64 mode, LibTest passes once the VDC is set up (from a cold start, or after
`GO64`). That machine is where the never-ready VDC was seen; the time limit that now catches it
was checked in VICE with the ready bit forced off, not on that machine.

On a real C64, LibTest fails and the demo correctly reports that it is not running on a 128.

In VICE 3.7.1:

- **`x128 -go64`** (PAL, VDC revision 2), with both 16 KB and 64 KB of VDC RAM. The demo ran
  twice per boot, with and without loading it again in between, and LibTest passed.
- **`x64sc`**, where the demo reports that there is no stash.

Detection assumes that a 16 KB VDC in 64 KB mode ignores whole address bits, as VICE models
it. A different aliasing pattern on real chips could make a 16 KB VDC read as 64 KB.
