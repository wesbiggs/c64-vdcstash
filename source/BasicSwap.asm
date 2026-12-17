; BasicSwap: keep a second BASIC program in VDC RAM and swap it with the one in memory.
; For a C128 in C64 mode.
;
;   LOAD"BASICSWAP",8 and RUN    installs it at $C000 and clears the program in memory
;   SYS 49152                    swaps the program in memory with the one in VDC RAM
;   SYS 49155                    empties the VDC's program
;
; VDC RAM starts with an empty program, as NEW leaves. One use: LOAD"$",8 and SYS 49152 keeps a
; directory listing in the VDC; SYS 49152 again brings it back to LIST, and the program back
; after that.
;
; A swap works only in direct mode. It clears variables, as CLR does, and relinks the program it
; brings in. It runs at 2 MHz with the screen blanked (lib/vdcstash.inc's vdc_stash_fast), so the
; screen goes blank for up to about 0.7 s.
;
; VDC RAM: at $0000 a header, "BSWP" and the length of the program held, then the program at
; $0010: up to 16,368 bytes on a 16 KB VDC. It shares VDC RAM with the other programs here: the
; demo's splash overwrites it. Installing keeps a program already held there (after a reset, or
; loading BasicSwap again); SYS 49155 empties it.
;
; Build, from the repository root:
;   acme -f cbm -o build/BasicSwap.prg source/BasicSwap.asm

!cpu 6502

CHROUT  = $ffd2
LINKPRG = $a533             ; BASIC: relink the program's lines
LINPRT  = $bdcd             ; BASIC: print A (high) X (low) as an unsigned number

TXTTAB  = $2b               ; start of the program
VARTAB  = $2d               ; end of the program: start of variables
ARYTAB  = $2f
STREND  = $31
FRETOP  = $33
MEMSIZ  = $37               ; top of BASIC memory
CURLIN  = $39               ; high byte $ff in direct mode
OLDTXT  = $3d               ; CONT's text pointer: high byte 0 means can't continue
DATPTR  = $41               ; READ's pointer

HEADER  = $0000             ; in VDC RAM: "BSWP", the length held
PROGRAM = $0010             ; in VDC RAM: the program held

* = $0801
        !word basend, 10
        !byte $9e
        !pet "2061", 0
basend  !word 0

; ---------------------------------------------------------------- the loader, RUN once

        ldy #0                  ; copy the resident part to $C000
        ldx #>(ResidentEnd - ResidentStart + 255)
-
.src    lda ResidentStart,y
.dst    sta $c000,y
        iny
        bne -
        inc .src + 2
        inc .dst + 2
        dex
        bne -

        jsr Install

        lda #0                  ; NEW, without BASIC's stack reset: the loader's line goes
        sta $0801               ; (its end-of-program link after it stays, so BASIC stops here)
        sta $0802
        lda #<$0803
        sta VARTAB
        lda #>$0803
        sta VARTAB+1
        jmp ClearVars

