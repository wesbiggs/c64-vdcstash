; VDCStashDemo: lib/vdcstash.inc in use. Run on a C128 in C64 mode.
;
; It asks the library for the stash size, restores a splash image an earlier run left in VDC
; RAM (RUN it twice without a reset to see that), shows that a copy past the end of VDC RAM is
; refused, then draws a hi-res image, stashes it, wipes it and copies it back.
;
; Build, from the repository root:
;   acme -f cbm -o build/VDCStashDemo.prg source/VDCStashDemo.asm

!cpu 6502

CHROUT     = $ffd2
Jiffy      = $a1            ; C64 KERNAL jiffy clock: $a1 = mid byte, $a2 = low byte

Ptr        = $fd            ; $fd/$fe; the library uses $fb/$fc

Bitmap     = $2000          ; VIC bank 0, $D018 = $18: bitmap here, colors at $0400
ScreenRAM  = $0400
BitmapLen  = 8000
ScreenLen  = 1000

; Where the splash goes in VDC RAM: the bitmap, the colors right after it, and a 6-byte header
; ("VDCS" and a checksum) that tells the next run the image is there. All of it is below $4000,
; so it fits a 16 KB VDC.
VBitmap    = $0000
VScreen    = VBitmap + BitmapLen
VHeader    = $3ff0

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

        jmp Main

!source "lib/vdcstash.inc"

Main
        lda #0                  ; a second RUN starts with the variables the first left
        sta HadOld
        sta RangeShown
        jsr vdc_stash_size_kb
        sta Kb
        bne +
        lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print
        lda #<MsgNone
        ldy #>MsgNone
        jmp Print
+       jsr Header

        ; --- a splash image left by an earlier run?
        +from_vdc_stash VHeader, 6, HeaderBuf
        ldy #3
-       lda HeaderBuf,y
        cmp Magic,y
        bne NoOldStash
        dey
        bpl -
        lda HeaderBuf+4
        sta SumBefore
        lda HeaderBuf+5
        sta SumBefore+1
        lda #<MsgFound
        ldy #>MsgFound
        jsr Print
        jsr WaitSecond
        jsr BitmapOn
        jsr ClockStart
        jsr RestoreSplash
        jsr ClockStop
        lda Elapsed
        sta OldTime
        lda Elapsed+1
        sta OldTime+1
        jsr Checksum
        jsr SumMatches
        lda #0
        rol
        sta OldBad
        inc HadOld
        jsr WaitSecond
        jsr WaitSecond
        jsr TextOn
NoOldStash

        ; --- the library refuses a copy that runs past the end of VDC RAM
        lda #<Bitmap
        sta vs_dram
        lda #>Bitmap
        sta vs_dram+1
        lda #2
        sta vs_len
        lda #0
        sta vs_len+1
        lda #$ff                ; last byte of VDC RAM: $3fff or $ffff
        sta vs_vdc
        lda Kb
        cmp #64
        lda #$3f
        bcc +
        lda #$ff
+       sta vs_vdc+1
        jsr to_vdc_stash
        lda #0
        rol
        sta RangeRefused
        inc RangeShown
        jsr PrintRange

        ; --- stash a splash image and bring it back
        lda #<MsgSplash
        ldy #>MsgSplash
        jsr Print
        jsr WaitSecond
        jsr DrawImage
        jsr BitmapOn
        jsr Checksum
        lda Sum
        sta SumBefore
        lda Sum+1
        sta SumBefore+1
        jsr WaitSecond

        jsr ClockStart
        +to_vdc_stash Bitmap, BitmapLen, VBitmap
        +to_vdc_stash ScreenRAM, ScreenLen, VScreen
        jsr ClockStop
        lda Elapsed
        sta StashTime
        lda Elapsed+1
        sta StashTime+1

        ldy #3
