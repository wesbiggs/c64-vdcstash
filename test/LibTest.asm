; LibTest: checks lib/vdcstash.inc's copies and range checks. Run on a C128 in C64 mode; it
; prints PASS or the number of the first failing check.
;
; Build, from the repository root:
;   acme -f cbm -o build/LibTest.prg test/LibTest.asm
;
; It overwrites VDC RAM, so a stash left by the demo is gone afterwards.

!cpu 6502

CHROUT  = $ffd2
Src     = $4000             ; test pattern
Dst     = $5000             ; copied back here
Ptr     = $fd

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

        jmp Main

!source "lib/vdcstash.inc"

!macro fail_if_cs {
        bcc .ok
        jmp Fail
.ok
}
!macro fail_if_cc {
        bcs .ok
        jmp Fail
.ok
}

!macro check .n {
        lda #.n
        sta CheckNo
}

!zone Main
Main    lda #0
        sta CheckNo
        jsr vdc_stash_size_kb
        sta Kb
        bne +
        lda #<MsgNone
        ldy #>MsgNone
        jmp Print
+
        ldx #0                  ; a pattern with no repeat at a page or small offset
-       txa
        eor #$5a
        sta Src,x
        txa
        asl
        adc #$13
        sta Src+$100,x
        txa
        eor #$a5
        sta Src+$200,x
        inx
        bne -

        ; round trips of awkward lengths at awkward VDC addresses
        +check 1
        lda #<1
        ldx #>1
        ldy #$37
        jsr RoundTrip
        +fail_if_cs
        +check 2
        lda #<255
        ldx #>255
        ldy #$01
        jsr RoundTrip
        +fail_if_cs
        +check 3
        lda #<256
        ldx #>256
        ldy #$7f
        jsr RoundTrip
        +fail_if_cs
        +check 4
        lda #<257
        ldx #>257
        ldy #$fe
        jsr RoundTrip
        +fail_if_cs
        +check 5
        lda #<700
        ldx #>700
        ldy #$c3
        jsr RoundTrip
        +fail_if_cs

        ; a zero length succeeds and copies nothing
        +check 6
        +to_vdc_stash Src, 0, $0000
        +fail_if_cs

        ; the last byte of VDC RAM is reachable; one more is refused, and copies nothing
        +check 7
        jsr EndPage             ; vs_vdc = last page, $3f00 or $ff00
        lda #<Src
        sta vs_dram
        lda #>Src
        sta vs_dram+1
        lda #0
        sta vs_len
        lda #1
        sta vs_len+1
        jsr to_vdc_stash        ; ends exactly at the end of VDC RAM
        +fail_if_cs
        +check 8
        inc vs_len
        jsr to_vdc_stash
        +fail_if_cc
        +check 9
        jsr from_vdc_stash      ; refused in the other direction too
        +fail_if_cc
        +check 10
        lda #$ee
        sta Dst
        lda #0
        sta vs_len
        lda #<Dst
        sta vs_dram
        lda #>Dst
        sta vs_dram+1
        jsr from_vdc_stash      ; $100 bytes back from the last page: the first is Src's
        +fail_if_cs
        lda Dst
        cmp Src
        beq +
        jmp Fail
+

        ; a start past the end is refused even for a short copy
        +check 11
        lda Kb
        cmp #64
        beq +                   ; on 64 KB every 16-bit start address is inside
        +to_vdc_stash Src, 1, $4000
        +fail_if_cc
+
        ; fast blanks the screen and sets 2 MHz; slow puts both back, and a copy works between
        +check 12
        lda $d011
        and #$7f
        sta D011
        jsr vdc_stash_fast
        lda $d030
        and #$01
        beq .bad12
        lda $d011
        and #$10
        bne .bad12
        jsr vdc_stash_fast      ; a second call changes nothing
        lda #1
        ldx #0
        ldy #$12
        jsr RoundTrip
        +fail_if_cs
        +check 13
        jsr vdc_stash_slow
        lda $d030
        and #$01
        bne .bad12
        lda $d011
        and #$7f
        cmp D011
        bne .bad12
        jsr vdc_stash_slow      ; and so does a second slow
        lda $d030
        and #$01
        beq +
.bad12  jmp Fail
+
        lda #<MsgPass
        ldy #>MsgPass
        jmp Print

Fail    lda #<MsgFail
        ldy #>MsgFail
        jsr Print
        lda CheckNo
        jsr PrintByte
        lda #13
        jmp CHROUT

!zone RoundTrip
; A/X = length, Y = VDC address high byte (low byte $11). Copies Src there and back into a
; cleared Dst, and compares. Carry set on any failure.
RoundTrip
        sta vs_len
        stx vs_len+1
        sty vs_vdc+1
        lda #$11
        sta vs_vdc
        lda Kb
        cmp #64
        beq +
        lda vs_vdc+1            ; keep a 16 KB copy inside $0000-$3fff
        and #$3c
        sta vs_vdc+1
+       lda #<Src
        sta vs_dram
        lda #>Src
        sta vs_dram+1
        jsr to_vdc_stash
        bcs .rts

        ldx #0                  ; clear Dst, and one page past the length to catch an overrun
        lda #0
-       sta Dst,x
        sta Dst+$100,x
        sta Dst+$200,x
        sta Dst+$300,x
        inx
        bne -
        lda #<Dst
        sta vs_dram
        lda #>Dst
        sta vs_dram+1
        jsr from_vdc_stash
        bcs .rts

        lda #<Src               ; compare vs_len bytes, then check the byte after is still 0
        sta Ptr
        lda #>Src
        sta Ptr+1
        lda vs_len
        sta Count
        lda vs_len+1
        sta Count+1
        ldy #0
-       lda Count
        ora Count+1
        beq ++
        lda (Ptr),y
        sta Tmp
        lda Ptr+1
        clc
        adc #>(Dst-Src)
        sta Ptr+1
        lda (Ptr),y
        tax
        lda Ptr+1
        sec
        sbc #>(Dst-Src)
        sta Ptr+1
        cpx Tmp
        bne .bad
        iny
        bne +
        inc Ptr+1
+       lda Count
        bne +
        dec Count+1
+       dec Count
        jmp -
++      lda Ptr+1
        clc
        adc #>(Dst-Src)
        sta Ptr+1
        lda (Ptr),y
        bne .bad
        clc
.rts    rts
.bad    sec
        rts

EndPage lda #0
        sta vs_vdc
        lda Kb
        cmp #64
        lda #$3f
        bcc +
        lda #$ff
+       sta vs_vdc+1
        rts

Print   sta Ptr
        sty Ptr+1
        ldy #0
-       lda (Ptr),y
        beq +
        jsr CHROUT
        iny
        bne -
+       rts

PrintByte
        ldx #'0'-1
-       inx
        sec
        sbc #10
        bcs -
        adc #10+'0'
        pha
        txa
        cmp #'0'
        beq +
        jsr CHROUT
+       pla
        jmp CHROUT

MsgNone !pet "no vdc stash.", 13, 0
MsgPass !pet "libtest: pass", 13, 0
MsgFail !pet "libtest: fail at check ", 0

Kb      !byte 0
CheckNo !byte 0
Tmp     !byte 0
D011    !byte 0
Count   !word 0
