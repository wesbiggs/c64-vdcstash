; vdcstash.inc: use a C128's 8563 VDC RAM as a stash from C64 mode. ACME syntax.
;
; Calls, all with JSR (or the macros of the same name, for constant arguments):
;
;   vdc_stash_size_kb   -> A = 16 or 64 (Z clear), or 0 (Z set) if there is no stash: not a C128,
;                          or no VDC answers, or the VDC never reports ready. The first call
;                          detects and sets up the VDC.
;   to_vdc_stash        copy vs_len bytes from C64 memory at vs_dram to VDC RAM at vs_vdc
;   from_vdc_stash      copy vs_len bytes from VDC RAM at vs_vdc to C64 memory at vs_dram
;   swap_vdc_stash      exchange vs_len bytes of C64 memory at vs_dram with VDC RAM at vs_vdc
;   vdc_stash_init      detect and set up again (vdc_stash_size_kb does this once by itself)
;   vdc_stash_fast      2 MHz, with the 40-column screen blanked, until vdc_stash_slow: copies
;                       in between take half the time. Does nothing without a stash.
;   vdc_stash_slow      back to 1 MHz and the screen as it was
;
;   +to_vdc_stash   dramStart, len, vdcStart
;   +from_vdc_stash vdcStart, len, dramStart
;   +swap_vdc_stash dramStart, len, vdcStart
;
; The copies and the swap return carry clear when done, and carry set, copying nothing, when there is no
; stash or vdcStart + len runs past the end of VDC RAM. They leave vs_dram, vs_vdc and vs_len as
; they were. Every call changes A, X and Y.
;
; Before including, VDCSTASH_ZP may name two free zero-page bytes (default $fb/$fc), and
; VDCSTASH_KEEP_DISPLAY (any value) keeps the KERNAL's 80x25 display instead of the small one.
;
; Speed: the copy loops take 20 cycles a byte (21 reading) when the VDC is always ready. With the
; KERNAL's 80x25 display, attributes on, a real C128 takes about 43: the VDC is busy fetching the
; display, and the CPU waits for its ready bit. So the library shrinks the display to 8x1 with no
; attributes, and then a real C128 copies at the loops' own 20 and 21 (source/VDCBench.asm).
;
; The library owns the VDC: it loads the C128 KERNAL's register table, then shows only one row of
; 8 characters, so an 80-column display set up before GO64 is gone. An interrupt handler that also uses the VDC must
; not run during a call: $D600 holds the selected register between the two halves of an access.
;
; On a C64, $D600 is a SID mirror. Nothing here touches it until $D030 shows a C128's VIC-IIe.

!ifndef VDCSTASH_ZP { VDCSTASH_ZP = $fb }

vs_ptr          = VDCSTASH_ZP
VS_ADR          = $d600
VS_DATA         = $d601

!macro to_vdc_stash .dram, .len, .vdc {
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
        jsr to_vdc_stash
}

!macro from_vdc_stash .vdc, .len, .dram {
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
        jsr from_vdc_stash
}

!macro swap_vdc_stash .dram, .len, .vdc {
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
        jsr swap_vdc_stash
}

; ------------------------------------------------------------------------------ public

!zone vdc_stash_size_kb
vdc_stash_size_kb
        lda vs_kb
        bpl +                   ; $80 until the first detection
        jsr vdc_stash_init
+       lda vs_kb
        rts

!zone vdc_stash_init
vdc_stash_init
        lda #0
        sta vs_kb
        lda $d030               ; C128 VIC-IIe: bits 0-1 are real (reads $fc at 1 MHz); a C64 reads $ff
        cmp #$ff
        beq .done
        jsr vs_ready_wait       ; a VDC that never sets its ready bit would hang every access
        bcs .done
        lda #18
        sta VS_ADR
        jsr vs_ready_wait       ; and it has to answer a register select, too
        bcs .done
        lda #$12                ; a VDC holds what is written to its update address
        ldy #$34
        jsr vs_seek
        ldx #18
        jsr vs_get
        cmp #$12
        bne .done
        ldx #19
        jsr vs_get
        cmp #$34
        bne .done

        jsr vs_init_regs
        jsr vs_mode64
        ldx #17                 ; address 0 and each of address bits 0-15
        jsr vs_probe
        bcs +
        lda #64
        sta vs_kb
        bne .done
