; tekthru.asm -- write-through and defocused strokes on the 4014 (boot image, ports 80h/81h).
; PAGE is stored.  Then the pictures from CUBES on are written through, one about every 1/30 s at 25 MHz.
; Both are made by tekpics.py: 0FFh ends a picture, and 0FEh comes after the last one.
        .Z80
        ORG 0
        DI
        LD SP,0FF00h
START:  LD HL,PAGE
        CALL PRINT
        LD HL,CUBES
TURN:   LD (CUBE),HL
        LD HL,THRU
        CALL PRINT
        LD HL,(CUBE)
        CALL PRINT              ; HL: behind it
        LD A,(HL)
        CP 0FEh
        JR NZ,REST
        LD HL,CUBES
REST:   LD DE,30000             ; 26 T-states each: 31 ms.  The 4014 draws in the meantime
DELAY:  DEC DE
        LD A,D
        OR E
        JR NZ,DELAY
        IN A,(80h)
        RRCA
        JR NC,TURN
        IN A,(81h)
        AND 0DFh                ; capital letters; Space is 0
        JR NZ,OTHER
STOP:   CALL GET                ; Space: until the next key
        AND 0DFh
        JR Z,TURN
OTHER:  CP 'S'
        JR Z,STORE
        CP 'R'
        JR Z,START
        CP 1Bh
        JR NZ,TURN
        LD HL,TEXT
        CALL PRINT
        CALL GET
        JR START

STORE:  PUSH HL
        LD HL,NORMAL
        CALL PRINT
        LD HL,(CUBE)
        CALL PRINT
        POP HL
        JR TURN

PRINT:  LD A,(HL)               ; to 0FFh
        INC HL
        CP 0FFh
        RET Z
        CALL PUT
        JR PRINT
PUT:    PUSH AF
ROOM:   IN A,(80h)
        AND 2
        JR Z,ROOM
        POP AF
        OUT (81h),A
        RET
GET:    IN A,(80h)
        RRCA
        JR NC,GET
        IN A,(81h)
        RET

THRU:   DB 1Bh,'p',0FFh
NORMAL: DB 1Bh,'`',0FFh
TEXT:   DB 1Bh,'[?38l',0Dh,0Ah,'This is the text screen.  Any key starts again.',0Dh,0Ah,0FFh
CUBE:   DW 0
        INCLUDE tekthru.inc
        END
