; tb_indicators.asm -- Z-80 program for sim/tb_indicators.vhd: the title line's
; indicator registers $A8-$AA and the output latches $F8-$FF, through the real address
; decoding.  The bench looks for the latches' values on the capture chain.
; Results (watched on the block-RAM write bus): 0900h = code of the first failing
; check or 0, 0901h = 0AAh at the end, 0902h got, 0903h want.
; Assemble: tools/z80asm.sh -o <base> sim/tb_indicators.asm  (sim/run_indicators.sh)

        .Z80
        ASEG

FAIL    EQU 0900h
DONE    EQU 0901h
GOT     EQU 0902h
WANT    EQU 0903h

INDEX   EQU 0A8h
POSLO   EQU 0A9h
POSHI   EQU 0AAh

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
        EI                      ; lights IFF1 and IFF2
        HALT
        JR $

START:  DI
        LD SP,0A00h
        XOR A
        LD (FAIL),A
; the output latches: $F8-$FF get 81h, 42h, 24h, 18h, 0C3h, 3Ch, 5Ah, 0A5h
        LD HL,LATCHV
        LD BC,08F8h
LATCH1: LD A,(HL)
        OUT (C),A
        INC HL
        INC C
        DJNZ LATCH1
; writes to other ports whose numbers differ in one bit must not reach them
        XOR A
        OUT (0F0h),A
        OUT (0F7h),A
        OUT (0E8h),A
        OUT (0EFh),A
        OUT (078h),A
        OUT (07Fh),A

; 1-5. after a reset: indicator 0 selected; 0 shows position 7, 8 shows 303
        IN A,(INDEX)
        LD BC,0001h
        CALL CHK
        IN A,(POSLO)
        LD BC,0702h
        CALL CHK
        IN A,(POSHI)
        LD BC,0003h
        CALL CHK
        LD A,8
        OUT (INDEX),A
        IN A,(POSLO)
        LD BC,2F04h
        CALL CHK
        IN A,(POSHI)
        LD BC,0105h
        CALL CHK

; 6-9. positions 268, 269 (IFF1, IFF2) and 300 (cache hits: none at 10 MHz) for 8 to 10
        LD A,0Ch
        OUT (POSLO),A
        LD A,1
        OUT (POSHI),A
        LD A,0Dh
        OUT (POSLO),A
        LD A,1
        OUT (POSHI),A
        LD A,2Ch
        OUT (POSLO),A
        LD A,1
        OUT (POSHI),A
        IN A,(INDEX)
        LD BC,0B06h
        CALL CHK
        LD A,9
        OUT (INDEX),A
        IN A,(POSLO)
        LD BC,0D07h
        CALL CHK
        IN A,(POSHI)
        LD BC,0108h
        CALL CHK
        IN A,(INDEX)            ; reading does not move on
        LD BC,0909h
        CALL CHK

; 10. after 15 comes 0
        LD A,0Fh
        OUT (INDEX),A
        LD A,3
        OUT (POSHI),A
        IN A,(INDEX)
        LD BC,000Ah
        CALL CHK

; 11-13. the reserved ports, and the panel's own window next door
        IN A,(0ABh)
        LD BC,000Bh
        CALL CHK
        IN A,(0A0h)
        LD BC,400Ch
        CALL CHK
        IN A,(0A2h)
        LD BC,000Dh
        CALL CHK

; 14. indicator 11 shows position 367, bit 0 of the latch at $FF
        LD A,11
        OUT (INDEX),A
        LD A,6Fh
        OUT (POSLO),A
        IN A,(POSLO)
        LD BC,6F0Eh
        CALL CHK

; 20h-27h. reading $F8-$FF gives the bench's switches, not the latches, and leaves
; the latches alone
        LD HL,SENSEV
        LD C,0F8h
SENSE1: LD B,(HL)
        IN A,(C)
        LD D,C
        LD E,A
        LD A,C
        SUB 0D8h                ; check number
        LD C,A
        LD A,E
        CALL CHK
        LD C,D
        INC HL
        INC C
        JR NZ,SENSE1
        JP FINISH

LATCHV: DB 81h,42h,24h,18h,0C3h,3Ch,5Ah,0A5h
SENSEV: DB 0,0,0,77h,11h,22h,33h,44h
        END