+       jsr vs_mode16
        ldx #15                 ; address 0 and each of address bits 0-13
        jsr vs_probe
        bcs .done
        lda #16
        sta vs_kb
.done   lda vs_kb
        rts

!zone to_vdc_stash
to_vdc_stash
        jsr vs_prepare
        bcs .out
        ldy #0
        ldx vs_len+1
        beq .tail
.page   lda (vs_ptr),y
-       bit VS_ADR
        bpl -
        sta VS_DATA
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
.tail   cpy vs_len
        beq .ok
--      lda (vs_ptr),y
-       bit VS_ADR
        bpl -
        sta VS_DATA
        iny
        cpy vs_len
        bne --
        !if (>.page != >*) | (>.tail != >*) { !warn "vdcstash: a copy loop crosses a page: 1 cycle more a byte" }
.ok     clc
.out    rts

!zone from_vdc_stash
from_vdc_stash
        jsr vs_prepare
        bcs .out
        ldy #0
        ldx vs_len+1
        beq .tail
.page
-       bit VS_ADR
        bpl -
        lda VS_DATA
        sta (vs_ptr),y
        iny
        bne .page
        inc vs_ptr+1
        dex
        bne .page
.tail   cpy vs_len
        beq .ok
--
-       bit VS_ADR
        bpl -
        lda VS_DATA
        sta (vs_ptr),y
        iny
        cpy vs_len
        bne --
        !if (>.page != >*) | (>.tail != >*) { !warn "vdcstash: a copy loop crosses a page: 1 cycle more a byte" }
.ok     clc
.out    rts

; Exchange vs_len bytes of C64 memory at vs_dram with VDC RAM at vs_vdc, in place: afterwards each
; holds what the other held. Same results and range check as the copies.
;
; The VDC's update address moves on after every read and every write, so each byte is: read the
; VDC's byte (into X), move the address back, write the C64 byte there, store X in C64 memory.
; vs_ptr is set back by vs_vdc's low byte, so Y is always the low byte of the VDC address, and
; moving back is writing Y to R19. After the last byte of a VDC page the read has moved R18 on
; too, so there it seeks in full. About 77 cycles a byte: 0.8 s for 20 KB at 2 MHz.
!zone swap_vdc_stash
swap_vdc_stash
        jsr vs_prepare
        bcs .out
        lda vs_ptr              ; vs_ptr + Y = vs_dram while Y = the VDC address's low byte
        sec
        sbc vs_vdc
        sta vs_ptr
        bcs +
        dec vs_ptr+1
+       lda vs_vdc+1
        sta vs_cur              ; the VDC address's high byte
        lda vs_len
        sta vs_left
        lda vs_len+1
        sta vs_left+1
        ora vs_left
        beq .ok
        ldy vs_vdc
.loop
-       bit VS_ADR
        bpl -
        ldx VS_DATA             ; the VDC's byte; its address moves on
        cpy #$ff
        beq .both
        lda #19                 ; back: the low byte only
        sta VS_ADR
-       bit VS_ADR
        bpl -
        sty VS_DATA
        lda #31
        sta VS_ADR
.put    lda (vs_ptr),y          ; the C64 byte to the VDC...
-       bit VS_ADR
        bpl -
        sta VS_DATA
        txa                     ; ...and the VDC's to C64 memory
        sta (vs_ptr),y
        iny
        bne +
        inc vs_ptr+1
        inc vs_cur
+       lda vs_left
        bne +
        dec vs_left+1
+       dec vs_left
        bne .loop
        lda vs_left+1
        bne .loop
.ok     clc
.out    rts
.both   sty .lo                 ; R18 moved on as well: seek in full
        lda vs_cur
        jsr vs_seek             ; A = high, Y = low; keeps X, leaves R31 selected
        ldy .lo
        jmp .put
.lo     !byte 0

