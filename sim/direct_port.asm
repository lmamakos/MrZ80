; ============================================================================
; direct_port.asm - payload for sim/tb_sdram_perf.vhd (EXPECT_SUM=0).
;
; The MMU's direct-access port (pointer 0B8h-0BBh, data 0BCh) with accesses as
; close together as Z-80 code can make them. The test is position-independent
; and runs twice: in block RAM, then in a copy in SDRAM, so that opcode fetches
; compete with the port for the SDRAM.
;
;   1  OTIR 64 bytes to SDRAM, read them back through the frame, INIR them
;      back through the port; the pointer afterwards (carry into byte 1)
;   2  OUTI/INI across a 64 KB boundary (carry into byte 2 of the pointer)
;   3  a write through the port, then a read of the same byte through the frame
;      at once, and the other way round, with 0 to 3 NOPs between
;   4  OUT, OUT, IN, IN without anything between
;   5  OTIR and INIR to block RAM through the port
;   6  a frame register write, then at once a read through that frame
;
; RESULT = 0, or the number of the last part that failed (+80h in SDRAM).
; ============================================================================

                .z80
                aseg
                org     0000h

DDATA           equ     0BCh
RESULT          equ     0900h
DONE_FLAG       equ     0908h
ERRS            equ     0910h
WORK            equ     4000h
LEN             equ     64              ; bytes per burst

; go on if Z, else record part n
CHECK           macro   n
                jr      z,$+6
                ld      (iy+0),n
                endm

; pointer := page * 10000h + addr; changes A only
SETPTR          macro   top,page,addr
                ld      a,low (addr)
                out     (0B8h),a
                ld      a,high (addr)
                out     (0B9h),a
                ld      a,page
                out     (0BAh),a
                ld      a,top
                out     (0BBh),a
                endm

; compare LEN bytes at HL and DE
COMP            macro   n
                local   c1
                ld      b,LEN
c1:             ld      a,(de)
                cp      (hl)
                CHECK   n
                inc     hl
                inc     de
                djnz    c1
                endm

start:          ld      sp,0A00h
                xor     a
                ld      (RESULT),a
                ld      (ERRS),a
                ld      iy,ERRS
                ld      a,1             ; frame 1 -> SDRAM page 1
                out     (0B1h),a
                xor     a
                out     (0B5h),a
                call    test
                ld      a,(ERRS)
                or      a
                jr      nz,report
                ld      hl,test
                ld      de,WORK
                ld      bc,testlen
                ldir
                call    WORK
                ld      a,(ERRS)
                or      a
                jr      z,report
                or      80h
report:         ld      (RESULT),a
                ld      a,0AAh
                ld      (DONE_FLAG),a
fin:            jr      fin

test:           ld      hl,5000h        ; the pattern: LEN bytes at 5000h
                ld      b,LEN
p1:             ld      a,b
                xor     5Ah
                ld      (hl),a
                inc     hl
                djnz    p1

; 1 ---------------------------------------------------------------------------
                SETPTR  0,0,60E0h
                ld      hl,5000h
                ld      bc,LEN*256+DDATA
                otir
                in      a,(0B8h)
                cp      20h
                CHECK   1
                in      a,(0B9h)
                cp      61h
                CHECK   1
                ld      hl,5000h
                ld      de,60E0h
                COMP    1
                SETPTR  0,0,60E0h
                ld      hl,5200h
                ld      bc,LEN*256+DDATA
                inir
                ld      hl,5000h
                ld      de,5200h
                COMP    1

; 2 ---------------------------------------------------------------------------
                SETPTR  0,1,0FFFCh
                ld      hl,5010h
                ld      c,DDATA
                rept    8
                outi
                endm
                in      a,(0B8h)
                cp      4
                CHECK   2
                in      a,(0B9h)
                or      a
                CHECK   2
                in      a,(0BAh)
                cp      2
                CHECK   2
                in      a,(0BBh)
                or      a
                CHECK   2
                SETPTR  0,1,0FFFCh
                ld      hl,5310h
                rept    8
                ini
                endm
                ld      hl,5010h
                ld      de,5310h
                ld      b,8
t2:             ld      a,(de)
                cp      (hl)
                CHECK   2
                inc     hl
                inc     de
                djnz    t2

; 3 ---------------------------------------------------------------------------
                SETPTR  0,0,6400h
                ld      hl,6400h
                ld      c,DDATA
                ld      b,32
t3:             ld      a,b
PAD             defl    0
                rept    4
                cpl
                out     (DDATA),a       ; port write, frame read
                rept    PAD
                nop
                endm
                cp      (hl)
                CHECK   3
                inc     hl
PAD             defl    PAD+1
                endm
                djnz    t3
                SETPTR  0,0,6500h
                ld      hl,6500h
                ld      b,32
t3b:            ld      a,b
PAD             defl    0
                rept    4
                add     a,35h
                ld      (hl),a          ; frame write, port read
                rept    PAD
                nop
                endm
                in      e,(c)
                cp      e
                CHECK   3
                inc     hl
PAD             defl    PAD+1
                endm
                djnz    t3b

; 4 ---------------------------------------------------------------------------
                ld      b,16
t4:             SETPTR  0,0,6700h
                ld      a,b
                cpl
                ld      d,a
                ld      e,b
                out     (c),d
                out     (c),e
                out     (c),d
                out     (c),e
                SETPTR  0,0,6700h
                in      h,(c)
                in      l,(c)
                in      a,(c)
                cp      d
                CHECK   4
                in      a,(c)
                cp      e
                CHECK   4
                ld      a,h
                cp      d
                CHECK   4
                ld      a,l
                cp      e
                CHECK   4
                djnz    t4

; 5 ---------------------------------------------------------------------------
                SETPTR  8,0,1800h       ; 8001800h = 1800h in frame 0
                ld      hl,5000h
                ld      bc,LEN*256+DDATA
                otir
                ld      hl,5000h
                ld      de,1800h
                COMP    5
                SETPTR  8,0,1800h
                ld      hl,1A00h
                ld      bc,LEN*256+DDATA
                inir
                ld      hl,5000h
                ld      de,1A00h
                COMP    5

; 6 ---------------------------------------------------------------------------
                ld      hl,9234h        ; page 1: 5234h; page 2: 9234h
                ld      a,2
                out     (0B2h),a
                ld      (hl),0C3h
                ld      a,1
                out     (0B2h),a
                ld      (hl),3Ch
                ld      b,16
                ld      de,0201h
                ld      c,0B2h
t6:             out     (c),d
                ld      a,(hl)
                out     (c),e
                cp      0C3h
                CHECK   6
                out     (c),e
                ld      a,(hl)
                cp      3Ch
                CHECK   6
                djnz    t6
                out     (c),d
                ret
testlen         equ     $-test
                end
