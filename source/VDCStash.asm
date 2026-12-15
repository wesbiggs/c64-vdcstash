; VDCStash: use a C128's 8563 VDC RAM as a stash from C64 mode, with no cartridge.
;
; Run on a C128 in C64 mode (LOAD"VDCSTASH",8 : RUN). It
;   1. checks it is on a C128 ($D030) and that a VDC answers at $D600,
;   2. initializes the VDC with the C128 KERNAL's own register table,
;   3. restores and shows a splash image left in VDC RAM by an earlier run, if there is one,
;   4. tests VDC RAM in 64 KB mode and in 16 KB mode to find how much there is,
;   5. draws a hi-res image, stashes it in VDC RAM, wipes it, and copies it back.
; Running it a second time (without a reset) shows step 3: the "start over" case.
;
; Build: acme -f cbm -o build/VDCStash.prg source/VDCStash.asm
;
; The VDC is reached only through two registers: write a register number to $D600, wait for
; bit 7 of $D600 (ready), then read or write $D601. Register 31 is the data port; each access
; to it moves the VDC's update address (R18/R19) on by one. Nothing here may run on a real C64:
; there $D600 is a SID mirror, so the C128 check comes before any VDC access.

!cpu 6502

VDCAdr     = $d600
VDCData    = $d601
VICIIeClk  = $d030          ; C128 VIC-IIe: bits 0-1 are real; a C64's VIC-II reads $ff
PALFlag    = $02a6          ; C64 KERNAL: 1 = PAL
Jiffy      = $a1            ; C64 KERNAL jiffy clock, $a1 = mid byte, $a2 = low byte
CHROUT     = $ffd2

Ptr        = $fb            ; $fb/$fc
Pages      = $fd
Hi         = $fe

Bitmap     = $2000          ; VIC bank 0, $D018 = $18 puts the bitmap here and colors at $0400
ScreenRAM  = $0400

; The stash: 32 pages of bitmap ($2000-$3fff) then 4 pages of colors ($0400-$07ff), 9216 bytes
; from VDC address $0000. A 6-byte header at $3ff0 marks it valid for the next run.
StashPages = 36
HeaderAdr  = $3ff0

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

start
        lda #0                  ; a second RUN starts with the variables the first left
        sta HadOld
        sta OldBad
        sta SizeMsg+1
        lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print

        lda VICIIeClk
        cmp #$ff
        bne +
        lda #<MsgNotC128
        ldy #>MsgNotC128
        jmp Print
+
        jsr VDCProbe
        bcc +
        lda #<MsgNoVDC
        ldy #>MsgNoVDC
        jmp Print
+
        jsr VDCInit
        lda VDCAdr
        and #7
        sta Rev
        jsr Header

        ; --- 3: an image left by an earlier run?
        jsr CheckHeader
        bcs NoOldStash
        lda #<MsgFound
        ldy #>MsgFound
        jsr Print
        jsr WaitSecond
        jsr BitmapOn
        jsr ClockStart
        jsr Restore
        jsr ClockStop
        lda Elapsed
        sta OldTime
        lda Elapsed+1
        sta OldTime+1
        jsr Checksum
        jsr SumMatches
        rol OldBad              ; bit 0 = carry: 1 = mismatch
        inc HadOld
        jsr WaitSecond
        jsr WaitSecond
        jsr TextOn
NoOldStash

        ; --- 4: how much RAM?
        lda #<MsgTest64
        ldy #>MsgTest64
        jsr Print
        jsr Mode64K
        ldx #0                  ; 256 pages
        jsr RAMTest
        bcs +
        lda #<Msg64K
        ldy #>Msg64K
        jmp SizeDone
+       lda #<MsgNo
        ldy #>MsgNo
        jsr Print
        lda #<MsgTest16
        ldy #>MsgTest16
        jsr Print
        jsr Mode16K
        ldx #64
        jsr RAMTest
        bcc +
        lda #<MsgRAMBad
        ldy #>MsgRAMBad
        jmp Print
+       lda #<Msg16K
        ldy #>Msg16K
SizeDone
        sta SizeMsg
        sty SizeMsg+1
        jsr Print
        jsr Mode16K             ; the stash always uses 16 KB mode, so it works on any C128

        ; --- 5: stash a splash image and bring it back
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
        jsr Stash
        jsr ClockStop
        lda Elapsed
        sta StashTime
        lda Elapsed+1
        sta StashTime+1
        jsr WriteHeader

        jsr ClearImage
        jsr WaitSecond

        jsr ClockStart
        jsr Restore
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
        lda #<MsgRestore2
        ldy #>MsgRestore2
        jsr Print
        lda Elapsed
        ldx Elapsed+1
        jsr PrintJiffies
        jsr SumMatches
        jmp PrintMatch

; Title, revision, and whatever earlier steps found, so a text screen cleared by the bitmap
; still shows every result
Header  lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print
        lda #<MsgRev
        ldy #>MsgRev
        jsr Print
        lda Rev
        ldx #0
        jsr PrintDec
        jsr NewLine
        lda HadOld
        beq +
        lda #<MsgRestored
        ldy #>MsgRestored
        jsr Print
        lda OldTime
        ldx OldTime+1
        jsr PrintJiffies
        lda OldBad
        lsr
        jsr PrintMatch
