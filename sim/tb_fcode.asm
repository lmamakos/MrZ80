; tb_fcode.asm - test payload for sim/tb_fcode.vhd
;
; Exercises the custom code-field instructions F_ENTER (ED 93 00) and
; F_DOVAR (ED 94 00) on a bare T80s core, alone, in a small threaded
; program together with F_NEXT and PUSHIX/POPIX, and in the EXX bank.
; Each test stores what it observes into the RESULTS area at 8000h; the
; VHDL testbench compares that area against its table of expected values
; after the CPU HALTs, and times the probe at 0400h.
;
; Assemble (sim/run_fcode.sh does this):
;   um80 tb_fcode.asm -o tb_fcode.rel ; ul80 -p 0 -x -o tb_fcode.hex tb_fcode.rel
;   objcopy -I ihex -O binary tb_fcode.hex tb_fcode.bin

        .Z80
        ASEG

FNEXT   MACRO
        db 0EDh,092h
        ENDM
FENTER  MACRO
        db 0EDh,093h,0
        ENDM
FDOVAR  MACRO
        db 0EDh,094h,0
        ENDM
POPIXDE MACRO
        db 0EDh,0D1h
        ENDM

RSLT    equ 8000h       ; results area (see tb_fcode.vhd for layout)
RSTK    equ 0E000h      ; initial IX (return stack top)
DSTK    equ 0F000h      ; initial SP (data stack top)

        org 0
        di
        ld iy,7777h

; ---- T1: F_ENTER: return-stack push, new IP, jump through the thread -----
        ld ix,RSTK
        ld sp,DSTK
        ld de,1234h             ; old IP
        ld bc,0BBCCh
        ld hl,0DDEEh
        jp w1
w1:     FENTER
        dw t1a                  ; first cell of the thread
        dw fail
t1a:    ld (RSLT+06h),bc        ; expect BBCC (untouched)
        ld (RSLT+08h),hl        ; expect DDEE (untouched)
        ld (RSLT+0Ah),sp        ; expect F000 (untouched)
        ld (RSLT+02h),ix        ; expect DFFE
        ld a,(RSTK-1)
        ld (RSLT+04h),a         ; expect 12 (old IP high at IX-1)
        ld a,(RSTK-2)
        ld (RSLT+05h),a         ; expect 34 (old IP low at IX-2)
        ld hl,w1+5
        or a
        sbc hl,de
        ld (RSLT+00h),hl        ; expect 0000 (DE = second thread cell)

; ---- T2: F_DOVAR: data-stack push, parameter field to TOS, NEXT ----------
        ld ix,RSTK
        ld sp,DSTK
        ld bc,5678h             ; old TOS
        ld hl,0DDEEh
        ld de,thr2              ; IP
        jp v2
v2:     FDOVAR
        dw 0BEEFh               ; the variable's cell
thr2:   dw t2a
        dw fail
t2a:    ld (RSLT+10h),sp        ; expect EFFE
        ld a,(DSTK-1)
        ld (RSLT+12h),a         ; expect 56 (old TOS high at SP-1)
        ld a,(DSTK-2)
        ld (RSLT+13h),a         ; expect 78 (old TOS low at SP-2)
        ld (RSLT+14h),hl        ; expect DDEE (untouched)
        ld (RSLT+16h),ix        ; expect E000 (untouched)
        ld a,(bc)
        ld (RSLT+1Ch),a         ; expect EF (BC points at the cell)
        ld hl,thr2+2
        or a
        sbc hl,de
        ld (RSLT+18h),hl        ; expect 0000 (DE = next thread cell)
        ld hl,v2+3
        or a
        sbc hl,bc
        ld (RSLT+1Ah),hl        ; expect 0000 (BC = parameter field)

; ---- T3: EXX bank: both act on the current bank's DE / BC -----------------
        ld ix,RSTK
        ld sp,DSTK
        ld bc,4444h             ; main BC
        ld de,1111h             ; main DE
        exx
        ld de,0A55Ah            ; alternate DE (old IP)
        jp w3
w3:     FENTER
        dw t3a
