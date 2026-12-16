; vdcstash_rle.inc: run-length-packed copies for lib/vdcstash.inc. ACME syntax.
;
; Include lib/vdcstash.inc first, then this file.
;
;   to_vdc_stash_rle    pack vs_len bytes from C64 memory at vs_dram into VDC RAM at vs_vdc.
;                       Returns vs_packed = bytes written to VDC RAM, header included.
;   from_vdc_stash_rle  unpack the stream at vs_vdc into C64 memory at vs_dram. vs_len is the
;                       most it may write. Returns vs_unpacked = bytes written to C64 memory and
;                       vs_packed = bytes read from VDC RAM, so a second stream stored right
;                       after the first starts at vs_vdc + vs_packed.
;
;   +to_vdc_stash_rle   dramStart, len, vdcStart
;   +from_vdc_stash_rle vdcStart, maxLen, dramStart
;
; Both return carry clear when done, and carry set, copying nothing, when there is no stash,
; the packed stream would run past the end of VDC RAM, or (unpacking) the stream holds more
; than vs_len bytes. They leave vs_dram, vs_vdc and vs_len as they were. Every call changes
; A, X and Y.
;
; Why: each byte through $D600/$D601 costs about 40 cycles, half of it waiting for the VDC.
; Packed data crosses the port in fewer bytes, and a run of up to 130 bytes comes back from
; two. Packing spends CPU time between writes, much of which the VDC would make the CPU wait
; anyway. Data with no runs grows by one byte in 128, plus the 2-byte header.
;
; The stream: a 2-byte unpacked length (low, high), then packets:
;   $00-$7F n   n+1 literal bytes follow (1-128)
;   $80-$FF n   the next byte, repeated n-$80+3 times (3-130)
;
; The range check needs the packed size before writing. When the worst case (vs_len + vs_len/128
; + 3) fits in VDC RAM from vs_vdc, it packs in one pass; otherwise it packs once without
; writing to find the size, and only writes if that fits.
;
; Unpacking checks the stored length against vs_len, not the data: a stream damaged in some
; other way unpacks to wrong bytes inside the vs_len limit. Keep a checksum, as the demo does,
; if that matters.

!ifndef VS_ADR { !error "include lib/vdcstash.inc before lib/vdcstash_rle.inc" }

!macro to_vdc_stash_rle .dram, .len, .vdc {
        lda #<.dram
        sta vs_dram
        lda #>.dram
        sta vs_dram+1
        lda #<.len
        sta vs_len
        lda #>.len
        sta vs_len+1
        lda #<.vdc
        sta vs_vdc
        lda #>.vdc
        sta vs_vdc+1
        jsr to_vdc_stash_rle
}

!macro from_vdc_stash_rle .vdc, .len, .dram {
        lda #<.vdc
        sta vs_vdc
        lda #>.vdc
        sta vs_vdc+1
        lda #<.len
        sta vs_len
        lda #>.len
        sta vs_len+1
        lda #<.dram
        sta vs_dram
        lda #>.dram
        sta vs_dram+1
        jsr from_vdc_stash_rle
}

; rle_n = min(A, rle_rem); A = rle_n. Only a damaged stream needs it.
!macro rle_clamp {
        ldx rle_rem+1
        bne .ok
        cmp rle_rem
        bcc .ok
        lda rle_rem
.ok     sta rle_n
}

; vs_packed += A; vs_ptr += rle_n; rle_rem -= rle_n
!macro rle_advance {
        clc
        adc vs_packed
        sta vs_packed
        bcc .p
        inc vs_packed+1
.p      lda vs_ptr
        clc
        adc rle_n
        sta vs_ptr
        bcc .q
        inc vs_ptr+1
.q      lda rle_rem
        sec
        sbc rle_n
        sta rle_rem
        bcs .r
        dec rle_rem+1
.r
}

; ------------------------------------------------------------------------------ public

!zone to_vdc_stash_rle
to_vdc_stash_rle
        lda vs_len
        sta rle_save
        lda vs_len+1
        sta rle_save+1

        lda vs_len              ; worst case = vs_len + vs_len/128 + 3
        asl
        lda vs_len+1
        rol
        sta rle_size            ; low 8 bits of vs_len >> 7
        lda #0
        rol
        sta rle_size+1
        lda rle_size
        clc
        adc #3
        sta rle_size
        bcc +
        inc rle_size+1
+       lda rle_size
        clc
        adc vs_len
        sta vs_len
        lda rle_size+1
        adc vs_len+1
        sta vs_len+1
        bcs .dry                ; past 64 KB: size it exactly
        jsr vs_prepare          ; worst case fits? then it seeks to vs_vdc
        jsr rle_restore_len     ; keeps carry
        bcc .write

.dry    jsr vdc_stash_size_kb   ; no stash: refuse before spending a pass on it
        beq .bad
        lda #$80
        sta rle_dry
        jsr rle_restore_len
        jsr rle_encode          ; vs_packed = packed size, without the header
        lda vs_packed
        clc
        adc #2
        sta vs_len
        lda vs_packed+1
        adc #0
        sta vs_len+1
        bcs .bad
        jsr vs_prepare
        jsr rle_restore_len
        bcs .out

