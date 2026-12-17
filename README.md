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

        jsr vdc_stash_fast          ; 2 MHz, 40-column screen blanked
        +to_vdc_stash   $2000, 8000, $0000    ; half the time
        +to_vdc_stash   $0400, 1000, $1f40
        jsr vdc_stash_slow          ; 1 MHz, screen as it was
```

| Call | Does |
|---|---|
| `vdc_stash_size_kb` | Returns the stash size in KB in A: 16, 64, or 0 (Z set) when this is not a C128, no VDC answers, or the VDC never reports ready. The first call detects and sets up the VDC. |
| `to_vdc_stash` | Copies `vs_len` bytes from C64 memory at `vs_dram` to VDC RAM at `vs_vdc`. |
| `from_vdc_stash` | Copies `vs_len` bytes from VDC RAM at `vs_vdc` to C64 memory at `vs_dram`. |
| `swap_vdc_stash` | Exchanges `vs_len` bytes of C64 memory at `vs_dram` with VDC RAM at `vs_vdc`, in place: afterwards each holds what the other held. |
| `vdc_stash_init` | Detects and sets up again. `vdc_stash_size_kb` does this once by itself. |
| `vdc_stash_fast` | Blanks the 40-column screen and switches to 2 MHz, so the copies that follow take half the time. Does nothing when there is no stash, or when already fast. |
| `vdc_stash_slow` | Switches back to 1 MHz and turns the screen back on as `vdc_stash_fast` found it. Does nothing when not fast. |
| `+to_vdc_stash dram, len, vdc` | Sets the three parameters from constants and calls `to_vdc_stash`. |
| `+from_vdc_stash vdc, len, dram` | Sets the three parameters from constants and calls `from_vdc_stash`. |
| `+swap_vdc_stash dram, len, vdc` | Sets the three parameters from constants and calls `swap_vdc_stash`. |

- **Results:** the copies and the swap return carry clear when done. They return carry set and copy nothing
  when there is no stash, or when `vdcStart + len` runs past the end of VDC RAM.
- **Parameters:** `vs_dram`, `vs_vdc` and `vs_len` are words in the library. For addresses known
  only at run time, store them there and `JSR` the routine. The copies leave them unchanged, so
  a second copy only needs the parameters that differ.
- **Registers:** every call changes A, X and Y.
- **Zero page:** two bytes, `$FB`/`$FC` by default. Define `VDCSTASH_ZP` before the `!source` to
  move them.
- **Speed:** 20 cycles a byte writing and 21 reading on a real C128, about 50 KB/s, because the
  library shrinks the VDC's display (see *Speed* below). Between `vdc_stash_fast` and
  `vdc_stash_slow` it is twice that. Define `VDCSTASH_KEEP_DISPLAY` before the
  `!source` to keep the KERNAL's 80x25 display instead, at about 43 cycles a byte. If a copy loop
  crosses a page where the library is assembled, each byte costs a cycle more, and ACME warns.

**Detection.** It checks `$D030` for a C128's VIC-IIe before touching `$D600`, which on a C64 is
a SID mirror. Then it waits, for at most about 0.7 s, for the VDC's ready bit, before and
after selecting a register: on one real C128 in C64 mode the VDC never reported ready until C128
mode had set it up, and without the time limit every access waited forever. Then it checks that
a VDC holds what is written to its update address. Then it
loads the C128 KERNAL's VDC register table (318020-05, `$E2F8`, with its revision and PAL
patches). Nothing guarantees the VDC was set up before C64 mode, and its DRAM refresh depends
on its display timing. Then it shrinks the display to 8x1 (below). Last it sizes the RAM. It probes address 0 and each single address bit,
first in 64 KB mode and then in 16 KB mode, and writes the probed bytes back afterwards. So
detection keeps whatever a stash already holds, and a program that is loaded again finds its
data still there.

**Speed.** On my flat C128 (with its original 16 KB VDC chip), the demo program (below) takes
about 24 jiffies (0.4 seconds) to either read or write 9,000 bytes. The VDC registers are not
accessible for DMA writes, so the copy is done at the speed of the CPU. The library therefore
bitbangs its little heart out at the rate of about 22 KB/sec.

That is about 40 CPU cycles a byte, after the 5-6% that badlines take with the screen on and the
1-2% of the KERNAL's interrupt. The copy loops take 20 cycles a byte (21 reading) when the VDC is
ready every time, so about half the time goes on polling the ready bit: the VDC fits CPU accesses
between its own display fetches and DRAM refresh, and with the KERNAL's 80x25 display, attributes
on, it is busy most of each line. A faster CPU loop would only poll more.

The benchmark (below) showed it on the same C128, in cycles a byte with the 40-column screen
blanked:

| VDC display | Write | Read |
|---|---|---|
| KERNAL 80x25, attributes | 42.7 | 43.2 |
| 80x25, no attributes | 34.0 | 34.5 |
| 80x1, attributes | 21.4 | 21.5 |
| 80x1, no attributes | 21.4 | 21.4 |
| 8x1, no attributes | 20.0 | 21.0 |
| 8x1, 40-column screen on | 21.3 | 22.4 |
| KERNAL 80x25 at 2 MHz | 25.2 | 27.0 |
| 8x1 at 2 MHz | 10.5 | 11.4 |
| 8x1 at 2 MHz, 40-column screen on | 10.5 | 11.4 |

The cycles are CIA cycles, so wall time: at 2 MHz the copies take about half as long. Two more runs
gave the same numbers to within about 1 cycle a byte, and in all three every one of the library's
copies came back intact, in every setup.

At 8x1 the VDC never makes the CPU wait: those are the loops' own cycle counts. So after loading
the KERNAL's registers the library sets 8 columns (R1), 1 row (R6) and no attributes (R25 bit 6).
It leaves the total timing (R0, R4, R5, R7) and the refresh count (R36) as the KERNAL set them,
because the VDC refreshes its DRAM from them. A monitor on the 80-column port shows one row of 8
characters. The demo's 9000-byte image then took 11 jiffies to stash and 12 to restore, instead of
24, and 6 and 7 at 2 MHz (below).

**Swapping.** `swap_vdc_stash` keeps both sides, with no buffer: each byte goes through the X
register. Because the VDC's address moves on after every read and every write, it reads the VDC's
byte, moves the address back, writes the C64 byte, and stores the VDC's byte in C64 memory. That
is about 78 cycles a byte, so 20 KB takes about 1.6 s at 1 MHz or 0.8 s between `vdc_stash_fast`
and `vdc_stash_slow` (measured in the simulator, where the VDC never makes it wait, as the real
one did not at 8x1). To swap two things of different sizes, such as two BASIC programs, swap the
larger size, and keep what tells them apart, such as BASIC's end-of-program pointer at
`$2D`/`$2E`, in a few bytes that are swapped too.

**2 MHz.** On a C128 in C64 mode, `$D030` bit 0 still switches the CPU to 2 MHz, and copies then
take about 10.5 and 11.4 µs a byte instead of 20 and 21. At 2 MHz the VIC-IIe fetches no display,
so the 40-column screen shows garbage; it costs no speed to leave it on, but it looks broken. So
`vdc_stash_fast` blanks it, and **a program that wants the screen on during copies has to stay at
1 MHz**: don't call `vdc_stash_fast`, and copies run at 20 and 21 cycles a byte, about 6% more
with the screen's badlines.

- Bracket several copies with one `vdc_stash_fast` and one `vdc_stash_slow`. Each switches in the
  bottom border, so no garbage frame shows, and so each can wait for up to one frame (1/60 s).
- The screen is blank in between, sprites included. Interrupts may stay on: the CIAs, and so the
  KERNAL's jiffy clock, still run at 1 MHz. A raster interrupt that changes `$D011` in between
  would undo the blanking.
- The benchmark measured 2 MHz with interrupts and sprites off.

**The library owns the VDC.** Loading the register table and shrinking the display replace an
80-column display set up before `GO64`. An interrupt handler that also uses the VDC must not run
during a call, because `$D600` holds the selected register between the two halves of an
access. The KERNAL's own interrupt handler doesn't touch the VDC.

## Packed copies: `lib/vdcstash_rle.inc`

The same calls with run-length packing. Include it after `lib/vdcstash.inc`:

```asm
!source "lib/vdcstash.inc"
!source "lib/vdcstash_rle.inc"

        +to_vdc_stash_rle   $2000, 8000, $0000  ; dramStart, len, vdcStart
        ...                                      ; vs_packed: bytes it took in VDC RAM
        +from_vdc_stash_rle $0000, 8000, $2000  ; vdcStart, maxLen, dramStart
        bcs failed
