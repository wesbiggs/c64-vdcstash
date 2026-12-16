; VDCBench: how fast lib/vdcstash.inc moves bytes, and how much of that is waiting for the VDC.
; Run on a C128 in C64 mode. It overwrites VDC RAM, so a stash left by the demo is gone after.
;
; It copies 8192 bytes to and from VDC RAM in each of nine setups: five VDC display settings at
; 1 MHz with the 40-column screen blanked, then 2 MHz ($D030 bit 0) with two of them, then the
; library's 8x1 display with the 40-column screen on, at 1 and 2 MHz. For each it prints:
;
;   write, read    cycles a byte for the library's own to_vdc_stash and from_vdc_stash
;   (n)            failed polls of the ready bit a byte, from a copy of the same loops that
;                  counts them. In that counting loop a failed poll costs 15 cycles (BIT, BMI,
;                  INC, BNE), so 15 * n is about the waiting: write minus 20, read minus 21.
;                  The library's own loop polls every 7 cycles, so it waits in steps of 7.
;   no wait        cycles a byte for a write loop that never checks the ready bit, then how many
;                  of the 8192 bytes read back wrong. 0 bad means the VDC keeps up unpolled.
;   bad            only if the library's own write and read did not bring the data back intact
;
; Last, at 8x1 with the screen blanked, no-wait write loops of about 9, 11, 13 and 14 cycles a
; byte at 1 MHz and at 2 MHz, each with its bad bytes: how much margin an unpolled write has.
;
; Cycles are CIA cycles (CIA 2 timers A and B chained), which run at the C64 clock even at 2 MHz,
; so they are wall time: 1,022,727 a second on NTSC, 985,248 on PAL. Interrupts are off while it
; measures and sprites are off; with the screen blanked no badlines are in the numbers either.
; Without any waiting the library's loops take 20 cycles a byte (write) and 21 (read).
;
; Build, from the repository root:
;   acme -f cbm -o build/VDCBench.prg source/VDCBench.asm

!cpu 6502

CHROUT  = $ffd2
GETIN   = $ffe4
Ptr     = $fd
Buf     = $4000             ; 8192 bytes of pattern
Buf2    = $6000             ; read back here
LEN     = $2000
PAGES   = >LEN
BufFlip = (>Buf) XOR (>Buf2)  ; flips a pointer between the two buffers

CIA2_TA = $dd04
CIA2_TB = $dd06
CIA2_CRA = $dd0e
CIA2_CRB = $dd0f

NROWS   = 9                 ; setups, as in RowDisp, RowFast and RowScreen
SLOT    = 24                ; bytes of results a setup
MARGIN  = NROWS * SLOT      ; then 8 no-wait results of 5 bytes: 2 clocks x 4 loops

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

        jmp Main

!source "lib/vdcstash.inc"

!zone Main
Main    lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print
        jsr vdc_stash_size_kb
        bne +
        lda #<MsgNone
        ldy #>MsgNone
        jmp Print
+       ldx #0
        jsr PrintDec8
        lda #<MsgKB
        ldy #>MsgKB
        jsr Print

        ldx #0                  ; a pattern with few runs: every byte of each page differs
        ldy #PAGES
        lda #<Buf
        sta Ptr
        lda #>Buf
        sta Ptr+1
--      tya
        sta Tmp
-       txa
        eor Tmp
        asl
        adc Tmp
        eor #$5a
        sty Tmp+1
        ldy #0
        sta (Ptr),y
        ldy Tmp+1
        inc Ptr
        bne +
        inc Ptr+1
+       inx
        bne -
        dey
        bne --

        lda #<MsgWait
        ldy #>MsgWait
        jsr Print

        sei
        lda $d015               ; no sprites, a blank screen: no VIC cycles stolen
        sta SaveSpr
        lda #0
        sta $d015
        lda $d011
        sta SaveD011
        and #$ef
        sta $d011
-       lda $d011               ; wait for the next frame, the first with no badlines
        bpl -
-       lda $d011
        bmi -

        jsr TimerCalibrate

        lda #0
        sta Row
-       ldx Row
        lda RowScreen,x
        jsr ScreenSet
        ldx Row
        lda RowDisp,x
        jsr Display
        ldx Row
        lda RowFast,x
        sta $d030
        jsr MeasureAll
        lda #0
        sta $d030
        inc Row
        lda Row
        cmp #NROWS
        bne -

        lda #0                  ; no-wait margin: 8x1, screen blanked, 1 then 2 MHz
        jsr ScreenSet
        lda #4
        jsr Display
        lda #0
        sta Loop
