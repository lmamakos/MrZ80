; tb_tms9918.asm -- Z-80 program for sim/tb_tms9918_sys.vhd: the TMS9918A through the real
; address decoding.  It begins with the bitmap page selected; the bench selects the
; TMS9918A when PHASE is written.  The program runs from the block RAM's first page.
; Results (watched on the block-RAM write bus): 0900h = code of the first failing
; check or 0, 0901h = 0AAh at the end, 0902h got, 0903h want, 0904h = PHASE.
; Assemble: tools/z80asm.sh -o <base> sim/tb_tms9918.asm  (sim/run_tms9918.sh)

        .Z80
        ASEG

FAIL    EQU 0900h
DONE    EQU 0901h
GOT     EQU 0902h
WANT    EQU 0903h
PHASE   EQU 0904h
COUNT   EQU 0905h
STAT    EQU 0906h
BUF     EQU 0B00h

DATA    EQU 98h
CTRL    EQU 99h
BMCTRL  EQU 0DCh

        ORG 0000h
        JP START

        ORG 0038h               ; the VDP's interrupt
        PUSH AF
        IN A,(CTRL)
        LD (STAT),A
        LD A,(COUNT)
        INC A
        LD (COUNT),A
        POP AF
        EI
        RETI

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

; register A = value E; address HL (40h in H: for writing)
SETREG: LD D,A
        LD A,E
        OUT (CTRL),A
        LD A,D
        OR 80h
        OUT (CTRL),A
        RET
SETADR: LD A,L
        OUT (CTRL),A
        LD A,H
        OUT (CTRL),A
        RET

START:  LD SP,0A00h
        XOR A
        LD (FAIL),A
        LD (COUNT),A
; 1-3. the bitmap page has the memory: nothing at 98h and 99h
        IN A,(DATA)
        LD BC,0FF01h
        CALL CHK
        LD A,1
        LD E,0E0h
        CALL SETREG
        IN A,(CTRL)
        LD BC,0FF02h
        CALL CHK
        LD A,81h
        OUT (BMCTRL),A
        IN A,(BMCTRL)
        LD BC,8103h
        CALL CHK
; 4-8. the other way round
        LD (PHASE),A
        LD B,0
WAIT:   DJNZ WAIT
        IN A,(BMCTRL)
        LD BC,0FF04h
        CALL CHK
        IN A,(0DEh)
        LD BC,0FF05h
        CALL CHK
        IN A,(9Ah)
        LD BC,0FF06h
        CALL CHK
        IN A,(9Bh)
        LD BC,0FF07h
        CALL CHK
        IN A,(CTRL)
        IN A,(CTRL)
        LD BC,0008h
        CALL CHK
; 9. 256 bytes as fast as the Z-80 can, there and back
        LD HL,5000h
        CALL SETADR
        LD HL,0
        LD BC,DATA
        OTIR
        LD HL,1000h
        CALL SETADR
        LD HL,BUF
        LD BC,DATA
        INIR
        LD HL,0
        LD DE,BUF
CMP1:   LD A,(DE)
        LD B,(HL)
        LD C,09h
        CALL CHK
        INC DE
        INC L
        JR NZ,CMP1
; 10. the same bytes in page 8195, through the MMU
        LD A,3
        OUT (0B2h),A
        LD A,20h
        OUT (0B6h),A
        LD HL,0
        LD DE,9000h
CMP2:   LD A,(DE)
        LD B,(HL)
        LD C,0Ah
        CALL CHK
        INC DE
        INC L
        JR NZ,CMP2
; 11-12. a byte written through the MMU, and the one after it
        LD A,5Ah
        LD (0BFFFh),A
        LD A,0C3h
        LD (8000h),A
        LD HL,3FFFh
        CALL SETADR
        IN A,(DATA)
        LD BC,5A0Bh
        CALL CHK
        IN A,(DATA)
        LD BC,0C30Ch
        CALL CHK
; 13-15. one interrupt a frame, and none when it is not enabled
        IM 1
        IN A,(CTRL)
        LD A,1
        LD E,0A0h
        CALL SETREG
        EI
        HALT
        DI
        LD A,(COUNT)
        LD BC,010Dh
        CALL CHK
        LD A,(STAT)
        AND 80h
        LD BC,800Eh
        CALL CHK
        LD B,0
        EI
WAIT2:  DJNZ WAIT2
        DI
        LD A,(COUNT)
        LD BC,010Fh
        CALL CHK
; the display on, with a dark blue backdrop
        LD A,7
        LD E,14h
        CALL SETREG
        LD A,1
        LD E,0C0h
        CALL SETREG
        JP FINISH
        END
