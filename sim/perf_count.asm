; ============================================================================
; perf_count.asm - program for sim/tb_perf_count.vhd: the performance counters,
; port 0D9h. The bench watches the writes to block RAM.
;
; Records are 96 bytes read from the port. RECS: record 0 = the counters at the start of
; the program (never reset here), 1 = nothing between the two commands, then
; one per test below. Then a fixed piece of work, for ever: its record at
; WREC, then its number at ROUND.
; ============================================================================
                .z80
                aseg
PERF            equ     0D9h
ROUND           equ     0900h
STAGE           equ     0902h
PTR             equ     0904h
RECS            equ     1000h
WREC            equ     2000h
WORK            equ     4400h
IM              equ     WORK-image

pbeg            macro
                ld      a,3             ; latch and reset
                out     (PERF),a
                endm
pend            macro
                ld      a,1             ; latch
                out     (PERF),a
                call    record
                endm

                org     0000h
                jp      start
                org     0038h
                push    af
                ld      a,2             ; acknowledge the interval timer
                out     (0D3h),a
                pop     af
                ei
                ret

                org     0100h
start:          ld      sp,0A00h
                xor     a
                ld      (ROUND),a
                ld      (STAGE),a
                ld      hl,RECS
                ld      (PTR),hl
                inc     a
                out     (PERF),a
                call    record          ; 0: as the reset left them
                xor     a
                out     (0B5h),a        ; frames 1 and 2 -> SDRAM page 1
                inc     a
                out     (0B1h),a
                out     (0B2h),a

                pbeg                    ; 1: nothing
                pend

                pbeg                    ; 2: ten instructions
                rept    10
                nop
                endm
                pend

                ld      ix,3000h
                pbeg                    ; 3: prefixes
                rlc     b
                neg
                ld      a,(ix+5)
                bit     1,(ix+2)
                pend

                pbeg                    ; 4: I/O
                in      a,(50h)
                out     (0FFh),a
                out     (0FFh),a
                pend

                ld      hl,3000h
                ld      de,3100h
                ld      bc,16
                pbeg                    ; 5: a block move
                ldir
                pend

                ld      hl,3000h
                ld      bc,08FFh
                pbeg                    ; 6: a block input
                inir
                pend

                ld      a,(7000h)
                pbeg                    ; 7: SDRAM. miss, miss, miss, hit;
                ld      a,(5000h)
                ld      a,(7000h)
                ld      a,(5000h)
                ld      a,(5001h)
                ld      (5002h),a       ; hit
                ld      (7002h),a       ; miss, and nothing is replaced
                ld      a,(5000h)       ; hit
                pend

                im      1               ; 8: HALT until an interrupt
                call    timer
                ei
                pbeg 
                halt
                nop
                pend
                di
                xor     a
                out     (0D2h),a

                pbeg                    ; 9: reset alone ...
                rept    100
                nop
                endm
                ld      a,2
                out     (PERF),a
                pend
                ld      a,1             ; and what follows the 96 bytes
                out     (PERF),a
                ld      hl,RECS+10*96
                ld      bc,96*256+PERF
                inir
                in      a,(PERF)
                ld      (hl),a
                inc     hl
                in      a,(PERF)
                ld      (hl),a

                ld      hl,image
                ld      de,WORK
                ld      bc,imglen
                ldir
                ld      a,0AAh
                ld      (STAGE),a
                ld      sp,7F00h
                jp      WORK

; an interrupt in 1 ms
timer:          ld      a,1
                out     (0D0h),a
                xor     a
                out     (0D1h),a
                ld      a,3             ; run once, with the interrupt
                out     (0D2h),a
                ret

record:         ld      hl,(PTR)
                ld      bc,96*256+PERF
                inir
                ld      (PTR),hl
                ret

image:
                di
w0:             ld      a,3
                out     (PERF),a
                ld      hl,5000h
                ld      de,7000h
                ld      bc,100
                ldir
                ld      hl,7000h        ; shares cache lines with 5000h
                ld      de,3000h
                ld      bc,100
                ldir
                ld      ix,5100h
                ld      b,24
w1:             inc     (ix+0)
                ld      a,(ix+0)
                inc     ix
                push    af
                pop     de
bpt:            in      a,(50h)
                out     (0FFh),a
                call    subr+IM
                djnz    w1
                ld      a,1
                out     (PERF),a
                ld      hl,WREC
                ld      bc,96*256+PERF
                inir
                ld      a,(ROUND)
                inc     a
                ld      (ROUND),a
                jr      w0
subr:           exx
                ld      hl,6000h
                ld      a,(hl)
                add     a,b
                ld      (hl),a
                exx
                ret
imglen          equ     $-image
BPTAT           equ     bpt+IM
                end
