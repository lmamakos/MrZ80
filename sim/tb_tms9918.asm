; tb_tms9918.asm -- Z-80 program for sim/tb_tms9918_sys.vhd: the TMS9918A through the real
; address decoding, beside the bitmap graphics page: which of the two is shown, the
; memory they share, and the OSD's override, which the bench changes when PHASE is
; written.  The program runs from the block RAM's first page.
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
; 1-4. both devices are there; writing one does nothing to the other
        XOR A
        OUT (BMCTRL),A
        IN A,(BMCTRL)
        LD BC,0001h
        CALL CHK
        IN A,(CTRL)
        IN A,(CTRL)
        LD BC,0002h
        CALL CHK
        IN A,(9Ah)
        LD BC,0FF03h
        CALL CHK
        IN A,(9Bh)
        LD BC,0FF04h
        CALL CHK
; which one is shown: the bench looks at each STEP
        LD A,81h                ; 1: the bitmap
        OUT (BMCTRL),A
        LD A,1
        CALL STEP
        LD E,0C0h               ; 2: the VDP over it
        CALL VREG1
        LD A,2
        CALL STEP
        LD A,81h                ; 3: writing what is there already changes nothing
        OUT (BMCTRL),A
        LD A,3
        CALL STEP
        LD E,80h                ; 4: the VDP off, the bitmap is back
        CALL VREG1
        LD A,4
        CALL STEP
        LD E,0C0h               ; 5: both, the bitmap first off and then on: on top
        CALL VREG1
        XOR A
        OUT (BMCTRL),A
        LD A,81h
        OUT (BMCTRL),A
        LD A,5
        CALL STEP
        XOR A                   ; 6: the bitmap off, the VDP is back
        OUT (BMCTRL),A
        LD A,6
        CALL STEP
        LD A,81h                ; and the bitmap from here on, with row 56 at the top
        OUT (BMCTRL),A
        LD A,56
        OUT (0DEh),A
        LD E,80h
        CALL VREG1
; 7 rows of it that will be seen in lines 0 to 20, in one color
        XOR A
        OUT (0B2h),A
        LD A,20h
        OUT (0B6h),A
        LD A,1
        OUT (0B2h),A
        LD A,20h
        OUT (0B6h),A
        LD HL,8000h+5*320
        LD DE,8001h+5*320
        LD BC,7*320-1
        LD (HL),0E3h
        LDIR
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
; the bitmap is on the screen: read the video memory as fast as the Z-80 can meanwhile
        LD HL,1000h
        CALL SETADR
        LD A,7
        LD (PHASE),A
        LD D,8
BUSY:   LD HL,BUF
        LD BC,DATA
        INIR
        DEC D
        JR NZ,BUSY
; 16-23. the OSD's override: the bench changes it at each STEP
        LD A,80h
        OUT (0Eh),A             ; the Dazzler, too
        LD A,8                  ; only the bitmap
        CALL STEP
        IN A,(CTRL)
        LD BC,0FF10h
        CALL CHK
        IN A,(BMCTRL)
        LD BC,8111h
        CALL CHK
        LD A,9                  ; only the VDP: the bitmap page has forgotten all
        CALL STEP
        IN A,(BMCTRL)
        LD BC,0FF12h
        CALL CHK
        IN A,(CTRL)
        IN A,(CTRL)
        LD BC,0013h
        CALL CHK
        LD A,7                  ; on, with a dark blue backdrop
        LD E,14h
        CALL SETREG
        LD E,0C0h
        CALL VREG1
        LD A,10
        CALL STEP
        LD A,11                 ; off
        CALL STEP
        IN A,(BMCTRL)
        LD BC,0FF14h
        CALL CHK
        IN A,(CTRL)
        LD BC,0FF15h
        CALL CHK
        LD A,12                 ; automatic again
        CALL STEP
        IN A,(BMCTRL)
        LD BC,0016h
        CALL CHK
        IN A,(CTRL)
        IN A,(CTRL)
        LD BC,0017h
        CALL CHK
        JP FINISH

; tell the bench where the program is, and give it time to look
STEP:   LD (PHASE),A
        LD B,20
STEP1:  DJNZ STEP1
        RET
VREG1:  LD A,1
        JP SETREG
        END