; 2 MHz ($D030 bit 0) with the 40-column screen blanked ($D011 bit 4), for one or more copies.
; At 2 MHz the VIC-IIe fetches no display and the screen shows garbage, so it is blanked; with it
; on, copies are just as fast but the garbage shows. A program that wants the screen on stays at
; 1 MHz and does not call this. Both switch in the bottom border, so no garbage frame shows; each
; can wait for up to one frame. Interrupts may stay on: the CIAs, and so the KERNAL's jiffy clock,
; still run at 1 MHz.
!zone vdc_stash_fast
vdc_stash_fast
        lda vs_fast
        bne .out                ; already fast: keep the $D011 saved the first time
        jsr vdc_stash_size_kb
        beq .out                ; no C128 (or no VDC): leave the machine alone
        jsr vs_border_wait
        lda $d011
        and #$7f                ; bit 7 would set the raster compare
        sta vs_d011
        and #$ef                ; blank
        sta $d011
        lda $d030
        ora #$01
        sta $d030
        inc vs_fast
.out    rts

!zone vdc_stash_slow
vdc_stash_slow
        lda vs_fast
        beq .out
        lda $d030
        and #$fe
        sta $d030
        jsr vs_border_wait
        lda vs_d011
        sta $d011
        lda #0
        sta vs_fast
.out    rts

; ------------------------------------------------------------------------------ internal

; Until the raster is below the display window (line 251 on, or past 255)
vs_border_wait
-       lda $d011
        bmi +
        lda $d012
        cmp #251
        bcc -
+       rts

; Carry set if there is no stash or vs_vdc + vs_len passes the end of VDC RAM. Otherwise points
; vs_ptr at vs_dram and the VDC's update address at vs_vdc, with R31 selected.
!zone vs_prepare
vs_prepare
        jsr vdc_stash_size_kb
        beq .bad
        lda vs_vdc
        clc
        adc vs_len
        sta vs_end
        lda vs_vdc+1
        adc vs_len+1
        sta vs_end+1
        lda #0
        rol
        sta vs_end+2            ; bit 16 of the end address
        lda vs_kb
        cmp #64
        bne .k16
        lda vs_end+2            ; 64 KB: the end may be at most $10000
        beq .ok
        lda vs_end+1
        ora vs_end
        bne .bad
        beq .ok
.k16    lda vs_end+2            ; 16 KB: the end may be at most $4000
        bne .bad
        lda vs_end+1
        cmp #$40
        bcc .ok
        bne .bad
        lda vs_end
        bne .bad
.ok     lda vs_dram
        sta vs_ptr
        lda vs_dram+1
        sta vs_ptr+1
        lda vs_vdc+1
        ldy vs_vdc
        jsr vs_seek
        clc
        rts
.bad    sec
        rts

; A = address high, Y = address low. Leaves R31 selected; keeps X.
vs_seek pha
        lda #18
        sta VS_ADR
-       bit VS_ADR
        bpl -
        pla
        sta VS_DATA
        lda #19
        sta VS_ADR
-       bit VS_ADR
        bpl -
        sty VS_DATA
        lda #31
        sta VS_ADR
        rts

; Carry clear once the VDC's ready bit ($D600 bit 7) is set; carry set if it stays clear for
; 65536 polls, about 0.7 s at 1 MHz. Seen on a real C128 in C64 mode: $D600 read $01 (not ready)
; for good, so every access waited forever, until booting C128 mode and GO64 set the VDC up.
vs_ready_wait
        ldx #0
        ldy #0
-       bit VS_ADR
        bmi +
        dex
        bne -
        dey
        bne -
        sec
        rts
+       clc
        rts

; X = register, A = value
vs_set  stx VS_ADR
-       bit VS_ADR
        bpl -
        sta VS_DATA
        rts

; X = register -> A
vs_get  stx VS_ADR
-       bit VS_ADR
        bpl -
        lda VS_DATA
        rts

; The data register (R31 already selected): wait, then move one byte
vs_put
-       bit VS_ADR
        bpl -
        sta VS_DATA
        rts
vs_take
-       bit VS_ADR
        bpl -
        lda VS_DATA
        rts

; R28 bit 4 picks the DRAM type: 0 = 4416 (16 KB), 1 = 4164 (64 KB)
vs_mode64
        ldx #28
        jsr vs_get
        ora #$10
        jmp vs_set
vs_mode16
        ldx #28
        jsr vs_get
        and #$ef
        jmp vs_set