-       lda Loop
        lsr
        lsr
        sta $d030               ; loops 0-3 at 1 MHz, 4-7 at 2 MHz
        jsr MeasureMargin
        inc Loop
        lda Loop
        cmp #8
        bne -
        lda #0
        sta $d030

        jsr vs_init_regs        ; leave the library's own setting
        lda SaveD011
        sta $d011
        lda SaveSpr
        sta $d015
        cli

        lda #<MsgHead
        ldy #>MsgHead
        jsr Print
        lda #0
        sta Row
-       jsr Report
        inc Row
        lda Row
        cmp #NROWS
        bne -
        lda #<MsgKey            ; the margin on a screen of its own
        ldy #>MsgKey
        jsr Print
        lda #0
        sta $c6                 ; forget keys pressed while it measured
-       jsr GETIN
        beq -
        jmp ReportMargin

; A = 0: blank the 40-column screen, else show it. Then wait for the next frame to start, so a
; whole frame runs with the new setting.
!zone ScreenSet
ScreenSet
        beq +
        lda SaveD011
        ora #$10
        bne ++
+       lda SaveD011
        and #$ef
++      and #$7f                ; bit 7 would set the raster compare
        sta $d011
-       lda $d011
        bpl -
-       lda $d011
        bmi -
        rts

; ---------------------------------------------------------------- display settings

; Setting (in A) of the VDC display, on top of the KERNAL's register table. 4 is the library's own
; (vs_small_display). Total timing (R0, R4,
; R5, R7) and the refresh count (R36) stay as they are: the VDC refreshes its DRAM from them.
!zone Display
Display sta Tmp
        jsr vs_kernal_regs
        lda Tmp
        beq .done               ; 0: the KERNAL's 80x25 with attributes
        cmp #2
        beq .rows               ; 2: one row of text
        ldx #25                 ; 1, 3, 4: attributes off (R25 bit 6)
        jsr vs_get
        and #$bf
        jsr vs_set
        lda Tmp
        cmp #1
        beq .done
.rows   ldx #6                  ; 2, 3, 4: one character row displayed
        lda #1
        jsr vs_set
        lda Tmp
        cmp #4
        bne .done
        ldx #1                  ; 4: and eight columns
        lda #8
        jsr vs_set
.done   rts

; ---------------------------------------------------------------- measurements

; Row = result slot. Fills Results + Row * SLOT with five 24-bit counts, at offsets 0-14: write
; cycles, read cycles, write polls, read polls, no-wait cycles; then 16-bit bad counts, of the
; no-wait write at 15 and of the library's write and read at 17.
!zone MeasureAll
MeasureAll
        lda Row
        jsr SlotOf

        jsr SetParams           ; the library's write
        jsr TimerStart
        jsr to_vdc_stash
        jsr TimerStop
        ldx #0
        jsr StoreTime

        jsr SetParams           ; the library's read
        lda #>Buf2
        sta vs_dram+1
        jsr TimerStart
        jsr from_vdc_stash
        jsr TimerStop
        ldx #3
        jsr StoreTime
        jsr CountBad            ; did the library's copies bring it back?
        ldx Slot
        lda Bad
        sta Results+17,x
        lda Bad+1
        sta Results+18,x

        lda #>Buf
        jsr CountWrite
        ldx #6
        jsr StorePolls
        lda #>Buf2
        jsr CountRead
        ldx #9
        jsr StorePolls

        jsr FillNot             ; so a write the VDC drops shows as a bad byte
        jsr TimerStart
        jsr NoWaitWrite
        jsr TimerStop
        ldx #12
        jsr StoreTime
        jsr SetParams           ; read back what landed, and count what differs
        lda #>Buf2
        sta vs_dram+1
        jsr from_vdc_stash
        jsr CountBad
        ldx Slot
        lda Bad
        sta Results+15,x
        lda Bad+1
        sta Results+16,x
        rts

; Slot = A * 24
SlotOf  asl
        asl
        asl
        sta Slot
        asl
        clc
        adc Slot
        sta Slot
        rts

