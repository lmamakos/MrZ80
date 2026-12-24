; ============================================================================
; speed_port.asm - payload for sim/tb_sdram_perf.vhd (EXPECT_SUM=0): the CPU speed
; port 0D8h, with the real speed measured by the microsecond timer.
;
; Runs with any CPU speed set in the OSD; the bench changes that to 16.7 MHz
; after 6 ms (SPEED_LATER=1), when the program has a speed of its own selected.
; RESULT = 0, or the number of the part that failed.
; ============================================================================
                .z80
                aseg
                org     0000h
SPD             equ     0D8h
RESULT          equ     0900h
DONE_FLAG       equ     0908h
T0              equ     0910h
OSD             equ     0912h

start:          ld      sp,0A00h
                in      a,(SPD)         ; 1: no selection yet: the OSD's speed
                ld      (OSD),a
                ld      e,1
                cp      3
                jr      nc,bad
                ld      d,a
                call    speed           ; ... and it is the real one
                jr      nz,bad

                ld      b,3             ; 2: select 25, 16.7 and 10 MHz
                ld      e,2
sel:            ld      a,b
                dec     a
                ld      d,a
                or      80h
                out     (SPD),a
                ld      c,a
                in      a,(SPD)
                cp      c
                jr      nz,bad
                call    speed
                jr      nz,bad
                djnz    sel

                inc     e               ; 3: 3 means 25 MHz
                ld      a,83h
                out     (SPD),a
                in      a,(SPD)
                cp      82h
                jr      nz,bad

                inc     e               ; 4: back to the OSD's
                xor     a
                out     (SPD),a
                ld      hl,OSD
                ld      d,(hl)
                in      a,(SPD)
                cp      d
                jr      nz,bad
                call    speed
                jr      nz,bad

                inc     e               ; 5: a change in the OSD ends the selection
                ld      a,82h
                out     (SPD),a
                ld      hl,0
wait:           in      a,(SPD)
                cp      82h
                jr      nz,changed
                dec     hl
                ld      a,h
                or      l
                jr      nz,wait
                jr      bad
changed:        cp      1
                jr      nz,bad
                ld      d,1
                call    speed
                jr      nz,bad
                ld      e,0
bad:            ld      a,e
                ld      (RESULT),a
                ld      a,0AAh
                ld      (DONE_FLAG),a
fin:            jr      fin

; Z if the CPU runs at speed D. 2 x 256 DJNZ of 11 T-states (what
; the T80 takes; a Z-80 takes 13): 563, 337 or 225 us.
speed:          push    bc
                ld      a,1
                out     (0C8h),a        ; latch microseconds
                in      a,(0C8h)
                ld      l,a
                in      a,(0C9h)
                ld      h,a
                ld      (T0),hl
                ld      bc,2
s1:             djnz    s1
                dec     c
                jr      nz,s1
                out     (0C8h),a
                in      a,(0C8h)
                ld      l,a
                in      a,(0C9h)
                ld      h,a
                ld      bc,(T0)
                or      a
                sbc     hl,bc           ; elapsed; 5 to 20 us of it are overhead
                ld      (0902h),hl      ; (the bench reports it)
                ld      a,d
                add     a,a
                ld      c,a
                ld      b,0
                push    hl
                ld      hl,least
                add     hl,bc
                ld      c,(hl)
                inc     hl
                ld      b,(hl)
                pop     hl
                or      a
                sbc     hl,bc
                pop     bc
                ld      a,h             ; Z if least <= elapsed < least + 32
                or      a
                ret     nz
                ld      a,l
                and     0E0h
                ret
least:          dw      563,337,225
                end
