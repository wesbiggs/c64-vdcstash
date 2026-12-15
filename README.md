# VDCStash

A standalone C64-mode program that uses a C128's 8563 VDC RAM as a stash, with no
cartridge. It is a demonstration of the idea, not a library.

Run on a C128 in C64 mode (`GO64`, or hold C= at power-on), it:

1. checks for a C128 (`$D030` reads `$FF` on a C64's VIC-II) and stops before touching
   `$D600` if it is not on one. On a C64, `$D600` is a SID mirror.
2. checks that a VDC answers, by writing the update-address registers and reading them back.
3. initializes the VDC from the register table in the C128 KERNAL (318020-05, `$E2F8`, with
   its revision and PAL patches). Nothing guarantees the VDC was set up before C64 mode, and
   its DRAM refresh depends on its display timing.
4. restores a splash image that an earlier run left in VDC RAM, if it finds one. That is the
   "start over" case: `RUN` it twice without a reset.
5. tests VDC RAM in 64 KB mode (R28 bit 4 set) and then in 16 KB mode, to find how much there
   is. The test detects any address bit the RAM ignores, so a 16 KB VDC fails in 64 KB mode.
6. draws a hi-res image, stashes the bitmap and the color matrix (36 pages, 9216 bytes) at
   VDC `$0000`, wipes it, copies it back and compares checksums. A 6-byte header at VDC
   `$3FF0` marks the stash for the next run.

The stash always uses 16 KB mode, so it works the same on every C128.

## Build

With [ACME](https://sourceforge.net/projects/acme-crossass/) 0.97:

```bash
mkdir -p build && acme -f cbm -o build/VDCStash.prg source/VDCStash.asm
```

## Tested

Tested only in VICE 3.7.1 `x128 -go64` (PAL, VDC revision 2), with both 16 KB and 64 KB VDC
RAM, and in `x64sc`, where it refuses to run. In VICE, one 9216-byte copy takes 19 to 21
jiffies each way, about 27 KB/s. VICE models the VDC's busy time, but this has not been
measured on real hardware.