.write  lda #0
        sta rle_dry
        lda vs_len
        jsr vs_put
        lda vs_len+1
        jsr vs_put
        jsr rle_encode
        lda vs_packed
        clc
        adc #2
        sta vs_packed
        bcc +
        inc vs_packed+1
+       clc
        rts
.bad    jsr rle_restore_len
        sec
.out    rts

!zone from_vdc_stash_rle
from_vdc_stash_rle
        lda vs_len
        sta rle_save
        lda vs_len+1
        sta rle_save+1
        lda #2                  ; the header has to be inside VDC RAM
        sta vs_len
        lda #0
        sta vs_len+1
        jsr vs_prepare          ; seeks to vs_vdc and points vs_ptr at vs_dram
        jsr rle_restore_len
        bcc +
        rts
+       jsr vs_take
        sta rle_rem
        jsr vs_take
        sta rle_rem+1
        lda vs_len              ; refuse a stream longer than vs_len
        cmp rle_rem
        lda vs_len+1
        sbc rle_rem+1
        bcs .fits
        sec
        rts
.fits   lda rle_rem
        sta vs_unpacked
        lda rle_rem+1
        sta vs_unpacked+1
        lda #2
        sta vs_packed
        lda #0
        sta vs_packed+1

.next   lda rle_rem
        ora rle_rem+1
        bne +
        clc
        rts
+
-       bit VS_ADR              ; packet header
        bpl -
        lda VS_DATA
        bmi .run

        clc                     ; literal: n+1 bytes
        adc #1
        +rle_clamp
        tax
        ldy #0
-       bit VS_ADR
        bpl -
        lda VS_DATA
        sta (vs_ptr),y
        iny
        dex
        bne -
        ldx rle_n               ; read n+1 bytes
        inx
        txa
        +rle_advance
        jmp .next

.run    and #$7f                ; run: n-$80+3 bytes
        clc
        adc #3
        +rle_clamp
-       bit VS_ADR
        bpl -
        lda VS_DATA
        ldy rle_n               ; fill backwards: 11 cycles a byte
-       dey
        sta (vs_ptr),y
        bne -
        lda #2                  ; read 2 bytes
        +rle_advance
        jmp .next

; ------------------------------------------------------------------------------ internal

; vs_len = rle_save; keeps carry
rle_restore_len
        lda rle_save
        sta vs_len
        lda rle_save+1
        sta vs_len+1
        rts

; Pack vs_len bytes from vs_dram to R31 (already selected), or, with rle_dry bit 7 set, only
; count them. vs_packed = bytes of packets.
;
; Each packet: rle_lim = min(bytes left, 130). The run at the pointer, if 3 or more, is a run
; packet. Otherwise literals run until the first run of 3 (one that ends inside rle_lim, so it
; starts by 127), or 128 bytes, or the end.
!zone rle_encode
rle_encode
        lda vs_dram
        sta vs_ptr
        lda vs_dram+1
        sta vs_ptr+1
        lda vs_len
        sta rle_rem
        lda vs_len+1
        sta rle_rem+1
        lda #0
        sta vs_packed
        sta vs_packed+1

.next   lda rle_rem+1
        bne .most
        lda rle_rem
        bne +
        rts                     ; nothing left
+       cmp #130
        bcc +
.most   lda #130
+       sta rle_lim

        ldy #0                  ; the run at the pointer: 16 cycles a byte
        lda (vs_ptr),y
        sta rle_byte
.run    iny
        cpy rle_lim
        beq +
        cmp (vs_ptr),y
        beq .run
+       cpy #3
        bcc .lit
        sty rle_n
        bit rle_dry
        bmi .count2
        tya                     ; carry is set: header = n + $80 - 3
        adc #$80-3-1
-       bit VS_ADR
        bpl -
        sta VS_DATA
        lda rle_byte
-       bit VS_ADR
        bpl -
        sta VS_DATA
.count2 lda #2
        +rle_advance
        jmp .next

.lit    ldy #0                  ; A = the previous byte, X = equal neighbours in a row
        ldx #0
.scan   iny
        cpy rle_lim
        beq .end
        cmp (vs_ptr),y
        bne .diff
        inx
        cpx #2
        bne .scan
        dey                     ; a run of 3 ends at Y: the literals end where it starts
        dey
        bne .emit               ; always: Y was at least 3
.diff   lda (vs_ptr),y
        ldx #0
        beq .scan
.end    cpy #129                ; no run: up to 128 literals
        bcc .emit
        ldy #128
.emit   sty rle_n
        bit rle_dry
        bmi .countn
        dey
        tya
-       bit VS_ADR
        bpl -
        sta VS_DATA
        ldy #0
.copy   lda (vs_ptr),y
-       bit VS_ADR
        bpl -
        sta VS_DATA
        iny
        cpy rle_n
        bne .copy
.countn ldx rle_n
        inx
        txa
        +rle_advance
        jmp .next

; ------------------------------------------------------------------------------ variables

vs_packed       !word 0         ; bytes in VDC RAM, header included
vs_unpacked     !word 0         ; bytes unpacked into C64 memory
rle_save        !word 0
rle_size        !word 0
rle_rem         !word 0
rle_n           !byte 0
rle_lim         !byte 0
rle_byte        !byte 0
rle_dry         !byte 0