-       lda Magic,y
        sta HeaderBuf,y
        dey
        bpl -
        lda SumBefore
        sta HeaderBuf+4
        lda SumBefore+1
        sta HeaderBuf+5
        +to_vdc_stash HeaderBuf, 6, VHeader

        jsr ClearImage
        jsr WaitSecond
        jsr ClockStart
        jsr RestoreSplash
        jsr ClockStop
        jsr Checksum
        jsr WaitSecond
        jsr WaitSecond
        jsr TextOn

        lda #<MsgStashed
        ldy #>MsgStashed
        jsr Print
        lda StashTime
        ldx StashTime+1
        jsr PrintJiffies
        lda #<MsgRestored
        ldy #>MsgRestored
        jsr Print
        lda Elapsed
        ldx Elapsed+1
        jsr PrintJiffies
        jsr SumMatches
        jmp PrintMatch

RestoreSplash
        +from_vdc_stash VBitmap, BitmapLen, Bitmap
        +from_vdc_stash VScreen, ScreenLen, ScreenRAM
        rts

; Title, stash size, and what earlier steps found, so a text screen the bitmap's colors
; overwrote still shows every result
Header  lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print
        lda #<MsgSize
        ldy #>MsgSize
        jsr Print
        lda Kb
        ldx #0
        jsr PrintDec
        lda #<MsgKB
        ldy #>MsgKB
        jsr Print
        lda HadOld
        beq +
        lda #<MsgOld
        ldy #>MsgOld
        jsr Print
        lda OldTime
        ldx OldTime+1
        jsr PrintJiffies
        lda OldBad
        lsr
        jsr PrintMatch
+       lda RangeShown
        beq PrintRangeDone
PrintRange
        lda RangeRefused
        lsr
        bcc +
        lda #<MsgRangeOK
        ldy #>MsgRangeOK
        jmp Print
+       lda #<MsgRangeBad
        ldy #>MsgRangeBad
        jmp Print
PrintRangeDone
        rts

; Carry clear if Sum = SumBefore
SumMatches
        lda Sum
        cmp SumBefore
        bne +
        lda Sum+1
        cmp SumBefore+1
        bne +
        clc
        rts
+       sec
        rts

PrintMatch
        bcs +
        lda #<MsgMatch
        ldy #>MsgMatch
        jmp Print
+       lda #<MsgMismatch
        ldy #>MsgMismatch
        jmp Print

; ---------------------------------------------------------------- the image

; 16-bit sum of the bytes the splash stashes -> Sum
Checksum
        lda #0
        sta Sum
        sta Sum+1
        lda #<Bitmap
        ldx #>Bitmap
        ldy #>BitmapLen
        sty Count+1
        ldy #<BitmapLen
        jsr SumRange
        lda #<ScreenRAM
        ldx #>ScreenRAM
        ldy #>ScreenLen
        sty Count+1
        ldy #<ScreenLen
        ; fall through

; A/X = start, Y and Count+1 = length
SumRange
        sta Ptr
        stx Ptr+1
        sty Count
        ldy #0
-       lda Count
        ora Count+1
        beq ++
        lda (Ptr),y
        clc
        adc Sum
        sta Sum
        bcc +
        inc Sum+1
+       inc Ptr
        bne +
        inc Ptr+1
+       lda Count
        bne +
        dec Count+1
+       dec Count
        jmp -
++      rts

; Concentric diamonds, with a color pair per cell from its position, so a lost or shifted
; byte shows
DrawImage
        lda #<Bitmap
        sta Ptr
        lda #>Bitmap
        sta Ptr+1
        lda #0
        sta Hi
        ldx #32
        ldy #0
-       tya
        and #7
        sta Tmp
        tya
        lsr
        lsr
        lsr
        clc
        adc Hi
        eor Tmp
        asl
        eor Hi
        sta (Ptr),y
        iny
        bne -
        inc Ptr+1
        inc Hi
        dex
        bne -

        lda #>ScreenRAM
        sta Ptr+1
        ldx #4
        ldy #0
