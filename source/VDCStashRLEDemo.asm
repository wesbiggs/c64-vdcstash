; VDCStashRLEDemo: source/VDCStashDemo.asm with the image stashed packed, by
; lib/vdcstash_rle.inc. Run on a C128 in C64 mode.
;
; Build, from the repository root:
;   acme -f cbm -o build/VDCStashRLEDemo.prg source/VDCStashRLEDemo.asm

VDCSTASH_DEMO_RLE = 1
!source "source/VDCStashDemo.asm"
