; tekgin.asm -- a sketch pad: draws on the 4014 where its crosshair is (boot image, ports 80h/81h).
; In GIN mode the 4014 answers a key or a mouse button with 6 bytes: the key, then X and Y in
; 5 bits each, high part first, and CR.
        .Z80
        ORG 0
        DI
        LD SP,0FF00h
START:  LD HL,HELP
        CALL PRINT
        XOR A
        LD (PEN),A
LOOP:   LD HL,GIN               ; the crosshair, please
        CALL PRINT
        LD HL,ANSWER
        LD B,6
READ:   CALL GET
        LD (HL),A
        INC HL
        DJNZ READ
        LD A,(ANSWER)
        CP 1Bh
        JR Z,LEAVE
        CP 'r'
        JR Z,START
        CP 'm'
        JR Z,MOVE
        CP 'l'
        JR Z,LINE
        CP ' '
        JR Z,LINE
        CP 0Dh
        JR Z,WHERE
        PUSH AF                 ; any other key: this character, here
        CALL HERE
        POP AF
        CALL PUT
        JR LOOP

MOVE:   XOR A                   ; a new line begins here, with a dot
        LD (PEN),A
LINE:   LD A,1Dh                ; GS: the first address moves the beam, the next one draws
        CALL PUT
        LD A,(PEN)
        OR A
        LD HL,ANSWER+1
        JR Z,DOT
        LD HL,LAST
DOT:    CALL ADDR
        LD HL,ANSWER+1
        CALL ADDR
        LD HL,ANSWER+1          ; the next line begins where this one ends
        LD DE,LAST
        LD BC,4
        LDIR
        LD A,1
        LD (PEN),A
        LD A,1Fh
        CALL PUT
        JP LOOP

WHERE:  CALL HERE               ; writes the position as two numbers
        LD HL,ANSWER+1
        CALL NUMBER
        LD A,','
        CALL PUT
        LD HL,ANSWER+3
        CALL NUMBER
        JP LOOP

LEAVE:  LD HL,TEXT
        CALL PRINT
        CALL GET
        JP START

; the beam to the crosshair's place, then Alpha mode
HERE:   LD A,1Dh
        CALL PUT
        LD HL,ANSWER+1
        CALL ADDR
        LD A,1Fh
        JP PUT

; HL -> high X, low X, high Y, low Y of an answer: sends them as an address, Y first
ADDR:   INC HL
        INC HL
        LD A,(HL)               ; high Y stays 20h + 5 bits
        CALL PUT
        INC HL
        LD A,(HL)
        ADD A,40h               ; low Y: 60h + 5 bits
        CALL PUT
        DEC HL
        DEC HL
        DEC HL
        LD A,(HL)
        CALL PUT                ; high X: 20h + 5 bits
        INC HL
        LD A,(HL)
        ADD A,20h               ; low X: 40h + 5 bits
        JP PUT

; HL -> high and low part: prints high * 32 + low
NUMBER: LD A,(HL)
        AND 1Fh
        INC HL
        LD E,(HL)
        LD L,A
        LD H,0
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        ADD HL,HL
        LD A,E
        AND 1Fh
        OR L
        LD L,A
        LD C,0                  ; 1 after the first digit that is not 0
        LD DE,1000
        CALL DIGIT
        LD DE,100
        CALL DIGIT
        LD DE,10
        CALL DIGIT
        LD A,L
        ADD A,'0'
        JP PUT
DIGIT:  LD B,'0'-1
LESS:   INC B
        OR A
        SBC HL,DE
        JR NC,LESS
        ADD HL,DE
        LD A,B
        CP '0'
        JR NZ,SHOW
        INC C
        DEC C
        RET Z
SHOW:   LD C,1
        JP PUT

PRINT:  LD A,(HL)               ; to 0FFh
        INC A
        RET Z
        DEC A
        CALL PUT
        INC HL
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

HELP:   DB 1Bh,'[?38h',1Bh,0Ch,1Bh,'`',1Bh,'9'
        DB 'Sketch pad: move the crosshair with the mouse or cursor keys (Shift: 10 dots)',0Dh,0Ah
        DB 1Bh,':'
        DB 'left button, l, space: a line to here    middle button, m: begin a new line    right button, r: erase',0Dh,0Ah
        DB 'Enter: write the position    Esc: the text screen    other keys: write the character',0FFh
GIN:    DB 1Bh,'8',1Bh,1Ah,0FFh
TEXT:   DB 1Bh,'[?38l',0Dh,0Ah,'This is the text screen.  Shift-Home shows the drawing, any key starts a new one.',0Dh,0Ah,0FFh
PEN:    DB 0
ANSWER: DS 6
LAST:   DS 4
        END