+       lda SizeMsg+1
        beq +
        lda #<MsgSizeIs
        ldy #>MsgSizeIs
        jsr Print
        lda SizeMsg
        ldy SizeMsg+1
        jsr Print
+       rts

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

; Carry clear: "checksum matches", set: "checksum mismatch"
PrintMatch
        bcs +
        lda #<MsgMatch
        ldy #>MsgMatch
        jmp Print
+       lda #<MsgMismatch
        ldy #>MsgMismatch
        jmp Print

; ---------------------------------------------------------------- VDC access

VDCWait bit VDCAdr
        bpl VDCWait
        rts

; X = register, A = value
VDCSet  stx VDCAdr
-       bit VDCAdr
        bpl -
        sta VDCData
        rts

; X = register -> A
VDCGet  stx VDCAdr
-       bit VDCAdr
        bpl -
        lda VDCData
        rts

; A = address high, Y = address low; leaves R31 selected for streaming through VDCData
VDCSeek ldx #18
        jsr VDCSet
        tya
        ldx #19
        jsr VDCSet
        ldx #31
        stx VDCAdr
        rts

; Carry clear if the update address registers hold what is written to them
VDCProbe
        lda #$12
        ldy #$34
        jsr VDCSeek
        ldx #18
        jsr VDCGet
        cmp #$12
        bne +
        ldx #19
        jsr VDCGet
        cmp #$34
        bne +
        clc
        rts
+       sec
        rts

; The C128 KERNAL's VDC table and its two patches, copied from KERNAL 318020-05 at $E2F8.
; Nothing guarantees the C128 ran it before entering C64 mode, and the VDC refreshes its DRAM
; from its display timing (R36 refreshes per line), so set every timing register here.
VDCInit ldy #0
-       ldx VDCTable,y
        bmi +
        lda VDCTable+1,y
        jsr VDCSet
        iny
        iny
        bne -
+       lda VDCAdr
        and #7
        beq +                   ; the KERNAL sets R25 = $47 on every revision but 0
        ldx #25
        lda #$47
        jsr VDCSet
+       lda PALFlag
        beq +
        ldx #4
        lda #$26
        jsr VDCSet
        ldx #7
        lda #$20
        jsr VDCSet
+       rts

VDCTable
        !byte $00,$7e, $01,$50, $02,$66, $03,$49, $04,$20, $05,$00, $06,$19, $07,$1d
        !byte $08,$00, $09,$07, $0a,$20, $0b,$07, $0c,$00, $0d,$00, $0e,$00, $0f,$00
        !byte $14,$08, $15,$00, $17,$08, $18,$20, $19,$40, $1a,$f0, $1b,$00, $1c,$20
        !byte $1d,$07, $22,$7d, $23,$64, $24,$05, $16,$78, $ff

; R28 bit 4 picks the DRAM type: 0 = 4416 (16 KB), 1 = 4164 (64 KB)
Mode64K ldx #28
        jsr VDCGet
        ora #$10
        jmp VDCSet
Mode16K ldx #28
        jsr VDCGet
        and #$ef
        jmp VDCSet

; ---------------------------------------------------------------- RAM test

; X = pages to test from VDC $0000 (0 = 256). Writes lo^hi to every byte, then its
; complement, reading back after each pass. If the VDC ignores an address bit, a byte is
; overwritten by an alias differing from it in one address bit, and lo^hi differs between the
; two, so a too-small RAM always fails. Carry set on any mismatch.
RAMTest stx Pages
        lda #$00
        jsr TestPass
        bcs +
        lda #$ff
        jsr TestPass
+       rts

TestPass
        sta Flip
        lda #0
        tay
        jsr VDCSeek
        lda #0
        sta Hi
        ldy #0
--      tya
        eor Hi
        eor Flip
-       bit VDCAdr
        bpl -
        sta VDCData
        iny
        bne --
        inc Hi
        lda Hi
        cmp Pages
        bne --

        lda #0
        tay
        jsr VDCSeek
        lda #0
        sta Hi
        ldy #0
--      tya
        eor Hi
        eor Flip
        sta Expect
-       bit VDCAdr
        bpl -
        lda VDCData
        cmp Expect
        bne Fail
        iny
        bne --
        inc Hi
        lda Hi
        cmp Pages
        bne --
        clc
        rts
Fail    sec
        rts

; ---------------------------------------------------------------- stash and restore

; The 36 stash pages in order: 32 of bitmap from $2000, 4 of colors from $0400. Each copies
; through VDCData with a ready poll per byte, about 20 cycles a byte.
Stash   lda #0
        tay
        jsr VDCSeek
        lda #>Bitmap
        ldx #32
        jsr StashPagesFrom
        lda #>ScreenRAM
        ldx #4
        ; fall through

