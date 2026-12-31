; tek_sys.asm -- Z-80 program for sim/tek4014/tb_tek_sys.vhd: writes the bytes of STREAM
; (made by test_sys.py) to the video terminal as fast as its status allows, and puts what
; comes back at REPLY.  Runs from the block RAM's first page.
; Results (watched on the block RAM's write bus): 0900h = 0AAh at the end.

        .Z80
        ASEG

DONE    EQU 0900h
REPLY   EQU 0910h
STATUS  EQU 80h
DATA    EQU 81h

        ORG 0000h
        LD SP,0A00h
        LD HL,STREAM
        LD BC,LENGTH
        LD DE,REPLY
NEXT:   IN A,(STATUS)
        RRCA                    ; bit 0: a byte has come
        JR NC,ROOM
        EX AF,AF'
        IN A,(DATA)
        LD (DE),A
        INC DE
        EX AF,AF'
ROOM:   RRCA                    ; bit 1: there is room for one
        JR NC,NEXT
        LD A,(HL)
        INC A                   ; 0FFh: wait until FIRST bytes have come
        JR Z,PAUSE
        LD A,(HL)
        OUT (DATA),A
        INC HL
        DEC BC
        LD A,B
        OR C
        JR NZ,NEXT
        JR REST
PAUSE:  LD A,E
        CP LOW (REPLY+FIRST)
        JR NZ,NEXT
        INC HL
        DEC BC
        JR NEXT
; the other answers: EXPECT bytes in all, and no more for about 1 ms
REST:   LD HL,REPLY+EXPECT
        OR A
        SBC HL,DE
        JR Z,QUIET
        IN A,(STATUS)
        RRCA
        JR NC,REST
        IN A,(DATA)
        LD (DE),A
        INC DE
        JR REST
QUIET:  LD BC,0
WAIT:   IN A,(STATUS)
        RRCA
        JR NC,NONE
        IN A,(DATA)
        LD (DE),A
        INC DE
        JR QUIET
NONE:   DJNZ WAIT
        INC C
        LD A,C
        CP 2
        JR NZ,WAIT
        LD A,0AAh
        LD (DONE),A
        DI
        HALT

        INCLUDE stream.inc

        END
