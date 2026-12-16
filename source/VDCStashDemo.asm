; VDCStashDemo: lib/vdcstash.inc in use. Run on a C128 in C64 mode.
;
; It asks the library for the stash size, restores a splash image an earlier run left in VDC
; RAM (RUN it twice without a reset to see that), shows that a copy past the end of VDC RAM is
; refused, then draws a hi-res image, stashes it, wipes it and copies it back.
;
; It copies the image at 2 MHz with the 40-column screen blanked (vdc_stash_fast), the fastest
; way: the image goes blank while it copies. Built with VDCSTASH_DEMO_SLOW defined (for example
; acme -DVDCSTASH_DEMO_SLOW=1 ...) it copies at 1 MHz with the screen on instead: at 2 MHz the
; screen shows garbage, so a program that keeps it on has to stay at 1 MHz.
;
; With VDCSTASH_DEMO_RLE defined (source/VDCStashRLEDemo.asm does that) it stashes the image
; packed, with lib/vdcstash_rle.inc, and says how small it got.
;
; Build, from the repository root:
;   acme -f cbm -o build/VDCStashDemo.prg source/VDCStashDemo.asm

!cpu 6502

CHROUT     = $ffd2
Jiffy      = $a1            ; C64 KERNAL jiffy clock: $a1 = mid byte, $a2 = low byte

Ptr        = $fd            ; $fd/$fe; the library uses $fb/$fc
Glyph      = $22            ; $22/$23, a BASIC scratch pointer, free while this runs

Bitmap     = $2000          ; VIC bank 0, $D018 = $18: bitmap here, colors at $0400
ScreenRAM  = $0400
BitmapLen  = 8000
ScreenLen  = 1000

; Where the splash goes in VDC RAM: the bitmap, the colors right after it, and a 6-byte header
; ("VDCS" and a checksum) that tells the next run the image is there. All of it is below $4000,
; so it fits a 16 KB VDC. Packed, the colors' stream starts where the bitmap's ends, and the
; header says "VDCR".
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
!ifdef VDCSTASH_DEMO_RLE {
!source "lib/vdcstash_rle.inc"
}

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
        jsr StashSplash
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
!ifdef VDCSTASH_DEMO_RLE {
        lda #<MsgPacked
        ldy #>MsgPacked
        jsr Print
        lda Packed
        ldx Packed+1
        jsr PrintDec
        lda #<MsgBytes
        ldy #>MsgBytes
        jsr Print
}
        lda #<MsgRestored
        ldy #>MsgRestored
        jsr Print
        lda Elapsed
        ldx Elapsed+1
        jsr PrintJiffies
        jsr SumMatches
        jmp PrintMatch

; The image's copies, at 2 MHz with the screen blanked unless built with VDCSTASH_DEMO_SLOW
StashSplash
        jsr Fast
        jsr StashCopies
        jmp Slow

RestoreSplash
        jsr Fast
        jsr RestoreCopies
        jmp Slow

!ifndef VDCSTASH_DEMO_SLOW {
Fast = vdc_stash_fast
Slow = vdc_stash_slow
} else {
Fast    rts
Slow    rts
}

