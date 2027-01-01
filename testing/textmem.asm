; textmem.asm -- shows mistakes of the memory of the video terminal's text (boot image, ports 80h/81h).
; A wrong or old character stands out, because the characters of a line run on from one to the next, and
; each line begins one character further on than the line above it.
;   1  500 numbered lines at full speed, each in a color of its own
;   2  the rows of a table, over and over: a row is written, and at once a '>' is inserted at its
;      left end.  The terminal must read the row it has just written, for it has moved another
;      one before.  All passes but the last use other characters.
;   3  a frame that is protected, letters inside it, and an erase that leaves the frame alone,
;      over and over.  In the end there is the frame only.
;   L  all of them, in both widths in turn, until a key is pressed.  This starts by itself if no
;      key comes for some seconds after the program was loaded.
;   W  80 or 132 columns
; test_textmem.py runs it in an emulator.
        .Z80
PASSES  EQU 100                 ; of test 2
ERASES  EQU 100                 ; of test 3
LETTERS EQU 94                  ; 21h to 7Eh
        ORG 0
        DI
        LD SP,0FF00h
        LD HL,MTEXT
        CALL PRINT
        LD B,24
        LD DE,0
WAIT:   IN A,(80h)              ; 48 T-states each: 8 s at 10 MHz, 3 s at 25 MHz
        RRCA
        JR C,CHOOSE
        DEC DE
        LD A,D
        OR E
        JR NZ,WAIT
        DJNZ WAIT
        JR ROUND
MENU:   LD HL,MTEXT
        CALL PRINT
CHOOSE: CALL GET
        CP '1'
        JR Z,ONE
        CP '2'
        JR Z,TWO
        CP '3'
        JR Z,THREE
        AND 0DFh
        CP 'W'
        JR Z,WIDER
        CP 'L'
        JR NZ,CHOOSE
ROUND:  CALL SCROLL
        CALL EDIT
        CALL ERASE
        CALL WIDEN
        JR ROUND
ONE:    CALL SCROLL
        JR DONE
TWO:    CALL EDIT
        JR DONE
THREE:  CALL ERASE
DONE:   LD HL,KTEXT
        CALL PRINT
        CALL GET
        JR MENU
WIDER:  CALL WIDEN
        JR MENU

WIDEN:  LD A,(WIDTH)            ; 80 <-> 132
        XOR 80 XOR 132
        LD (WIDTH),A
        LD HL,NARROW
        CP 80
        JR Z,PRINT
        LD HL,WIDE
        JR PRINT

; ---- 1 -----------------------------------------------------------------------------------------
SCROLL: LD HL,1
        LD (LINE),HL
        LD HL,CLEAR
        CALL PRINT
        LD BC,500
S1:     PUSH BC
        LD HL,(LINE)
        PUSH HL
        LD DE,7                 ; color 1 to 7
        CALL MODULO
        LD A,L
        ADD A,'1'
        LD (COLOR),A
        LD HL,CTEXT
        CALL PRINT
        POP HL
        PUSH HL
        CALL NUMBER
        LD A,' '
        CALL PUT
        POP HL
        INC HL
        LD (LINE),HL
        LD DE,LETTERS
        CALL MODULO
        LD C,L
        LD A,(WIDTH)
        SUB 5
        LD B,A
        CALL RUN                ; up to the last column
        LD HL,NEWLIN
        CALL PRINT
        CALL STOP
        POP BC
        DEC BC
        LD A,B
        OR C
        JR NZ,S1
        RET

; ---- 2 -----------------------------------------------------------------------------------------
EDIT:   LD HL,ETEXT
        CALL PRINT
        LD A,PASSES
E1:     LD (PASS),A
        LD A,3                  ; rows 3 to 22
E2:     LD (ROW),A
        CALL GOTO
        LD A,(PASS)             ; 1 in the last pass
        DEC A
        LD L,A
        LD A,(ROW)
        ADD A,L
        LD L,A
        LD H,0
        LD DE,LETTERS
        CALL MODULO
        LD C,L
        LD A,(WIDTH)
        DEC A
        LD B,A
        CALL RUN
        LD A,(ROW)
        CALL GOTO
        LD HL,INSERT
        CALL PRINT
        CALL STOP
        LD A,(ROW)
        INC A
        CP 23
        JR NZ,E2
        LD A,(PASS)
        DEC A
        JR NZ,E1
        RET

; ---- 3 -----------------------------------------------------------------------------------------
ERASE:  LD HL,PTEXT
        CALL PRINT
        LD A,3
        CALL BAR
        LD A,4