; A = first page, X = page count
StashPagesFrom
        sta Ptr+1
        lda #0
        sta Ptr
        ldy #0
--      lda (Ptr),y
-       bit VDCAdr
        bpl -
        sta VDCData
        iny
        bne --
        inc Ptr+1
        dex
        bne --
        rts

Restore lda #0
        tay
        jsr VDCSeek
        lda #>Bitmap
        ldx #32
        jsr RestorePagesTo
        lda #>ScreenRAM
        ldx #4
        ; fall through

RestorePagesTo
        sta Ptr+1
        lda #0
        sta Ptr
        ldy #0
-       bit VDCAdr
        bpl -
        lda VDCData
        sta (Ptr),y
        iny
        bne -
        inc Ptr+1
        dex
        bne -
        rts

; Header at HeaderAdr: "VDCS", then the checksum of the stashed pages
WriteHeader
        lda #>HeaderAdr
        ldy #<HeaderAdr
        jsr VDCSeek
        ldy #0
-       lda Magic,y
        jsr PutByte
        iny
        cpy #4
        bne -
        lda Sum
        jsr PutByte
        lda Sum+1
        ; fall through
PutByte
-       bit VDCAdr
        bpl -
        sta VDCData
        rts

; Carry clear if the header is there; leaves its checksum in SumBefore
CheckHeader
        lda #>HeaderAdr
        ldy #<HeaderAdr
        jsr VDCSeek
        ldy #0
-       jsr GetByte
        cmp Magic,y
        bne +
        iny
        cpy #4
        bne -
        jsr GetByte
        sta SumBefore
        jsr GetByte
        sta SumBefore+1
        clc
        rts
+       sec
        rts

GetByte
-       bit VDCAdr
        bpl -
        lda VDCData
        rts

Magic   !text "VDCS"

; ---------------------------------------------------------------- the image

; 16-bit sum of the 36 stash pages -> Sum
Checksum
        lda #0
        sta Sum
        sta Sum+1
        lda #>Bitmap
        ldx #32
        jsr SumPages
        lda #>ScreenRAM
        ldx #4
SumPages
        sta Ptr+1
        lda #0
        sta Ptr
        ldy #0
-       lda (Ptr),y
        clc
        adc Sum
        sta Sum
        bcc +
        inc Sum+1
+       iny
        bne -
        inc Ptr+1
        dex
        bne -
        rts

; Concentric diamonds: each 8x8 cell's bits come from (cell column + row) and the pixel row,
; and each cell gets a color pair from its position, so a lost or shifted page shows.
DrawImage
        lda #<Bitmap
        sta Ptr
        lda #>Bitmap
        sta Ptr+1
        lda #0
        sta Hi                  ; byte index within the page run, high part
        ldx #32
        ldy #0
-       tya
        and #7                  ; pixel row within the cell
        sta Expect
        tya
        lsr
        lsr
        lsr                     ; cell column (low part)
        clc
        adc Hi
        eor Expect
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
        sta Expect
        tya
        asl
        asl
        asl
        asl
        ora Expect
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

; Back to the text screen: clear it (it held the color matrix) and restore $D011/$D018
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

NewLine lda #13
        jmp CHROUT

; A = low, X = high: "<n> JIFFIES" and a newline
PrintJiffies
        jsr PrintDec
        lda #<MsgJiffies
        ldy #>MsgJiffies
        jmp Print

; A = low, X = high, printed in decimal without leading zeros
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

MsgTitle    !pet 147, "vdcstash: c128 vdc ram from c64 mode", 13, 13, 0
MsgSizeIs   !pet "vdc ram test ", 0
MsgNotC128  !pet "not a c128 ($d030 reads $ff).", 13, 0
MsgNoVDC    !pet "no vdc answers at $d600.", 13, 0
MsgRev      !pet "vdc revision ", 0
MsgFound    !pet "stash found from an earlier run.", 13, "restoring it...", 13, 0
MsgRestored !pet "earlier stash restored in ", 0
MsgTest64   !pet "testing 64k mode... ", 0
MsgTest16   !pet "testing 16k mode... ", 0
Msg64K      !pet "ok: 64k", 13, 0
Msg16K      !pet "ok: 16k", 13, 0
MsgNo       !pet "no", 13, 0
MsgRAMBad   !pet "failed: vdc ram unusable", 13, 0
MsgSplash   !pet 13, "stashing a 9216-byte hi-res image...", 13, 0
MsgStashed  !pet "stashed in ", 0
MsgRestore2 !pet "restored in ", 0
MsgJiffies  !pet " jiffies (1/60 s)", 13, 0
MsgMatch    !pet "checksum matches.", 13, 0
MsgMismatch !pet "checksum mismatch!", 13, 0

Rev         !byte 0
HadOld      !byte 0
OldBad      !byte 0
SizeMsg     !word 0
Flip        !byte 0
Expect      !byte 0
Started     !byte 0
Tmp         !byte 0
Num         !word 0
T0          !word 0
Elapsed     !word 0
StashTime   !word 0
OldTime     !word 0
Sum         !word 0
SumBefore   !word 0