; Loop (0-7) of the no-wait margin: time it and count bad bytes into Results + MARGIN + Loop * 5
!zone MeasureMargin
MeasureMargin
        lda Loop
        asl
        asl
        adc Loop                ; carry is clear: Loop * 5
        adc #MARGIN
        sta Slot
        jsr FillNot
        lda Loop
        and #3
        asl
        tax
        lda MarginLoops,x
        sta LoopVec
        lda MarginLoops+1,x
        sta LoopVec+1
        jsr TimerStart
        jsr .call
        jsr TimerStop
        ldx #0
        jsr StoreTime
        jsr SetParams
        lda #>Buf2
        sta vs_dram+1
        jsr from_vdc_stash
        jsr CountBad
        ldx Slot
        lda Bad
        sta Results+3,x
        lda Bad+1
        sta Results+4,x
        rts
.call   jmp (LoopVec)

MarginLoops !word NoWait9, NoWait11, NoWait13, NoWaitWrite

SetParams
        lda #<Buf
        sta vs_dram
        lda #>Buf
        sta vs_dram+1
        lda #<LEN
        sta vs_len
        lda #>LEN
        sta vs_len+1
        lda #0
        sta vs_vdc
        sta vs_vdc+1
        rts

; Results + Slot + X = the timer's count (3 bytes)
StoreTime
        txa
        clc
        adc Slot
        tax
        lda Elapsed
        sta Results,x
        lda Elapsed+1
        sta Results+1,x
        lda Elapsed+2
        sta Results+2,x
        rts

StorePolls
        txa
        clc
        adc Slot
        tax
        lda Polls
        sta Results,x
        lda Polls+1
        sta Results+1,x
        lda Polls+2
        sta Results+2,x
        rts

; The library's write and read loops, with a count of the polls that found the VDC not ready
!zone CountWrite
CountWrite
        jsr CountStart
.page   lda (vs_ptr),y
.wait   bit VS_ADR
        bmi .go
        inc Polls
        bne .wait
        inc Polls+1
        bne .wait
        inc Polls+2
        jmp .wait
.go     sta VS_DATA
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
        rts

!zone CountRead
CountRead
        jsr CountStart
.page
.wait   bit VS_ADR
        bmi .go
        inc Polls
        bne .wait
        inc Polls+1
        bne .wait
        inc Polls+2
        jmp .wait
.go     lda VS_DATA
        sta (vs_ptr),y
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
        rts

; A = C64 buffer page. Seek to VDC 0, point vs_ptr at the buffer, X = pages, Y = 0, Polls = 0
CountStart
        sta vs_ptr+1
        lda #0
        sta vs_ptr
        sta Polls
        sta Polls+1
        sta Polls+2
        tay
        jsr vs_seek
        ldx #PAGES
        ldy #0
        rts

; VDC RAM = the complement of Buf, polled
!zone FillNot
FillNot lda #>Buf
        jsr CountStart
.page   lda (vs_ptr),y
        eor #$ff
-       bit VS_ADR
        bpl -
        sta VS_DATA
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
        rts

; Writes with no ready check at all: 14 cycles a byte. Aligned, so no branch crosses a page.
!align 255, 0
!zone NoWaitWrite
NoWaitWrite
        lda #0
        tay
        jsr vs_seek
        jsr vs_ready_wait       ; start from a ready VDC, as the polled loops do
        lda #<Buf
        sta vs_ptr
        lda #>Buf
        sta vs_ptr+1
        ldx #PAGES
        ldy #0
.page   lda (vs_ptr),y
        sta VS_DATA
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
        rts

; Writes with no ready check, unrolled: 16 bytes of LDA abs,X and STA, each with .pad NOPs, then
; 13 cycles of loop, and 102 more a page to move the LDAs on. About 8.9, 10.9 and 12.9 cycles a
; byte for .pad 0, 1 and 2.
!macro nowait_unrolled .pad {
        lda #0
        tay
        jsr vs_seek
        jsr vs_ready_wait
        lda #>Buf
        !for k, 0, 15 {
        sta .body + k * (6 + .pad) + 2
        }
        lda #PAGES
        sta Pages
        ldx #0
.body
        !for k, 0, 15 {
        lda Buf + k,x
        sta VS_DATA
        !if .pad >= 1 { nop }
        !if .pad >= 2 { nop }
        }
        txa
        clc
        adc #16
        tax
        beq +
        jmp .body
+
        !for k, 0, 15 {
        inc .body + k * (6 + .pad) + 2
        }
        dec Pages
        beq +
        jmp .body
+       rts
}

