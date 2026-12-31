; tb_bitmap.asm -- Z-80 program for sim/tb_bitmap_sys.vhd: the bitmap graphics page's
; ports $DC-$DF through the real address decoding, and rows drawn through the MMU and
; through the direct-access port.  The bench then compares the picture with what was
; written.  The program runs from the block RAM's first page, frame 0.
; Results (watched on the block-RAM write bus): 0900h = code of the first failing
; check or 0, 0901h = 0AAh at the end, 0902h got, 0903h want.
; Assemble: tools/z80asm.sh -o <base> sim/tb_bitmap.asm  (sim/run_bitmap.sh)

        .Z80
        ASEG

FAIL    EQU 0900h
DONE    EQU 0901h
GOT     EQU 0902h
WANT    EQU 0903h

CTRL    EQU 0DCh
STATUS  EQU 0DDh
FIRST   EQU 0DEh
SPARE   EQU 0DFh

        ORG 0000h
        JP START

; check A == B, else record code C and finish
CHK:    CP B
        RET Z
        LD (GOT),A
        LD A,B
        LD (WANT),A
        LD A,C
        LD (FAIL),A
FINISH: LD A,0AAh
        LD (DONE),A
        DI
        HALT

START:  LD SP,0A00h
        XOR A
        LD (FAIL),A
; 1-4. after a reset
        IN A,(CTRL)
        LD BC,0001h
        CALL CHK
        IN A,(STATUS)
        AND 7Fh
        LD BC,0002h
        CALL CHK
        IN A,(FIRST)
        LD BC,0003h
        CALL CHK
        IN A,(SPARE)
        LD BC,0004h
        CALL CHK
; 5-8. what can be written
        LD A,100
        OUT (FIRST),A
        LD A,204
        OUT (FIRST),A
        LD A,0FFh
        OUT (CTRL),A
        OUT (SPARE),A
; ports whose numbers differ in one bit
        XOR A
        OUT (0D8h),A
        OUT (0CCh),A
        OUT (0CEh),A
        OUT (0FCh),A
        OUT (0FEh),A
        OUT (05Ch),A
        OUT (05Eh),A
        LD A,2
        OUT (0D8h),A            ; 25 MHz again
        IN A,(CTRL)
        LD BC,8105h
        CALL CHK
        IN A,(FIRST)
        LD BC,6406h             ; 100
        CALL CHK
        IN A,(0E0h)             ; nothing there
        LD BC,0FF07h
        CALL CHK

; rows 100-103: both sides of a page boundary, through frame 2
        LD HL,ROWS
NEXT:   LD A,(HL)
        INC HL
        CP 0FFh
        JR Z,DIRECT
        PUSH HL
        LD E,A
        LD D,0                  ; the source is this program, from another byte each row
        PUSH DE
        CALL ROWADR
        POP DE
        EX DE,HL
        LD BC,320
        LDIR
        POP HL
        JR NEXT

; row 104 (page 2, row 2) through the direct-access port: 08008000h + 2 * 320
DIRECT: LD A,080h
        OUT (0B8h),A
        LD A,082h
        OUT (0B9h),A
        XOR A
        OUT (0BAh),A
        LD A,08h
        OUT (0BBh),A
        LD HL,0
        LD BC,00BCh             ; 256 bytes, then 64
        OTIR
        LD B,64
        OTIR
; 8. read a byte of row 103 back through the MMU: its source was byte 103
        LD A,103
        CALL ROWADR
        LD A,(103)
        LD B,A
        LD A,(HL)
        LD C,08h
        CALL CHK
        JP FINISH

; A = row in memory, 0-203.  Maps its page at 8000h; HL = address of its first pixel
; (doc/GRAPHICS_DESIGN.md 5.1)
ROWADR: LD C,0
RA1:    SUB 51
        JR C,RA2
        INC C
        JR RA1
RA2:    ADD A,51
        LD H,A
        LD L,0
        LD D,H
        LD E,L
        SRL D
        RR E
        SRL D
        RR E
        ADD HL,DE
        SET 7,H
        LD A,C
        OUT (0B2h),A
        LD A,20h
        OUT (0B6h),A
        RET

ROWS:   DB 100,101,102,103,0FFh
; something to draw: rows copy this program and what follows it
FILL    DEFL 1
        REPT 350
        DB FILL AND 0FFh
FILL    DEFL FILL*5+1
        ENDM
        END
