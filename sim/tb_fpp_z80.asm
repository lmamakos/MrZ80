; tb_fpp_z80.asm - a Z-80 program that uses the floating point unit (sim/run_fpp.sh).
; It runs the operations listed from VECS on, sent with OTIR, and read with INIR:
;   command, bytes in, bytes out, the bytes in, the status, the bytes out;  bytes in = 0 ends
; Reports on port 0FFh: 0AAh all right, or 0EEh and then the low byte, the high byte of the
; address of the operation that went wrong, and a code: 1 status, 2 result, 3 port 0DBh.
        .z80
FPD     equ     0DAh
FPS     equ     0DBh
REP     equ     0FFh
        org     0
        ld      sp,0
        ld      ix,VECS
next:   ld      a,(ix+1)
        or      a
        jr      z,good
        push    ix
        pop     hl
        ld      e,(hl)          ; E = command
        inc     hl
        ld      b,(hl)          ; bytes in
        inc     hl
        ld      d,(hl)          ; D = bytes out
        inc     hl
        ld      c,FPD
        out     (FPS),a         ; restart
        in      a,(FPS)
        cp      1               ; takes a byte
        ld      a,3
        jr      nz,bad
        ld      a,e
        out     (FPD),a
        otir
        in      a,(FPS)         ; looking takes nothing out
        in      a,(FPS)
wait:   in      a,(FPD)         ; 00 until it has finished
        or      a
        jp      p,wait
        cp      (hl)
        ld      a,1
        jr      nz,bad
        inc     hl
        ex      de,hl           ; DE = the result wanted, H = bytes out
        ld      b,h
        ld      hl,BUF
        push    bc
        inir
        pop     bc
        ld      hl,BUF
cmp1:   ld      a,(de)
        cp      (hl)
        ld      a,2
        jr      nz,bad
        inc     de
        inc     hl
        djnz    cmp1
        in      a,(FPD)         ; no more bytes, and it is idle
        ld      b,a
        in      a,(FPS)
        or      b
        ld      a,3
        jr      nz,bad
        push    de
        pop     ix
        jr      next
good:   ld      a,0AAh
        out     (REP),a
        halt
bad:    ld      b,a
        ld      a,0EEh
        out     (REP),a
        push    ix
        pop     hl
        ld      a,l
        out     (REP),a
        ld      a,h
        out     (REP),a
        ld      a,b
        out     (REP),a
        halt
        org     0F0h
BUF:    ds      16
VECS:
        end