!zone NoWait9
NoWait9  +nowait_unrolled 0
!zone NoWait11
NoWait11 +nowait_unrolled 1
!zone NoWait13
NoWait13 +nowait_unrolled 2

; Bad = bytes where Buf2 differs from Buf
!zone CountBad
CountBad
        lda #0
        sta Bad
        sta Bad+1
        lda #<Buf
        sta Ptr
        lda #>Buf
        sta Ptr+1
        ldx #PAGES
        ldy #0
-       lda (Ptr),y
        sta Tmp
        lda Ptr+1
        eor #BufFlip
        sta Ptr+1
        lda (Ptr),y
        cmp Tmp
        beq +
        inc Bad
        bne +
        inc Bad+1
+       lda Ptr+1
        eor #BufFlip
        sta Ptr+1
        iny
        bne -
        inc Ptr+1
        dex
        bne -
        rts

; ---------------------------------------------------------------- CIA 2 timer

TimerStart
        lda #0
        sta CIA2_CRA
        sta CIA2_CRB
        lda #$ff
        sta CIA2_TA
        sta CIA2_TA+1
        sta CIA2_TB
        sta CIA2_TB+1
        lda #%01010001          ; B: count A's underflows, load, start
        sta CIA2_CRB
        lda #%00010001          ; A: count clock cycles, continuous, load, start
        sta CIA2_CRA
        rts

; Elapsed = cycles since TimerStart's last write, less the overhead TimerCalibrate measured
TimerStop
        lda #0
        sta CIA2_CRA            ; stops A, and so B
        lda CIA2_TA
        eor #$ff
        sta Elapsed
        lda CIA2_TA+1
        eor #$ff
        sta Elapsed+1
        lda CIA2_TB
        eor #$ff
        sta Elapsed+2           ; B counts in units of 65536: its low byte is bits 16-23
        lda Elapsed
        sec
        sbc Overhead
        sta Elapsed
        lda Elapsed+1
        sbc #0
        sta Elapsed+1
        lda Elapsed+2
        sbc #0
        sta Elapsed+2
        rts

TimerCalibrate
        lda #0
        sta Overhead
        jsr TimerStart
        jsr TimerStop
        lda Elapsed
        sta Overhead
        rts

; ---------------------------------------------------------------- report

!zone Report
Report  lda Row
        asl
        tax
        lda RowNames,x
        ldy RowNames+1,x
        jsr Print
        lda Row
        jsr SlotOf

        lda #0                  ; write: cycles, (polls)
        jsr Field
        lda #6
        jsr Polls1
        lda #3                  ; read
        jsr Field
        lda #9
        jsr Polls1
        lda #12                 ; no wait, and bad bytes
        jsr Field
        lda #' '
        jsr CHROUT
        ldx Slot
        lda Results+15,x
        pha
        lda Results+16,x
        tax
        pla
        jsr PrintDec16
        lda #<MsgBad
        ldy #>MsgBad
        jsr Print
        ldx Slot                ; the library's own copies: only if they failed
        lda Results+17,x
        ora Results+18,x
        beq +
        lda #<MsgPolled
        ldy #>MsgPolled
        jsr Print
        ldx Slot
        lda Results+17,x
        pha
        lda Results+18,x
        tax
        pla
        jsr PrintDec16
        lda #<MsgBadBang
        ldy #>MsgBadBang
        jsr Print
+       rts

; Four lines: each loop's cycles a byte and bad bytes, at 1 MHz | at 2 MHz
!zone ReportMargin
ReportMargin
        lda #<MsgMargin
        ldy #>MsgMargin
        jsr Print
        lda #0
        sta Loop
-       lda Loop
        jsr .one
        lda #' '
        jsr CHROUT
        lda #'|'
        jsr CHROUT
        lda Loop
        ora #4
        jsr .one
        lda #13
        jsr CHROUT
        inc Loop
        lda Loop
        cmp #4
        bne -
        rts
.one    sta Tmp                 ; Slot = MARGIN + A * 5
        asl
        asl
        adc Tmp
        adc #MARGIN
        sta Slot
        lda #0
        jsr Field
        lda #' '
        jsr CHROUT
        ldx Slot
        lda Results+3,x
        pha
        lda Results+4,x
        tax
        pla
        jmp PrintDec16

; A = offset in the slot of a 24-bit count of 8192 bytes: print it a byte, "ddd.d"
Field   jsr PerByte
        lda #' '
        jsr CHROUT
        jsr PrintFixed
        rts