```

| Call | Does |
|---|---|
| `to_vdc_stash_rle` | Packs `vs_len` bytes from `vs_dram` into VDC RAM at `vs_vdc`. Sets `vs_packed` to the bytes written there, a 2-byte header included. |
| `from_vdc_stash_rle` | Unpacks the stream at `vs_vdc` into `vs_dram`, writing at most `vs_len` bytes. Sets `vs_unpacked` to the bytes written and `vs_packed` to the bytes read, so a second stream stored right after the first starts at `vs_vdc + vs_packed`. |
| `+to_vdc_stash_rle dram, len, vdc` / `+from_vdc_stash_rle vdc, maxLen, dram` | Set the parameters from constants and call. |

- **Results:** carry clear when done. Carry set, copying nothing, when there is no stash, when the
  packed stream would run past the end of VDC RAM, or when the stream holds more than `vs_len`
  bytes. Packing checks the room needed before it writes. When the worst case does not fit, it packs
  once without writing to find the size.
- **Format:** the unpacked length (2 bytes), then packets. `$00-$7F n`: `n+1` literal bytes follow.
  `$80-$FF n`: the next byte, `n-$80+3` times. Data with no runs grows by 1 byte in 128.
- **Speed:** the demo's test card packs from 9000 bytes to 2555. Packed copies trade VDC accesses
  for CPU work. On the C128, stashing and restoring the test card took, in jiffies:

  | | Plain stash | Plain restore | Packed stash | Packed restore |
  |---|---|---|---|---|
  | 1 MHz, screen on | 11 | 12 | 20 | 14 |
  | 2 MHz, `vdc_stash_fast` | 6 | 7 | 10 | 7 |

  At 2 MHz the CPU work halves too, so a packed restore is as fast as a plain one, and only the
  stash costs more. A program that stashes once and restores often loses nothing, and fits about
  three times as much into VDC RAM (for data like this test card).
- Unpacking checks the stored length, not the data. Keep a checksum, as the demo does, if a
  damaged stash matters.

## The demo: `source/VDCStashDemo.asm`

Run it on a C128 in C64 mode. It:

1. asks for the stash size.
2. restores a splash image that an earlier run left in VDC RAM, if it finds one. Load and run it
   twice without a reset to see that.
3. shows that a copy past the end of VDC RAM is refused.
4. draws a test card (a frame, a grid, both diagonals, eight color bars and a label), stashes
   the bitmap and colors (9000 bytes) with a small header, wipes the screen, copies the card
   back and compares checksums.

It copies the image at 2 MHz with the screen blanked, so the image goes blank while it copies.
`make slowdemo` builds `VDCStashSlowDemo.prg`, the same at 1 MHz with the screen on
(`-DVDCSTASH_DEMO_SLOW=1`).

`source/VDCStashRLEDemo.asm` builds the same demo with packed copies, at 2 MHz too. It also prints how small the
image got. Its splash header says `VDCR`, so neither demo restores the other's splash.

## BASIC swap: `source/BasicSwap.asm`

A second BASIC program kept in VDC RAM, swapped with the one in memory by a `SYS`. Load it and
`RUN` it once: it moves itself to `$C000` (out of BASIC's way), then clears its own loader from
BASIC memory, as `NEW` would. VDC RAM starts with an empty program.

| | |
|---|---|
| `SYS 49152` | Swaps the program in memory with the one in VDC RAM. |
| `SYS 49155` | Empties the VDC's program. |

Keep a directory listing to look at while you work:

```basic
LOAD"$",8
SYS 49152        : rem the listing goes to the vdc, memory is empty
LOAD"MYPROG",8
LIST             : rem ...work on it, then:
SYS 49152        : rem the listing is back to LIST, myprog is in the vdc
SYS 49152        : rem and myprog is back
```

Or two programs of your own:

```basic
10 PRINT "THIS IS PROGRAM A"
SYS 49152
10 PRINT "THIS IS PROGRAM B"
RUN              : rem this is program b
SYS 49152
RUN              : rem this is program a
```

Each swap prints the size of each program. A swap:

- **Swaps the larger of the two sizes.** It keeps the other program's length in a header in VDC
  RAM (`BSWP` and a length at `$0000`; the program from `$0010`). That's room for 16,368 bytes on a
  16 KB VDC.
- **Clears variables** as `CLR` does, and relinks the program it brings in.
- **Only works in direct mode,** not from a running program.
- **Refuses a program that doesn't fit:** one too big for the VDC, or a stashed one that won't fit
  under the top of BASIC memory. Nothing changes then.
- **Runs at 2 MHz with the screen blanked,** at about 78 cycles a byte (from the simulator), so a
  4 KB directory takes about 0.2 s and the largest program about 0.65 s.

Loading and running it again keeps the program in VDC RAM, so you can reinstall it after a reset;
a header that isn't its own counts as an empty program. It shares VDC RAM with the demos, so the
demo's splash overwrites it. `make test` runs it in the simulator (`test/basicswap_test.py`),
with stand-ins for the two BASIC ROM routines it calls (`LINKPRG` at `$A533`, `LINPRT` at
`$BDCD`). It has not run on a C128 yet.

## The benchmark: `source/VDCBench.asm`

Run on a C128 in C64 mode. It copies 8192 bytes to and from VDC RAM with interrupts and sprites
off, and times the copies in CIA cycles (wall time at the C64 clock, even at 2 MHz). It runs nine
setups:

1. five VDC display settings at 1 MHz with the 40-column screen blanked: the KERNAL's 80x25 with
   attributes, no attributes, one row, one row with no attributes, and 8x1 with no attributes
   (the library's own);
2. 2 MHz (`$D030` bit 0) with the KERNAL's display and with 8x1, screen still blanked;
3. 8x1 with the 40-column screen on, at 1 MHz and at 2 MHz. Watch the screen during the last one.

For each setup it prints:

- **write, read:** cycles a byte for the library's copies, and in brackets the failed polls of the
  ready bit a byte, counted in a copy of the loop where each failed poll costs 15 cycles, so 15
  times the count is about the waiting. (The library's own loop polls every 7 cycles.) With no
  waiting at all the numbers are 20.0 (0.0) and 21.0 (0.0).
- **no wait:** cycles a byte for a write loop that never checks the ready bit (14), then how many
  of the 8192 bytes read back wrong. 0 means the VDC kept up unpolled.
- **library copy: n bad!** only if the library's own write and read did not bring all 8192 bytes
  back.

Last, with 8x1 and the screen blanked, it runs no-wait write loops of about 9, 11, 13 and 14 cycles
a byte at 1 MHz and at 2 MHz, each with its count of bad bytes. That shows how much margin an
unpolled write would have.

**What it found** (on the same C128, results under *Speed*):

- At 8x1 the VDC never makes the CPU wait at 1 MHz, and hardly at 2 MHz (10.5 against the
  loop's 10.0).
- **2 MHz does not need the 40-column screen blanked for the copies.** With the screen on, 2 MHz
  copies ran exactly as fast as blanked, and came back intact. At 1 MHz the screen costs the usual
  6-7% for badlines; at 2 MHz the VIC-IIe fetches no display, so it costs nothing. As far as I know
  the 40-column screen shows garbage for as long as the clock is fast (it did on the C128), which
  is why C128 mode blanks it in FAST. The library's `vdc_stash_fast` blanks it. The benchmark ran
  with interrupts and sprites off.
- **Unpolled writes are not safe.** At 1 MHz the simple 14-cycle loop read back intact in all
  three runs, but the unrolled 13-cycle loop was intact in one run and lost 3128 of 8192 bytes in
  the next; at 11 cycles it lost 1917 and then 4797, at 9 most of them. So there is no dependable
  margin. At 2 MHz every no-wait loop lost most of its bytes, even at 7.3 µs a byte. A polled copy
  at 2 MHz, at 10.5 µs a byte, is both faster and safe.

It overwrites VDC RAM, and leaves the library's own display setting at the end. The display
settings change only the visible area and attributes, never the total timing or refresh count.

## The test: `test/LibTest.asm`

Round trips of awkward lengths (1, 255, 256, 257, 700) at awkward VDC addresses, a zero
length, copies that end exactly at the end of VDC RAM or one byte past it, swaps of the same
awkward lengths (some starting at the last byte of a VDC page) checked both ways and swapped back,
a refused swap past the end that changes nothing, and a copy between
`vdc_stash_fast` and `vdc_stash_slow`, which must set and clear 2 MHz and blank and restore the
screen, also when called twice. It prints
`LIBTEST: PASS`, or the number of the first check that failed. It overwrites VDC RAM.

## The test: `test/RLETest.asm`

Packed round trips of a pattern of runs and literals of awkward lengths (1-4, 127-131, 255, 300) at
awkward VDC addresses, an empty stream, a stream longer than `vs_len` and a header past the end
(both refused), data that does not fit even packed (refused, with VDC RAM left as it was), two
streams back to back, and 16,300 bytes that need the sizing pass. It overwrites VDC RAM.

## The simulator: `tools/vdcsim.py`

A 6502 ([py65](https://pypi.org/project/py65/)) with a model of the VDC as seen from C64 mode:
registers, 16 or 64 KB of RAM, and a ready bit that drops for a chosen number of cycles after
each data access (`--busy MIN-MAX`; a write while not ready is lost). It models only as much of
the C64 as these programs use. It checks logic, not speed: the VDC's busy time is a guess, so
cycle counts from it say nothing certain about a real C128.

```bash
pip install py65
python3 tools/vdcsim.py build/LibTest.prg
python3 tools/vdcsim.py --kb 64 --busy 0-60 build/RLETest.prg
python3 test/rle_fuzz.py        # random packed round trips against a reference in Python
python3 test/basicswap_test.py  # BasicSwap with tokenized programs
```

`make test` and `make fuzz` (below) build and run these. `test/rle_fuzz.py` needs the label file
that `make rletest` writes. It checks the packed stream byte for
byte against a reference packer, and unpacks it with a separate reference unpacker.

## Build

With [ACME](https://sourceforge.net/projects/acme-crossass/) 0.97 and make, from the repository
root:

```bash
make            # every program, into build/
make demo       # or one: demo, slowdemo, rledemo, bench, basicswap, libtest, rletest
make test       # LibTest and RLETest in the simulator, 16 and 64 KB, then BasicSwap (pip install py65)
make fuzz       # test/rle_fuzz.py
make help       # the list
```

`ACME=/path/to/acme make` uses another assembler binary. Without make, each program is one ACME
call, for example `acme -f cbm -o build/VDCBench.prg source/VDCBench.asm`; RLETest also takes
`-l build/RLETest.lbl` for the fuzz test.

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

The benchmark has run three times on a real C128 (16 KB VDC), including the 2 MHz, screen-on and
no-wait margin tests; its results are under *Speed*. With the library's 8x1 display the demo took
11 jiffies to stash the 9000-byte image and 12 to restore it at 1 MHz with the screen on, and 6
and 7 at 2 MHz with `vdc_stash_fast` (its default now). The packed demo took 20 and 14 at 1 MHz, and 10 and 7 at 2 MHz.
A splash left in VDC RAM by one run of the demo came back intact in the next run, a minute later:
the VDC's DRAM keeps its data with the 8x1 display. `swap_vdc_stash` and the packed copies have otherwise run only in
the simulator (`tools/vdcsim.py`), not in VICE.
RLETest passes there with 16 and 64 KB and
VDC busy times from 0 to 90 cycles, the fuzz test with 0 to 40, and LibTest still passes.
