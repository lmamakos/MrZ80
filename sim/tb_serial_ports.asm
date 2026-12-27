; tb_serial_ports.asm -- Z-80 program for sim/tb_serial_ports.vhd: the two serial
; ports at $82/$83 and $84/$85.
;
; It looks for an ACIA at each address the way RomWBW does (0900h and 0901h: 0AAh
; if found), then answers what it receives: the character plus 1 at $82, plus 2
; at $84.  Receive is by interrupt; the interrupts are counted at 0902h.  A character
; '?' is answered with the status of the other port instead.
;
; Assemble: tools/z80asm.sh -o <base> sim/tb_serial_ports.asm  (sim/run_serial_ports.sh)

        .Z80
        ASEG

        ORG 0000h
        JP START

        ORG 0038h
        PUSH AF
        LD A,(0902h)
        INC A
        LD (0902h),A
        LD C,82h
        LD D,1
        CALL SERVE
        LD C,84h
        LD D,2
        CALL SERVE
        POP AF
        EI
        RETI

SERVE:  IN A,(C)
        RRA
        RET NC
        INC C
        IN E,(C)
        DEC C
        LD A,E
        CP '?'
        JR NZ,PLAIN
        LD A,C
        XOR 06h                 ; 82h <-> 84h
        LD B,C
        LD C,A
        IN E,(C)
        LD C,B
        JR SEND
PLAIN:  ADD A,D
        LD E,A
SEND:   IN A,(C)
        AND 2
        JR Z,SEND
        INC C
        OUT (C),E
        DEC C
        JR SERVE

DETECT: LD A,3
        OUT (C),A
        IN A,(C)
        OR A
        JR NZ,NONE
        LD A,2
        OUT (C),A
        IN A,(C)
        AND 0Eh
        CP 2
        JR NZ,NONE
        LD A,0AAh
        RET
NONE:   LD A,0FFh
        RET

START:  DI
        LD SP,0A00h
        IM 1
        XOR A
        LD (0902h),A
        LD C,82h
        CALL DETECT
        LD (0900h),A
        LD C,84h
        CALL DETECT
        LD (0901h),A
        LD A,96h                ; receive interrupt, 8N1
        OUT (82h),A
        OUT (84h),A
        EI
WAIT:   HALT
        JR WAIT
        END
