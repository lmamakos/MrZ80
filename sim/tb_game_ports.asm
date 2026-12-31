; tb_game_ports.asm -- Z-80 program for sim/tb_game_ports.vhd: the joystick ports $18-$1F and
; the floating point unit's ports $DA/$DB on the whole computer, at all three CPU speeds.
; Check codes: 1 to 8 port 18h to 1Fh, 9 port DBh before, 10 port DBh when finished,
; 11 status, 12 to 15 the bytes, 16 port DBh afterwards, 17 the ports next to them.
        .Z80
        ASEG
FAIL    EQU 0900h
DONE    EQU 0901h
GOT     EQU 0902h
WANT    EQU 0903h
SPEED   EQU 0D8h
FPD     EQU 0DAh
FPS     EQU 0DBh

        ORG 0
        LD SP,8000h
        LD D,82h                ; 25 MHz, then 16.7, then 10
SPEEDS: LD A,D
        OUT (SPEED),A
        LD HL,JOY
        LD BC,0818h             ; ports 18h to 1Fh
        LD E,1
J1:     LD A,0A5h               ; a write does nothing
        OUT (C),A
        IN A,(C)
        CALL CHECK
        INC C
        DJNZ J1
        ; the floating point unit
        LD E,9
        OUT (FPS),A
        IN A,(FPS)
        CALL CHECK              ; 01: takes a byte
        LD HL,BYTES
        LD BC,4*256+FPD
        OTIR
        LD HL,JOY+9
        IN A,(FPS)
        CALL CHECK              ; 80: finished
        PUSH DE
        PUSH HL
        LD HL,BUF
        LD BC,5*256+FPD
        INIR
        POP HL
        POP DE
        LD IX,BUF
        LD B,5
F1:     LD A,(IX+0)
        INC IX
        CALL CHECK
        DJNZ F1
        IN A,(FPS)
        CALL CHECK              ; 00: idle
        IN A,(17h)              ; nothing answers next to them
        CALL CHECK
        LD E,17
        IN A,(20h)
        CALL CHECK
        DEC D
        BIT 7,D
        JR NZ,SPEEDS
        XOR A
        LD (FAIL),A
END1:   LD A,0AAh
        LD (DONE),A
        HALT

; A against the byte at HL, for check E
CHECK:  CP (HL)
        JR NZ,BAD
        INC HL
        INC E
        RET
BAD:    LD (GOT),A
        LD A,(HL)
        LD (WANT),A
        LD A,E
        LD (FAIL),A
        JR END1

JOY:    DB 5Ah                  ; buttons, 0 = pressed: console 2 high, 1 low
        DB 0C0h,7Fh,7Fh,0D0h,0,0,0
        DB 01h                  ; port DBh
        DB 80h,80h,43h,23h,0ACh,5h,0,0FFh,0FFh
BYTES:  DB 42h,21h,0A9h,1h
BUF:    DS 5
        END