-       tya
        lsr
        lsr
        and #$0f
        sta Tmp
        tya
        asl
        asl
        asl
        asl
        ora Tmp
        eor Ptr+1
        sta (Ptr),y
        iny
        bne -
        inc Ptr+1
        dex
        bne -
        rts

ClearImage
        lda #>Bitmap
        ldx #32
        jsr ZeroPages
        lda #>ScreenRAM
        ldx #4
ZeroPages
        sta Ptr+1
        lda #0
        sta Ptr
        tay
-       sta (Ptr),y
        iny
        bne -
        inc Ptr+1
        dex
        bne -
        rts

BitmapOn
        lda $d011
        ora #$20
        sta $d011
        lda #$18
        sta $d018
        lda #0
        sta $d020
        rts

TextOn  lda $d011
        and #$df
        sta $d011
        lda #$15
        sta $d018
        lda #14
        sta $d020
        jmp Header

; ---------------------------------------------------------------- timing and output

ClockStart
        sei
        lda Jiffy+1
        sta T0
        lda Jiffy
        sta T0+1
        cli
        rts

ClockStop
        sei
        lda Jiffy+1
        sec
        sbc T0
        sta Elapsed
        lda Jiffy
        sbc T0+1
        sta Elapsed+1
        cli
        rts

WaitSecond
        lda Jiffy+1
        clc
        adc #60
-       cmp Jiffy+1
        bne -
        rts

; A/Y -> zero-terminated string
Print   sta Ptr
        sty Ptr+1
        ldy #0
-       lda (Ptr),y
        beq +
        jsr CHROUT
        iny
        bne -
+       rts

; A = low, X = high: "<n> jiffies" and a newline
PrintJiffies
        jsr PrintDec
        lda #<MsgJiffies
        ldy #>MsgJiffies
        jmp Print

; A = low, X = high, in decimal without leading zeros
PrintDec
        sta Num
        stx Num+1
        lda #0
        sta Started
        ldx #0
--      ldy #'0'
-       lda Num
        sec
        sbc Pow10,x
        sta Tmp
        lda Num+1
        sbc Pow10+1,x
        bcc +
        sta Num+1
        lda Tmp
        sta Num
        iny
        bne -
+       cpy #'0'
        bne +
        lda Started
        bne +
        cpx #8                  ; always print the units digit
        bne ++
+       sty Started
        tya
        jsr CHROUT
++      inx
        inx
        cpx #10
        bne --
        rts

Pow10   !word 10000, 1000, 100, 10, 1

; ---------------------------------------------------------------- data

MsgTitle    !pet 147, "vdcstashdemo: c128 vdc ram from c64 mode", 13, 13, 0
MsgNone     !pet "no vdc stash: not a c128, or no vdc.", 13, 0
MsgSize     !pet "vdc stash size: ", 0
MsgKB       !pet "k", 13, 0
MsgFound    !pet "splash found from an earlier run.", 13, "restoring it...", 13, 0
MsgOld      !pet "earlier splash restored in ", 0
MsgRangeOK  !pet "copy past the end refused, as it should.", 13, 0
MsgRangeBad !pet "copy past the end was not refused!", 13, 0
MsgSplash   !pet 13, "stashing a hi-res image (9000 bytes)...", 13, 0
MsgStashed  !pet "stashed in ", 0
MsgRestored !pet "restored in ", 0
MsgJiffies  !pet " jiffies (1/60 s)", 13, 0
MsgMatch    !pet "checksum matches.", 13, 0
MsgMismatch !pet "checksum mismatch!", 13, 0

Magic       !text "VDCS"
HeaderBuf   !fill 6, 0
Kb          !byte 0
HadOld      !byte 0
OldBad      !byte 0
RangeShown  !byte 0
RangeRefused !byte 0
Hi          !byte 0
Tmp         !byte 0
Started     !byte 0
Count       !word 0
Num         !word 0
T0          !word 0
Elapsed     !word 0
StashTime   !word 0
OldTime     !word 0
Sum         !word 0
SumBefore   !word 0