!ifndef VDCSTASH_DEMO_RLE {
StashCopies
        +to_vdc_stash Bitmap, BitmapLen, VBitmap
        +to_vdc_stash ScreenRAM, ScreenLen, VScreen
        rts

RestoreCopies
        +from_vdc_stash VBitmap, BitmapLen, Bitmap
        +from_vdc_stash VScreen, ScreenLen, ScreenRAM
        rts
} else {
; Two streams back to back: the colors' starts at the bitmap's address plus its packed size.
; Packed = both sizes.
StashCopies
        +to_vdc_stash_rle Bitmap, BitmapLen, VBitmap
        lda vs_packed
        sta Packed
        lda vs_packed+1
        sta Packed+1
        jsr ScreenStream
        jsr to_vdc_stash_rle
        lda Packed
        clc
        adc vs_packed
        sta Packed
        lda Packed+1
        adc vs_packed+1
        sta Packed+1
        rts

RestoreCopies
        +from_vdc_stash_rle VBitmap, BitmapLen, Bitmap
        bcs +
        jsr ScreenStream
        jsr from_vdc_stash_rle
+       rts

; vs_vdc += vs_packed; the colors' address and length
ScreenStream
        lda vs_vdc
        clc
        adc vs_packed
        sta vs_vdc
        lda vs_vdc+1
        adc vs_packed+1
        sta vs_vdc+1
        lda #<ScreenRAM
        sta vs_dram
        lda #>ScreenRAM
        sta vs_dram+1
        lda #<ScreenLen
        sta vs_len
        lda #>ScreenLen
        sta vs_len+1
        rts
}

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

; A test card: a frame, a grid every 40 pixels, both diagonals, eight color bars and a label,
; so a lost, shifted or swapped page shows at a glance
DrawImage
        jsr ClearImage

        ldx #0                  ; horizontal lines
--      lda HLines,x
        sta PY
        lda #0
        sta PX
        sta PX+1
-       jsr Plot
        jsr NextX
        bcc -
        inx
        cpx #HLineCount
        bne --

        ldx #0                  ; vertical lines
--      lda VLinesLo,x
        sta PX
        lda VLinesHi,x
        sta PX+1
        lda #0
        sta PY
-       jsr Plot
        inc PY
        lda PY
        cmp #200
        bne -
        inx
        cpx #VLineCount
        bne --

        lda #0                  ; diagonals: y = x * 5 / 8, and 199 minus that
        sta PX
        sta PX+1
-       lda PX                  ; Num = PX * 5
        sta Num
        lda PX+1
        sta Num+1
        asl Num
        rol Num+1
        asl Num
        rol Num+1
        lda Num
        clc
        adc PX
        sta Num
        lda Num+1
        adc PX+1
        lsr                     ; / 8: the result fits in 8 bits
        ror Num
        lsr
        ror Num
        lsr
        ror Num
        lda Num
        sta PY
        jsr Plot
        lda #199
        sec
        sbc Num
        sta PY
        jsr Plot
        jsr NextX
        bcc -

        ldx #0                  ; the label, glyphs from the character ROM
-       lda Label,x
        jsr PutChar
        inx
        cpx #LabelLen
        bne -

        lda #<ScreenRAM         ; color bars: 25 rows of the 40-byte bar row
        sta Ptr
        lda #>ScreenRAM
        sta Ptr+1
        ldx #25
--      ldy #39
-       lda BarRow,y
        sta (Ptr),y
        dey
        bpl -
        lda Ptr
        clc
        adc #40
        sta Ptr
        bcc +
        inc Ptr+1
+       dex
        bne --
        rts

; PX += 1; carry set once PX reaches 320
NextX   inc PX
        bne +
        inc PX+1
+       lda PX+1
        cmp #>320
        bcc +
        lda PX
        cmp #<320
+       rts

; Set pixel (PX, PY). Keeps X.
Plot    stx PlotX
        lda PY
        lsr
        lsr
        lsr
        tax
        lda PX
        and #$f8
        clc
        adc RowLo,x
        sta Ptr
        lda PX+1
        adc RowHi,x
        sta Ptr+1
        lda PY
        and #7
        tay
        lda PX
        and #7
        tax
        lda BitMask,x
        ora (Ptr),y
        sta (Ptr),y
        ldx PlotX
        rts

