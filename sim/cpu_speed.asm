; cpu_speed.asm - endless self-checking program for sim/tb_cpu_speed.vhd:
; instruction fetches and data in SDRAM and block RAM, block I/O through the
; MMU's direct-access port, other I/O, and timer interrupts.
; 0900h: errors (saturating); 0902h: rounds; 0904h: interrupts taken;
; 0906h: written when the program is entered at 0310h.
; The instruction at 0300h writes to 0A10h, the target of the bench's breakpoint.

                .z80
                aseg
ERRS            equ     0900h
ROUNDS          equ     0902h
INTS            equ     0904h
BPVAR           equ     0A10h
CODE            equ     4000h           ; frame 1 = SDRAM page 1
DATA            equ     8000h           ; frame 2 = SDRAM page 2
BUF             equ     0C00h
LEN             equ     48

                org     0000h
                jp      start
                org     0038h
                push    af
                ld      a,2             ; clear EXPIRED
                out     (0D3h),a
                ld      a,(INTS)
                inc     a
                ld      (INTS),a
                pop     af
                ei
                reti

                org     0080h
start:          ld      sp,1000h
                xor     a
                ld      (ERRS),a
                ld      (ROUNDS),a
                ld      (INTS),a
                ld      hl,far          ; the routine that runs from SDRAM
                ld      de,CODE
                ld      bc,farend-far
                ldir
                ld      a,1             ; an interrupt every ms
                out     (0D0h),a
                xor     a
                out     (0D1h),a
                ld      a,7             ; run, interrupt, repeat
                out     (0D2h),a
                im      1
                ei
                ld      e,5             ; E: pattern of this round
round:          ld      a,e
                call    CODE            ; fill DATA from SDRAM code
                ; block RAM <- DATA, compare
                ld      hl,DATA
                ld      b,LEN
                ld      c,e
r1:             ld      a,(hl)
                cp      c
                call    nz,err
                inc     hl
                inc     c
                djnz    r1
                ; the same bytes through the direct-access port: physical 8000h
                xor     a
                out     (0B8h),a
                out     (0BAh),a
                out     (0BBh),a
                ld      a,80h
                out     (0B9h),a
                ld      hl,BUF
                ld      bc,LEN*256+0BCh
                inir
                ld      hl,BUF
                ld      b,LEN
                ld      c,e
r2:             ld      a,(hl)
                cp      c
                call    nz,err
                inc     hl
                inc     c
                djnz    r2
                ; write some back through the port, read them as memory
                ld      a,40h
                out     (0B8h),a
                ld      a,81h
                out     (0B9h),a
                ld      hl,BUF
                ld      bc,LEN*256+0BCh
                otir
                ld      hl,8140h
                ld      b,LEN
                ld      c,e
r3:             ld      a,(hl)
                cp      c
                call    nz,err
                inc     hl
                inc     c
                djnz    r3
                ; registers behind the clock-calendar's index port
                ld      a,40h
                out     (70h),a
                in      a,(70h)
                cp      40h
                call    nz,err
                ld      a,e
                out     (71h),a
                in      a,(71h)
                cp      e
                call    nz,err
                call    store
                ld      a,(ROUNDS)
                inc     a
                ld      (ROUNDS),a
                ld      a,e
                add     a,37
                ld      e,a
                jp      round

err:            push    af
                ld      a,(ERRS)
                inc     a
                jr      z,err1
                ld      (ERRS),a
err1:           pop     af
                ret

; copied to CODE: position independent
far:            ld      hl,DATA
                ld      b,LEN
f1:             ld      (hl),a
                inc     hl
                inc     a
                djnz    f1
                ret
farend:

                org     0300h
store:          ld      (BPVAR),a       ; next instruction at 0303h
                inc     a
                dec     a
                ret

                org     0310h           ; the bench starts the program here, too
                ld      a,0A5h
                ld      (0906h),a
                jp      start
                end