t3a:    ld hl,w3+5
        or a
        sbc hl,de
        ld (RSLT+20h),hl        ; expect 0000 (alternate DE = new IP)
        ld a,(RSTK-1)
        ld (RSLT+22h),a         ; expect A5
        ld a,(RSTK-2)
        ld (RSLT+23h),a         ; expect 5A
        ld (RSLT+24h),ix        ; expect DFFE
        ld bc,3333h             ; alternate BC (old TOS)
        ld de,thr3
        jp v3
v3:     FDOVAR
        dw 0
thr3:   dw t3b
t3b:    ld hl,v3+3
        or a
        sbc hl,bc
        ld (RSLT+28h),hl        ; expect 0000 (alternate BC = pfa)
        pop hl
        ld (RSLT+2Ah),hl        ; expect 3333 (alternate BC pushed)
        exx
        ld (RSLT+26h),de        ; expect 1111 (main DE untouched)
        ld (RSLT+2Ch),bc        ; expect 4444 (main BC untouched)

; ---- T4: a threaded program: NEXT -> ENTER -> ENTER -> DOVAR -> EXIT ------
        ld ix,RSTK
        ld sp,DSTK
        ld bc,0                 ; TOS
        ld de,top               ; IP
        FNEXT
top:    dw wa
wa:     FENTER
        dw wb, done
wb:     FENTER
        dw vv, exitw
vv:     FDOVAR
        dw 1111h
exitw:  POPIXDE                 ; EXIT: IP <- return stack
        FNEXT
done:   ld hl,vv+3
        or a
        sbc hl,bc
        ld (RSLT+30h),hl        ; expect 0000 (TOS = vv's parameter field)
        ld (RSLT+32h),ix        ; expect DFFE (wa's frame still pushed)
        ld hl,wa+7
        or a
        sbc hl,de
        ld (RSLT+34h),hl        ; expect 0000 (IP after done in wa)
        ld l,(ix+0)
        ld h,(ix+1)
        ld de,top+2
        or a
        sbc hl,de
        ld (RSLT+3Ah),hl        ; expect 0000 (wa saved the IP top+2)
        pop hl
        ld (RSLT+36h),hl        ; expect 0000 (old TOS under the new one)
        ld (RSLT+38h),sp        ; expect F000

; ---- T5: flags untouched ---------------------------------------------------
        ld ix,RSTK
        ld sp,DSTK
        ld bc,0FFFFh
        push bc
        pop af                  ; A=FF F=FF
        jp w5
w5:     FENTER
        dw t5a
t5a:    push af
        pop hl
        ld (RSLT+40h),hl        ; expect FFFF
        ld bc,0
        push bc
        pop af                  ; A=00 F=00
        ld de,thr5
        jp v5
v5:     FDOVAR
        dw 0
thr5:   dw t5b
t5b:    push af
        pop hl
        ld (RSLT+42h),hl        ; expect 0000

; ---- T6: the neighbouring ED 95 is still a 2-byte NOP ---------------------
        ld hl,6789h
        db 0EDh,095h
        ld (RSLT+44h),hl        ; expect 6789
        ld (RSLT+46h),iy        ; expect 7777 (IY never touched)

        ld a,0A5h
        ld (RSLT+4Fh),a         ; completion marker
        jp timing

fail:   ld a,0EEh
        ld (RSLT+4Fh),a
        halt

; ---- timing probe at fixed addresses: testbench measures M1-to-M1 ---------
        org 0400h
timing: ld ix,RSTK              ; 0400 (4 bytes)
        FENTER                  ; 0404  -> 0410
        dw 0410h
        org 0410h
        ld sp,DSTK              ; 0410
        ld de,thrt              ; 0413
        FDOVAR                  ; 0416  -> 0420
        dw 0
thrt:   dw 0420h                ; 041B
        org 0420h
        ld de,thrn              ; 0420
        FNEXT                   ; 0423  -> 0430
thrn:   dw 0430h                ; 0425
        org 0430h
        nop                     ; 0430
        halt                    ; 0431

        end