R1:     LD (ROW),A
        CALL GOTO
        LD A,'#'
        CALL PUT
        LD HL,RIGHT             ; far to the right: the last column
        CALL PRINT
        LD A,'#'
        CALL PUT
        LD A,(ROW)
        INC A
        CP 22
        JR NZ,R1
        CALL BAR
        LD HL,OPEN
        CALL PRINT
        LD A,ERASES
R2:     LD (PASS),A
        LD A,4
R3:     LD (ROW),A
        CALL GOTO
        LD A,1Bh                ; one to the right, behind the frame
        CALL PUT
        LD A,'['
        CALL PUT
        LD A,'C'
        CALL PUT
        LD A,(PASS)
        AND 3Fh
        LD C,A
        LD A,(WIDTH)
        SUB 2
        LD B,A
        CALL RUN
        LD A,(ROW)
        ADD A,5                 ; rows 4, 9, 14 and 19
        CP 22
        JR C,R3
        LD HL,DECSED
        CALL PRINT
        CALL STOP
        LD A,(PASS)
        DEC A
        JR NZ,R2
        LD HL,ETEXT2
        JP PRINT

BAR:    CALL GOTO               ; row A full of #
        LD A,(WIDTH)
        LD B,A
B1:     LD A,'#'
        CALL PUT
        DJNZ B1
        RET

; ---- the rest ------------------------------------------------------------------------------------
STOP:   IN A,(80h)              ; a key ends everything
        RRCA
        RET NC
        IN A,(81h)
        LD SP,0FF00h
        LD HL,CALM
        CALL PRINT
        JP MENU

RUN:    LD A,C                  ; B characters, the first is number C
        ADD A,21h
        CALL PUT
        INC C
        LD A,C
        CP LETTERS
        JR C,RUN1
        LD C,0
RUN1:   DJNZ RUN
        RET

GOTO:   LD L,A                  ; row A, column 1
        LD H,0
        PUSH HL
        LD A,1Bh
        CALL PUT
        LD A,'['
        CALL PUT
        POP HL
        CALL NUMBER
        LD A,'H'
        JR PUT

NUMBER: LD DE,1000              ; HL, 4 digits
        CALL DIGIT
        LD DE,100
        CALL DIGIT
        LD DE,10
        CALL DIGIT
        LD DE,1
DIGIT:  LD A,'0'-1
D1:     INC A
        OR A
        SBC HL,DE
        JR NC,D1
        ADD HL,DE
        JR PUT

MODULO: OR A                    ; HL mod DE
        SBC HL,DE
        JR NC,MODULO
        ADD HL,DE
        RET

PRINT:  LD A,(HL)               ; to 0
        INC HL
        OR A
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

MTEXT:  DB 1Bh,'[2J',1Bh,'[HText memory test',0Dh,0Ah,0Ah
        DB '1  500 numbered lines',0Dh,0Ah
        DB '2  A table, every row with a > inserted at its left end',0Dh,0Ah
        DB '3  A protected frame that stays when everything else is erased',0Dh,0Ah
        DB 'L  All of them, in both widths, until a key is pressed',0Dh,0Ah
        DB 'W  80 or 132 columns',0Dh,0Ah,0Ah
        DB 'The characters of a line run on from one to the next, and each line begins',0Dh,0Ah
        DB 'one further on than the line above it.  Anything else is a mistake.',0Dh,0Ah,0Ah,0
KTEXT:  DB 1Bh,'[99;1HAny key',0       ; the last row
CLEAR:  DB 1Bh,'[2J',1Bh,'[H',0
CTEXT:  DB 1Bh,'[3'
COLOR:  DB '1m',0
NEWLIN: DB 1Bh,'[m',0Dh,0Ah,0
ETEXT:  DB 1Bh,'[2J',1Bh,'[HA > at the left end, then characters that run on.  In the end each row begins one further on.',0
INSERT: DB 1Bh,'[4h>',1Bh,'[4l',0
PTEXT:  DB 1Bh,'[2J',1Bh,'[HThe frame must stay.',1Bh,'[1"q',0
RIGHT:  DB 1Bh,'[999C',0
OPEN:   DB 1Bh,'["q',0
DECSED: DB 1Bh,'[?2J',0
ETEXT2: DB 1Bh,'[HThere is a frame, and nothing in it.',0
CALM:   DB 1Bh,'[4l',1Bh,'["q',1Bh,'[m',0
NARROW: DB 1Bh,'[?3l',0
WIDE:   DB 1Bh,'[?3h',0
WIDTH:  DB 80
PASS:   DB 0
ROW:    DB 0
LINE:   DW 0
        END