; X = probe count. Probe 0 is address 0 and probe k+1 is address 1<<k, so if the RAM ignores an
; address bit, two probes share a byte and the test sees it. The probed bytes are read first and
; written back afterwards, so a stash already in VDC RAM survives detection. Carry set if any
; probe did not hold its own value.
!zone vs_probe
vs_probe
        stx vs_count
        ldx #0
-       jsr .seek
        jsr vs_take
        sta vs_save,x
        inx
        cpx vs_count
        bne -

        ldx #0
-       jsr .seek
        txa
        jsr vs_put
        inx
        cpx vs_count
        bne -

        lda #0
        sta vs_fail
        ldx #0
-       jsr .seek
        jsr vs_take
        stx vs_end
        cmp vs_end
        beq +
        inc vs_fail
+       inx
        cpx vs_count
        bne -

        ldx #0                  ; aliased probes saved the same byte, so any order restores it
-       jsr .seek
        lda vs_save,x
        jsr vs_put
        inx
        cpx vs_count
        bne -

        lda vs_fail
        cmp #1                  ; carry set if any probe failed
        rts

.seek   lda vs_probe_hi,x
        ldy vs_probe_lo,x
        jmp vs_seek

vs_probe_lo
        !byte $00, $01, $02, $04, $08, $10, $20, $40, $80, $00, $00, $00, $00, $00, $00, $00, $00
vs_probe_hi
        !byte $00, $00, $00, $00, $00, $00, $00, $00, $00, $01, $02, $04, $08, $10, $20, $40, $80

; The KERNAL's registers, then the small display
vs_init_regs
        jsr vs_kernal_regs
!ifndef VDCSTASH_KEEP_DISPLAY {
        ; fall through
} else {
        rts
}

; Only 8 columns of 1 row, with no attributes (R1 = 8, R6 = 1, R25 bit 6 off). The VDC then has
; little display to fetch, and serves every CPU access at once: on a real C128 copies went from
; about 43 cycles a byte to 20. The total timing (R0, R4, R5, R7) and the refresh count (R36)
; stay as the KERNAL set them, because the VDC refreshes its DRAM from them.
vs_small_display
        ldx #1
        lda #8
        jsr vs_set
        ldx #6
        lda #1
        jsr vs_set
        ldx #25
        jsr vs_get
        and #$bf
        jmp vs_set

; The C128 KERNAL's VDC table and its two patches, copied from KERNAL 318020-05 at $E2F8.
; Nothing guarantees the C128 ran it before entering C64 mode, and the VDC refreshes its DRAM
; from its display timing (R36 sets refreshes per line), so every timing register is set here.
!zone vs_kernal_regs
vs_kernal_regs
        ldy #0
-       ldx vs_table,y
        bmi +
        lda vs_table+1,y
        jsr vs_set
        iny
        iny
        bne -
+       lda VS_ADR
        and #7
        beq +                   ; the KERNAL sets R25 = $47 on every revision but 0
        ldx #25
        lda #$47
        jsr vs_set
+       lda $02a6               ; C64 KERNAL: 1 = PAL
        beq +
        ldx #4
        lda #$26
        jsr vs_set
        ldx #7
        lda #$20
        jsr vs_set
+       rts

vs_table
        !byte $00,$7e, $01,$50, $02,$66, $03,$49, $04,$20, $05,$00, $06,$19, $07,$1d
        !byte $08,$00, $09,$07, $0a,$20, $0b,$07, $0c,$00, $0d,$00, $0e,$00, $0f,$00
        !byte $14,$08, $15,$00, $17,$08, $18,$20, $19,$40, $1a,$f0, $1b,$00, $1c,$20
        !byte $1d,$07, $22,$7d, $23,$64, $24,$05, $16,$78, $ff

; ------------------------------------------------------------------------------ variables

vs_dram         !word 0         ; C64 address
vs_vdc          !word 0         ; VDC address
vs_len          !word 0         ; byte count
vs_kb           !byte $80       ; 0, 16 or 64 once detected
vs_cur          !byte 0         ; swap: the VDC address's high byte
vs_left         !word 0         ; swap: bytes left
vs_fast         !byte 0         ; 1 between vdc_stash_fast and vdc_stash_slow
vs_d011         !byte 0         ; $D011 as vdc_stash_fast found it
vs_end          !byte 0, 0, 0
vs_count        !byte 0
vs_fail         !byte 0
vs_save         !fill 17, 0