ResidentStart
!pseudopc $c000 {

; ---------------------------------------------------------------- resident, at $C000

        jmp Swap                ; SYS 49152
        jmp Empty               ; SYS 49155

!source "lib/vdcstash.inc"

!zone Install
Install lda #<MsgTitle
        ldy #>MsgTitle
        jsr Print
        jsr Ready
        bcs .rts
        lda #<MsgUse
        ldy #>MsgUse
        jsr Print
        jsr PrintHeld
.rts    rts

!zone Empty
Empty   jsr Ready
        bcs .rts
        jsr MakeEmpty
        jsr PrintHeld
.rts    rts

!zone Swap
Swap    lda CURLIN+1
        cmp #$ff
        beq +
        lda #<MsgDirect
        ldy #>MsgDirect
        jmp Print
+       jsr Ready
        bcc +
        rts
+
        lda VARTAB              ; LenA = the program in memory
        sec
        sbc TXTTAB
        sta LenA
        lda VARTAB+1
        sbc TXTTAB+1
        sta LenA+1
        lda Cap                 ; it has to fit in the VDC
        cmp LenA
        lda Cap+1
        sbc LenA+1
        bcs +
        lda #<MsgTooBig
        ldy #>MsgTooBig
        jmp Print
+       lda TXTTAB              ; and the VDC's has to fit under MEMSIZ: End = its end
        clc
        adc LenB
        sta End
        lda TXTTAB+1
        adc LenB+1
        sta End+1
        bcs +
        lda MEMSIZ
        cmp End
        lda MEMSIZ+1
        sbc End+1
        bcs ++
+       lda #<MsgNoRoom
        ldy #>MsgNoRoom
        jmp Print
++
        lda LenA                ; swap the larger of the two
        ldx LenA+1
        cpx LenB+1
        bcc +
        bne ++
        cmp LenB
        bcs ++
+       lda LenB
        ldx LenB+1
++      sta vs_len
        stx vs_len+1
        lda TXTTAB
        sta vs_dram
        lda TXTTAB+1
        sta vs_dram+1
        lda #<PROGRAM
        sta vs_vdc
        lda #>PROGRAM
        sta vs_vdc+1
        jsr vdc_stash_fast
        jsr swap_vdc_stash
        php
        jsr vdc_stash_slow
        plp
        bcc +
        lda #<MsgFailed         ; the checks above make this unreachable
        ldy #>MsgFailed
        jmp Print
+
        lda LenA                ; the VDC now holds the program that was in memory
        sta HdrLen
        lda LenA+1
        sta HdrLen+1
        jsr WriteHeader
        lda End                 ; and memory the one that was in the VDC
        sta VARTAB
        lda End+1
        sta VARTAB+1
        jsr ClearVars
        jsr LINKPRG
        lda #<MsgIn
        ldy #>MsgIn
        jsr Print
        lda VARTAB              ; the length now in memory
        sec
        sbc TXTTAB
        tax
        lda VARTAB+1
        sbc TXTTAB+1
        jsr LINPRT
        lda #13
        jsr CHROUT
        jmp PrintHeld           ; WriteHeader left LenB = the length now in the VDC

; ---------------------------------------------------------------- helpers

; Carry clear with a stash, Cap = room for a program, LenB = the length held (an invalid header
; is replaced by an empty program). Carry set, with a message, without a stash.
!zone Ready
Ready   jsr vdc_stash_size_kb
        bne +
        lda #<MsgNone
        ldy #>MsgNone
        jsr Print
        sec
        rts
+       ldx #<($4000 - PROGRAM) ; 16 KB
        ldy #>($4000 - PROGRAM)
        cmp #64
        bne +
        ldx #<($10000 - PROGRAM)
        ldy #>($10000 - PROGRAM)
+       stx Cap
        sty Cap+1
        jsr ReadHeader
        ldx #3
-       lda Hdr,x
        cmp Magic,x
        bne .empty
        dex
        bpl -
        lda HdrLen              ; 2 (an empty program) up to Cap
        cmp #2
        lda HdrLen+1
        sbc #0
        bcc .empty
        lda Cap
        cmp HdrLen
        lda Cap+1
        sbc HdrLen+1
        bcc .empty
        clc
        rts
.empty  jsr MakeEmpty
        clc
        rts

; The VDC holds an empty program: its two zero bytes, and a header that says 2
MakeEmpty
        +to_vdc_stash Zero2, 2, PROGRAM
        lda #2
        sta HdrLen
        lda #0
        sta HdrLen+1
        ; fall through
WriteHeader
        ldx #3
-       lda Magic,x
        sta Hdr,x
        dex
        bpl -
        +to_vdc_stash Hdr, 6, HEADER
        ; fall through
ReadHeader
        +from_vdc_stash HEADER, 6, Hdr
        lda HdrLen
        sta LenB
        lda HdrLen+1
        sta LenB+1
        rts

; Variables cleared, as CLR does, but without its stack reset: a SYS returns normally after
ClearVars
        lda VARTAB
        sta ARYTAB
        sta STREND
        lda VARTAB+1
        sta ARYTAB+1
        sta STREND+1
        lda MEMSIZ
        sta FRETOP
        lda MEMSIZ+1
        sta FRETOP+1
        lda #0
        sta OLDTXT+1            ; no CONT into the other program
        lda TXTTAB              ; RESTORE
        sec
        sbc #1
        sta DATPTR
        lda TXTTAB+1
        sbc #0
        sta DATPTR+1
        rts

PrintHeld
        lda #<MsgHeld
        ldy #>MsgHeld
        jsr Print
        lda LenB+1
        ldx LenB
        jsr LINPRT
        lda #<MsgBytes
        ldy #>MsgBytes
        jmp Print

Print   sta vs_ptr
        sty vs_ptr+1
        ldy #0
-       lda (vs_ptr),y
        beq +
        jsr CHROUT
        iny
        bne -
+       rts

MsgTitle  !pet 13, "basicswap: a second basic program", 13, "in the c128's vdc ram.", 13, 0
MsgUse    !pet "sys 49152 swaps, sys 49155 empties.", 13, 0
MsgNone   !pet "no vdc ram: not a c128 in c64 mode?", 13, 0
MsgDirect !pet "basicswap: only in direct mode.", 13, 0
MsgTooBig !pet "basicswap: program too big for the vdc.", 13, 0
MsgNoRoom !pet "basicswap: the vdc's program does not", 13, "fit under the top of basic memory.", 13, 0
MsgFailed !pet "basicswap: swap failed.", 13, 0
MsgIn     !pet "in memory: ", 0
MsgHeld   !pet "in the vdc: ", 0
MsgBytes  !pet " bytes", 13, 0

Magic   !text "BSWP"
Hdr     !fill 4, 0
HdrLen  !word 0
Zero2   !word 0
Cap     !word 0
LenA    !word 0
LenB    !word 0
End     !word 0
}
ResidentEnd

!if ResidentEnd - ResidentStart > $1000 { !error "the resident part must fit in $C000-$CFFF" }
