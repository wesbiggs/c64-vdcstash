; RLETest: checks lib/vdcstash_rle.inc. Run on a C128 in C64 mode; it prints PASS or the number
; of the first failing check.
;
; Build, from the repository root:
;   acme -f cbm -o build/RLETest.prg test/RLETest.asm
;
; It overwrites VDC RAM, so a stash left by the demo is gone afterwards.

!cpu 6502

CHROUT  = $ffd2
Src     = $2000             ; test data, up to 16300 bytes
Dst     = $6000             ; unpacked here, up to 16301 bytes (below the BASIC ROM)
P1      = $fd
P2      = $22               ; a BASIC scratch pointer, free while this runs
BIG     = 16300             ; worst case 16430: never fits in front of the last 16 KB's end

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

        jmp Main

!source "lib/vdcstash.inc"
!source "lib/vdcstash_rle.inc"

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
!macro ret_if_cs {
        bcc .ok
        rts
.ok
}
!macro check .n {
        lda #.n
        sta CheckNo
}
; A round trip of .len bytes from Src + .off to VDC .vdc (offset from VdcBase)
!macro trip .off, .len, .vdc {
        lda #<(Src + .off)
        sta TSrc
        lda #>(Src + .off)
        sta TSrc+1
        lda #<.len
        sta TLen
        lda #>.len
        sta TLen+1
        lda #<.vdc
        clc
        adc VdcBase
        sta TVdc
        lda #>.vdc
        adc VdcBase+1
        sta TVdc+1
        jsr RoundTrip
        +fail_if_cs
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
+       lda #0                  ; VdcBase: the last 16 KB of VDC RAM, $0000 or $c000
        sta VdcBase
        lda Kb
        cmp #64
        lda #0
        bcc +
        lda #$c0
+       sta VdcBase+1

        jsr MakePattern         ; PatLen bytes of runs and literals of awkward lengths

        +check 1                ; the whole pattern
        lda PatLen
        sta TLen
        lda PatLen+1
        sta TLen+1
        lda #<Src
        sta TSrc
        lda #>Src
        sta TSrc+1
        lda #$23
        sta TVdc
        lda VdcBase+1
        ora #$01
        sta TVdc+1
        jsr RoundTrip
        +fail_if_cs

        +check 2                ; short pieces: inside a run, at its edges, in literals
        +trip 0, 1, $0000
        +check 3
        +trip 0, 2, $00ff
        +check 4
        +trip 3, 3, $0100
        +check 5
        +trip 3, 2, $1001
        +check 6
        +trip 13, 130, $2000
        +check 7
        +trip 13, 131, $2345
        +check 8
        +trip 1040, 300, $3000
        +check 9
        +trip 10, 700, $3800

        +check 10               ; nothing: a 2-byte header
        +trip 0, 0, $0000
        lda vs_packed
        cmp #2
        bne +
        lda vs_packed+1
        beq ++
+       jmp Fail
++
        ; refused when the stream holds more than vs_len, and nothing is written
        +check 11
        +trip 0, 300, $0000     ; leaves vs_vdc on the stream and vs_dram at Dst
        lda #$5a
        sta Dst
        lda #<299
        sta vs_len
        lda #>299
        sta vs_len+1
        jsr from_vdc_stash_rle
        +fail_if_cc
        lda Dst
        cmp #$5a
        beq +
        jmp Fail
+
        ; a header that does not fit before the end of VDC RAM is refused
        +check 12
        lda #$ff
        sta vs_vdc
        lda VdcBase+1
        ora #$3f
        sta vs_vdc+1
        jsr from_vdc_stash_rle
        +fail_if_cc

        ; data that does not fit even packed is refused, and VDC RAM is left alone
        +check 13
        +to_vdc_stash Src+524, 256, $0000       ; a marker page, the last of VDC RAM
        lda VdcBase+1
        ora #$3f
        sta vs_vdc+1
        jsr to_vdc_stash
        +fail_if_cs
        lda #<(Src+1042)        ; 300 bytes of literals: 305 packed
        sta vs_dram
        lda #>(Src+1042)
        sta vs_dram+1
        lda #<300
        sta vs_len
        lda #>300
        sta vs_len+1
        jsr to_vdc_stash_rle
        +fail_if_cc
        +check 14
        lda #<Dst               ; the marker page is still there
        sta vs_dram
        lda #>Dst
        sta vs_dram+1
        lda #0
        sta vs_len
        lda #1
        sta vs_len+1
        jsr from_vdc_stash
        +fail_if_cs
        lda #<(Src+524)
        ldy #>(Src+524)
        ldx #1
        jsr SameAsDst
        +fail_if_cs

        ; two streams back to back: the second starts at vs_vdc + vs_packed
        +check 15
        jsr TwoStreams
        +fail_if_cs

        ; big and mostly empty: the worst case never fits, so it sizes first, then fits
        +check 16
        jsr MakeBig
        +trip 0, BIG, $0000
        lda vs_packed+1         ; 16300 bytes of a few runs pack to well under 512
        cmp #2
        bcc +
        jmp Fail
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

; ---------------------------------------------------------------- round trip

; TSrc, TLen, TVdc: pack, then unpack into Dst, which holds the complement of the data and a
; marker after it. Checks the data, the marker, vs_unpacked and vs_packed. Carry set on failure.
!zone RoundTrip
RoundTrip
        jsr PrimeDst
        lda TSrc
        sta vs_dram
        lda TSrc+1
        sta vs_dram+1
        lda TLen
        sta vs_len
        lda TLen+1
        sta vs_len+1
        lda TVdc
        sta vs_vdc
        lda TVdc+1
        sta vs_vdc+1
        jsr to_vdc_stash_rle
        bcs .rts
        lda vs_packed
        sta Packed
        lda vs_packed+1
        sta Packed+1
        lda #0
        sta vs_packed
        sta vs_packed+1
        lda #<Dst
        sta vs_dram
        lda #>Dst
        sta vs_dram+1
        jsr from_vdc_stash_rle
        bcs .rts
        lda vs_unpacked
        cmp TLen
        bne .bad
        lda vs_unpacked+1
        cmp TLen+1
        bne .bad
        lda vs_packed
        cmp Packed
        bne .bad
        lda vs_packed+1
        cmp Packed+1
        bne .bad
        lda TSrc
        ldy TSrc+1
        ldx #0
        jsr SameAsDst
        bcs .rts
        lda (P2),y              ; SameAsDst leaves P2 + Y at Dst + TLen: the marker
        cmp #$ee
        bne .bad
        clc
.rts    rts
.bad    sec
        rts

; Dst = the complement of TLen bytes at TSrc, then $ee
!zone PrimeDst
PrimeDst
        jsr Pointers
        jsr CountLen
-       lda Count
        ora Count+1
        beq +
        lda (P1),y
        eor #$ff
        sta (P2),y
        jsr Step
        jmp -
+       lda #$ee
        sta (P2),y
        rts

; A/Y = start: carry clear if TLen bytes there (X = 0), or 256 bytes (X = 1), match Dst
!zone SameAsDst
SameAsDst
        sta TSrc
        sty TSrc+1
        jsr Pointers
        jsr CountLen
        cpx #1
        bne +
        lda #0
        sta Count
        lda #1
        sta Count+1
+
-       lda Count
        ora Count+1
        beq +
        lda (P1),y
        cmp (P2),y
        bne .bad
        jsr Step
        jmp -
+       clc
        rts
.bad    sec
        rts

Pointers
        lda TSrc
        sta P1
        lda TSrc+1
        sta P1+1
        lda #<Dst
        sta P2
        lda #>Dst
        sta P2+1
        ldy #0
        rts

CountLen
        lda TLen
        sta Count
        lda TLen+1
        sta Count+1
        rts

; Y += 1, carrying into both pointers; Count -= 1
Step    iny
        bne +
        inc P1+1
        inc P2+1
+       lda Count
        bne +
        dec Count+1
+       dec Count
        rts

; ---------------------------------------------------------------- two streams

!zone TwoStreams
TwoStreams
        lda VdcBase             ; stream A: 500 bytes at VdcBase + $0500
        sta vs_vdc
        lda VdcBase+1
        ora #$05
        sta vs_vdc+1
        lda #<(Src+100)
        sta vs_dram
        lda #>(Src+100)
        sta vs_dram+1
        lda #<500
        sta vs_len
        lda #>500
        sta vs_len+1
        jsr to_vdc_stash_rle
        +ret_if_cs
        jsr NextStream          ; stream B: 333 bytes right after it
        lda #<(Src+900)
        sta vs_dram
        lda #>(Src+900)
        sta vs_dram+1
        lda #<333
        sta vs_len
        lda #>333
        sta vs_len+1
        jsr to_vdc_stash_rle
        +ret_if_cs

        lda #<(Src+900)         ; B back first, from its own address
        sta TSrc
        lda #>(Src+900)
        sta TSrc+1
        lda #<333
        sta TLen
        lda #>333
        sta TLen+1
        jsr PrimeDst
        lda #<Dst
        sta vs_dram
        lda #>Dst
        sta vs_dram+1
        jsr from_vdc_stash_rle
        +ret_if_cs
        lda #<(Src+900)
        ldy #>(Src+900)
        ldx #0
        jsr SameAsDst
        +ret_if_cs

        lda VdcBase             ; then A, and B again from where A's read ended
        sta vs_vdc
        lda VdcBase+1
        ora #$05
        sta vs_vdc+1
        lda #<500
        sta vs_len
        lda #>500
        sta vs_len+1
        jsr from_vdc_stash_rle
        +ret_if_cs
        lda #<(Src+100)
        sta TSrc
        lda #>(Src+100)
        sta TSrc+1
        lda #<500
        sta TLen
        lda #>500
        sta TLen+1
        lda #<(Src+100)
        ldy #>(Src+100)
        ldx #0
        jsr SameAsDst
        +ret_if_cs
        jsr NextStream
        lda #<(Src+900)
        sta TSrc
        lda #>(Src+900)
        sta TSrc+1
        lda #<333
        sta TLen
        lda #>333
        sta TLen+1
        jsr PrimeDst
        lda #<333
        sta vs_len
        lda #>333
        sta vs_len+1
        jsr from_vdc_stash_rle
        +ret_if_cs
        lda #<(Src+900)
        ldy #>(Src+900)
        ldx #0
        jmp SameAsDst

; vs_vdc += vs_packed
NextStream
        lda vs_vdc
        clc
        adc vs_packed
        sta vs_vdc
        lda vs_vdc+1
        adc vs_packed+1
        sta vs_vdc+1
        rts

; ---------------------------------------------------------------- test data

; Src: the segments of SegTable, each a run (a new value each time) or pseudo-random literals
!zone MakePattern
MakePattern
        lda #<Src
        sta P1
        lda #>Src
        sta P1+1
        lda #0
        sta PatLen
        sta PatLen+1
        sta Seg
        lda #$40
        sta RunVal
        lda #$a7
        sta Rand
.seg    ldx Seg
        lda SegTable,x
        bmi .done
        sta Kind
        lda SegTable+1,x
        sta Count
        lda SegTable+2,x
        sta Count+1
        lda RunVal
        clc
        adc #$11
        sta RunVal
        ldy #0
-       lda Count
        ora Count+1
        beq .next
        lda RunVal
        ldx Kind
        beq +
        lda Rand                ; an 8-bit LFSR
        asl
        bcc ++
        eor #$1d
++      sta Rand
+       sta (P1),y
        inc P1
        bne +
        inc P1+1
+       inc PatLen
        bne +
        inc PatLen+1
+       lda Count
        bne +
        dec Count+1
+       dec Count
        jmp -
.next   lda Seg
        clc
        adc #3
        sta Seg
        bne .seg
.done   rts

; kind (0 run, 1 literals), length
SegTable
        !byte 0, <1, >1,     0, <2, >2,     0, <3, >3,     1, <1, >1
        !byte 0, <4, >4,     1, <2, >2,     0, <127, >127, 0, <128, >128
        !byte 1, <127, >127, 0, <129, >129, 1, <128, >128, 0, <130, >130
        !byte 1, <129, >129, 0, <131, >131, 1, <300, >300, 0, <260, >260
        !byte 0, <2, >2,     1, <3, >3,     0, <3, >3,     1, <255, >255
        !byte 0, <1, >1,     0, <5, >5,     1, <1, >1
        !byte $ff

; Src: BIG bytes of zeros with a few marks
MakeBig lda #<Src
        sta P1
        lda #>Src
        sta P1+1
        ldx #(>BIG)+1
        lda #0
        tay
-       sta (P1),y
        iny
        bne -
        inc P1+1
        dex
        bne -
        lda #$81
        sta Src+1
        sta Src+5000
        sta Src+BIG-1
        rts

; ---------------------------------------------------------------- output

Print   sta P1
        sty P1+1
        ldy #0
-       lda (P1),y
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
MsgPass !pet "rletest: pass", 13, 0
MsgFail !pet "rletest: fail at check ", 0

Kb      !byte 0
CheckNo !byte 0
VdcBase !word 0
PatLen  !word 0
TSrc    !word 0
TLen    !word 0
TVdc    !word 0
Packed  !word 0
Count   !word 0
Seg     !byte 0
Kind    !byte 0
RunVal  !byte 0
Rand    !byte 0