Polls1  jsr PerByte
        lda #'('
        jsr CHROUT
        jsr PrintFixed
        lda #')'
        jmp CHROUT

; A = offset: Whole = count / 8192, Tenth = the remainder in tenths, rounded down
PerByte clc
        adc Slot
        tax
        lda Results,x
        sta N
        lda Results+1,x
        sta N+1
        lda Results+2,x
        sta N+2
        lda N+1                 ; Whole = N >> 13
        sta Whole
        lda N+2
        ldy #5
-       lsr
        ror Whole
        dey
        bne -
        sta Whole+1
        lda N+1                 ; R = N & $1fff; Tenth = R * 10 >> 13
        and #$1f
        sta R+1
        lda N
        sta R
        asl R                   ; R * 2
        rol R+1
        lda R
        sta N
        lda R+1
        sta N+1
        asl R                   ; R * 8
        rol R+1
        asl R
        rol R+1
        lda R
        clc
        adc N
        sta R
        lda R+1
        adc N+1                 ; < $14000 fits only with carry: bit 16 in C
        ror                     ; A = bits 9-16
        lsr                     ; bits 10-16
        lsr
        lsr
        lsr                     ; bits 13-16
        sta Tenth
        rts

PrintFixed
        lda Whole
        ldx Whole+1
        jsr PrintDec16
        lda #'.'
        jsr CHROUT
        lda Tenth
        ora #'0'
        jmp CHROUT

PrintDec8
        ldx #0
; A = low, X = high, in decimal without leading zeros
PrintDec16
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
        cpx #8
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

Print   sta Ptr
        sty Ptr+1
        ldy #0
-       lda (Ptr),y
        beq +
        jsr CHROUT
        iny
        bne -
+       rts

; ---------------------------------------------------------------- data

MsgTitle !pet 147, "vdcbench: 8192 bytes to/from vdc ram", 13, "vdc ram: ", 0
MsgKB    !pet "k", 13, 0
MsgNone  !pet "no vdc stash.", 13, 0
MsgWait  !pet "measuring. the screen goes blank, then", 13
         !pet "comes back for the last two setups:", 13
         !pet "watch it during the 2 mhz one.", 13, 0
MsgHead  !pet 147, "cia cycles a byte (failed polls a byte)", 13
         !pet " write     read      no wait", 13, 0
MsgBad   !pet " bad", 13, 0
MsgPolled !pet " library copy: ", 0
MsgBadBang !pet " bad!", 13, 0
MsgKey   !pet "press a key for the no-wait results.", 0
MsgMargin !pet 147, "no-wait writes, 8x1: cycles a byte and", 13
         !pet "bad bytes, at 1 mhz | at 2 mhz", 13, 0

; The setups: VDC display (see Display), 2 MHz, 40-column screen on
RowDisp  !byte 0, 1, 2, 3, 4, 0, 4, 4, 4
RowFast  !byte 0, 0, 0, 0, 0, 1, 1, 0, 1
RowScreen !byte 0, 0, 0, 0, 0, 0, 0, 1, 1
RowNames !word Name0, Name1, Name2, Name3, Name4, Name5, Name6, Name7, Name8
Name0    !pet "kernal 80x25, attributes", 13, 0
Name1    !pet "80x25, no attributes", 13, 0
Name2    !pet "80x1, attributes", 13, 0
Name3    !pet "80x1, no attributes", 13, 0
Name4    !pet "8x1, no attributes (library)", 13, 0
Name5    !pet "2 mhz, kernal 80x25, attributes", 13, 0
Name6    !pet "2 mhz, 8x1", 13, 0
Name7    !pet "8x1, 40-column screen on", 13, 0
Name8    !pet "2 mhz, 8x1, 40-column screen on", 13, 0

Row      !byte 0
Loop     !byte 0
LoopVec  !word 0
Pages    !byte 0
Slot     !byte 0
SaveSpr  !byte 0
SaveD011 !byte 0
Overhead !byte 0
Tmp      !word 0
Num      !word 0
Started  !byte 0
Elapsed  !byte 0, 0, 0
Polls    !byte 0, 0, 0
Bad      !word 0
N        !byte 0, 0, 0
R        !word 0
Whole    !word 0
Tenth    !byte 0
Results  !fill MARGIN + 8 * 5, 0
!if MARGIN + 8 * 5 > 256 { !error "Results must fit an 8-bit index" }