; A = screen code, X = label position: copy its 8 glyph rows into the label's cell. Keeps X.
PutChar sta Glyph
        lda #0
        sta Glyph+1
        asl Glyph                 ; glyph address = $D000 + code * 8
        rol Glyph+1
        asl Glyph
        rol Glyph+1
        asl Glyph
        rol Glyph+1
        lda Glyph+1
        clc
        adc #$d0
        sta Glyph+1
        txa                     ; cell address = label row + (first column + X) * 8
        clc
        adc #LabelCol
        sta Ptr
        lda #0
        sta Ptr+1
        asl Ptr
        rol Ptr+1
        asl Ptr
        rol Ptr+1
        asl Ptr
        rol Ptr+1
        lda Ptr
        clc
        adc #<(Bitmap + LabelRow * 320)
        sta Ptr
        lda Ptr+1
        adc #>(Bitmap + LabelRow * 320)
        sta Ptr+1
        sei                     ; character ROM in at $D000 while copying
        lda $01
        pha
        and #$fb
        sta $01
        ldy #7
-       lda (Glyph),y
        sta (Ptr),y
        dey
        bpl -
        pla
        sta $01
        cli
        rts

HLines      !byte 0, 40, 80, 120, 160, 199
HLineCount  = 6
VLinesLo    !byte <0, <40, <80, <120, <160, <200, <240, <280, <319
VLinesHi    !byte >0, >40, >80, >120, >160, >200, >240, >280, >319
VLineCount  = 9
BitMask     !byte $80, $40, $20, $10, $08, $04, $02, $01
RowLo
!for r, 0, 24 { !byte <(Bitmap + r * 320) }
RowHi
!for r, 0, 24 { !byte >(Bitmap + r * 320) }

; Hi-res color byte: pixel color in the high nybble, background in the low. White, yellow,
; cyan, green, purple, red, blue, black, with black lines on the light bars and white on the dark.
BarRow
        !fill 5, $01
        !fill 5, $07
        !fill 5, $03
        !fill 5, $05
        !fill 5, $14
        !fill 5, $12
        !fill 5, $16
        !fill 5, $10

LabelRow    = 2
LabelCol    = 13
Label       !scr "vdcstash test"
LabelLen    = * - Label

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

!ifndef VDCSTASH_DEMO_RLE {
MsgTitle    !pet 147, "vdcstashdemo: c128 vdc ram from c64 mode", 13, 13, 0
} else {
MsgTitle    !pet 147, "vdcstashdemo, packed: c128 vdc ram", 13, "from c64 mode", 13, 13, 0
MsgPacked   !pet "packed 9000 bytes into ", 0
MsgBytes    !pet 13, 0
Packed      !word 0
}
MsgNone     !pet "no vdc stash: not a c128, no vdc, or", 13, "the vdc never reports ready.", 13, 0
MsgSize     !pet "vdc stash size: ", 0
MsgKB       !pet "k", 13, 0
MsgFound    !pet "splash found from an earlier run.", 13, "restoring it...", 13, 0
MsgOld      !pet "earlier splash restored in ", 0
MsgRangeOK  !pet "copy past the end refused, as it should.", 13, 0
MsgRangeBad !pet "copy past the end was not refused!", 13, 0
!ifndef VDCSTASH_DEMO_SLOW {
MsgSplash   !pet 13, "stashing a hi-res image (9000 bytes)", 13
            !pet "at 2 mhz, the screen blank meanwhile...", 13, 0
} else {
MsgSplash   !pet 13, "stashing a hi-res image (9000 bytes)", 13
            !pet "at 1 mhz, the screen on...", 13, 0
}
MsgStashed  !pet "stashed in ", 0
MsgRestored !pet "restored in ", 0
MsgJiffies  !pet " jiffies (1/60 s)", 13, 0
MsgMatch    !pet "checksum matches.", 13, 0
MsgMismatch !pet "checksum mismatch!", 13, 0

!ifndef VDCSTASH_DEMO_RLE {
Magic       !text "VDCS"
} else {
Magic       !text "VDCR"
}
HeaderBuf   !fill 6, 0
Kb          !byte 0
HadOld      !byte 0
OldBad      !byte 0
RangeShown  !byte 0
RangeRefused !byte 0
PX          !word 0
PY          !byte 0
PlotX       !byte 0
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
