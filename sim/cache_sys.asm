; ============================================================================
; cache_sys.asm - program for sim/tb_cache_sys.vhd: SDRAM traffic that is
; hard on a cache. It loops for ever; code, data and stack are in SDRAM.
;
; 5000h-507Fh is also written by the test bench (SSP and OSD file writes), so
; the program only reads it; sdram_checker.vhd judges every byte read.
; 7000h.. shares the cache lines of 5000h.. (8 KB apart).
;
; 0900h: rounds; 0902h: errors in the self-modified code.
; ============================================================================
                .z80
                aseg
                org     0000h
DDATA           equ     0BCh
WORK            equ     4400h
IM              equ     WORK-image

start:          ld      sp,0A00h
                xor     a
                ld      (0900h),a
                ld      (0902h),a
                out     (0B5h),a        ; frames 1 and 2 -> SDRAM page 1,
                inc     a               ; frame 3 -> page 3
                out     (0B1h),a
                out     (0B2h),a
                ld      hl,image
                ld      de,WORK
                ld      bc,imglen
                ldir
                ld      sp,7F00h
                jp      WORK

image:
; sum the shared block twice: misses, then hits
                ld      c,2
s1:             ld      hl,5000h
                ld      b,128
s2:             add     a,(hl)
                inc     hl
                djnz    s2
                dec     c
                jr      nz,s1
; copy it to the addresses that share its lines
                ld      hl,5000h
                ld      de,7000h
                ld      bc,64
                ldir
; read both in turn
                ld      hl,5000h
                ld      de,7000h
                ld      b,32
s3:             ld      a,(de)
                xor     (hl)
                inc     hl
                inc     de
                djnz    s3
; read-modify-write, read back at once, through another logical address
                ld      hl,5100h
                ld      de,9100h        ; the same bytes in frame 2
                ld      b,32
s4:             inc     (hl)
                ld      a,(hl)
                ld      a,(de)
                dec     a
                ld      (de),a
                ld      c,(hl)
                inc     (hl)
                inc     hl
                inc     de
                djnz    s4
; the direct-access port: write 5180h.., read 5100h..
                xor     a
                out     (0BAh),a
                out     (0BBh),a
                ld      a,80h
                out     (0B8h),a
                ld      a,51h
                out     (0B9h),a
                ld      hl,5100h
                ld      bc,32*256+DDATA
                otir
                ld      hl,5180h
                ld      b,32
s5:             add     a,(hl)
                inc     hl
                djnz    s5
                xor     a
                out     (0B8h),a
                ld      a,51h
                out     (0B9h),a
                ld      hl,7100h
                ld      bc,32*256+DDATA
                inir
; code that changes itself
                ld      b,16
s6:             ld      a,b
                ld      (patch+IM+1),a
patch:          ld      a,0
                cp      b
                jr      z,s7
                ld      a,(0902h)
                inc     a
                ld      (0902h),a
s7:             djnz    s6
; the stack, and a page with other tag bits
                ld      hl,1234h
                ld      b,8
s8:             push    hl
                ex      (sp),hl
                inc     hl
                push    hl
                pop     de
                pop     hl
                call    leaf+IM
                djnz    s8
                ld      hl,0D000h       ; page 3: also the lines of 5000h
                ld      b,16
s9:             ld      (hl),b
                ld      a,(hl)
                inc     hl
                djnz    s9
                ld      a,(0900h)
                inc     a
                ld      (0900h),a
                jp      WORK
leaf:           inc     l
                ret
imglen          equ     $-image
                end
