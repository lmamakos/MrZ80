; tb_custint.asm - payload of sim/run_custint.sh: threaded code made of the core's custom
; Forth instructions, with interrupts arriving all the time, first in IM 1, then in IM 2.
;
; DE = instruction pointer, BC = top of stack, IX = return stack, as in CamelFORTH.
; Results, checked by the bench:  8000h the counts of the two runs, 8010h the registers
; that must have kept their values, 801Fh the completion marker.  8100h counts interrupts.
        .z80
        aseg
NEXT    macro
        db      0EDh,92h
        endm
ENTER   macro
        db      0EDh,90h,0
        endm
DOVAR   macro
        db      0EDh,91h,0
        endm
PUSHR   macro   rr              ; C5 BC, D5 DE, E5 HL
        db      0EDh,rr
        endm
POPR    macro   rr              ; C1 BC, D1 DE, E1 HL
        db      0EDh,rr
        endm

RSLT    equ     8000h
INTS    equ     8100h

        org     0
        di
        ld      sp,0F000h
        jp      start

        org     38h
isr:    push    af              ; uses and spoils everything, and restores it
        push    bc
        push    de
        push    hl
        push    ix
        push    iy
        ld      hl,(INTS)
        inc     hl
        ld      (INTS),hl
        ld      bc,0AAAAh
        ld      de,0BBBBh
        ld      ix,0CCCCh
        ld      iy,0DDDDh
        xor     a
        pop     iy
        pop     ix
        pop     hl
        pop     de
        pop     bc
        pop     af
        ei
        reti

        org     1FFh            ; IM 2: I = 1, vector FFh
        dw      isr

        org     300h
start:  ld      hl,0
        ld      (INTS),hl
        ld      iy,7777h
        exx
        ld      bc,1111h
        ld      de,2222h
        ld      hl,3333h
        exx
        im      1
        call    run
        ld      (RSLT),hl
        ld      a,1
        ld      i,a
        im      2
        call    run
        ld      (RSLT+2),hl
        di
        ld      (RSLT+10h),ix
        ld      (RSLT+12h),iy
        ld      (RSLT+14h),bc
        ld      (RSLT+16h),sp
        exx
        ld      (RSLT+18h),bc
        ld      (RSLT+1Ah),de
        ld      (RSLT+1Ch),hl
        ld      a,0A5h
        ld      (RSLT+1Fh),a
        halt

; run the thread; -> HL = the count it leaves
run:    ld      (spsave),sp
        ld      hl,0
        ld      (count+3),hl
        ld      ix,0E000h
        ld      bc,4444h
        ld      de,thread
        ei
        NEXT
fin:    di
        ld      hl,(count+3)
        ld      sp,(spsave)
        ret
spsave: dw      0

; 24 times: +3 +1 by words nested two deep = 4 each time -> 96
thread: dw      lit,24
loop1:  dw      three,swaps,one,swaps,one1,zloop,loop1,fin

three:  ENTER
        dw      one,one,one,exit
one:    ENTER                   ; count @ 1+ count !
        dw      count,fetch,inc1,count,store,exit
swaps:  ENTER
        dw      rtest,rtest,rtest,rtest,exit
count:  DOVAR
        dw      0

exit:   POPR    0D1h
        NEXT
lit:    push    bc
        ld      a,(de)
        ld      c,a
        inc     de
        ld      a,(de)
        ld      b,a
        inc     de
        NEXT
fetch:  ld      h,b
        ld      l,c
        ld      c,(hl)
        inc     hl
        ld      b,(hl)
        NEXT
store:  ld      h,b
        ld      l,c
        pop     bc
        ld      (hl),c
        inc     hl
        ld      (hl),b
        pop     bc
        NEXT
inc1:   inc     bc
        NEXT
one1:   NEXT
rtest:  ld      hl,1234h        ; every pair through the return stack, back to back
        PUSHR   0C5h
        PUSHR   0D5h
        PUSHR   0E5h
        POPR    0C1h            ; BC = 1234h
        POPR    0E1h            ; HL = DE
        POPR    0D1h            ; DE = the old BC
        ex      de,hl           ; DE right again, HL = the old BC
        ld      a,b
        cp      12h
        jr      nz,bad
        ld      a,c
        cp      34h
        jr      nz,bad
        ld      b,h
        ld      c,l
        NEXT
bad:    di
        halt
zloop:  dec     bc              ; count down in BC, branch back while it is not 0
        ld      a,b
        or      c
        jr      z,zl1
        ex      de,hl
        ld      e,(hl)
        inc     hl
        ld      d,(hl)
        NEXT
zl1:    inc     de
        inc     de
        pop     bc
        NEXT
        end
