; ============================================================================
; tekdemo.asm - demo of the video terminal's Tektronix 4014 mode (doc/TEK4014_DESIGN.md)
; ----------------------------------------------------------------------------
; Build:  make -C testing      -> tekdemo.com
; Run:    TEKDEMO under RomWBW's CP/M, at the video terminal.  It uses nothing but
;         the console (BDOS function 6) and the MrZ80's millisecond counter.
;
; A menu on the 4014: a plot; the beams, with a cube that is written through; a sketch
; pad with the crosshair; three pictures of a battle computer; or all but the sketch pad
; in turn.  Esc or Ctrl-C goes back to the menu, and from there to CP/M.
;
; The pictures are made by tekpics.py: 0FFh ends one, and 0FEh comes after the last of
; several.
; ============================================================================

        .Z80
        CSEG

BDOS    EQU     0005h
MSEC    EQU     0C4h            ; BenchTimer, channel 1: a write latches the milliseconds
ESC     EQU     1Bh
CTRLC   EQU     03h
GS      EQU     1Dh             ; Graph mode: the first address moves the beam, the next one draws
US      EQU     1Fh             ; Alpha mode
SECONDS EQU     1000
CUBEMS  EQU     32              ; from one cube to the next: less than two frames, or it flickers

START:  LD      (OLDSP),SP
        LD      SP,STACK
        LD      HL,T_HELLO
        CALL    PRINT
DRAIN:  CALL    KEY             ; what was typed too early is not an answer
        OR      A
        JR      NZ,DRAIN
        LD      HL,T_ENTER      ; to the 4014, and where is its beam?
        CALL    PRINT
        CALL    REPLY
        LD      A,(ANSWER)      ; a status byte is 3xh, and a place follows
        AND     0F0h
        CP      30h
        JR      NZ,NONE
        LD      A,B
        CP      5
        JR      NC,MENU
NONE:   LD      HL,T_NONE
        JR      BYE

MENU:   XOR     A
        LD      (SHOW),A
        LD      HL,P_MENU
        CALL    PRINT
CHOICE: CALL    GETKEY
        CALL    ISESC
        LD      HL,T_BYE
        JR      Z,BYE
        LD      DE,MENU         ; where the parts return to
        PUSH    DE
        CP      '1'
        JP      Z,PLOT
        CP      '2'
        JP      Z,BEAMS
        CP      '3'
        JP      Z,SKETCH
        CP      '4'
        JP      Z,BATTLE
        POP     DE
        CP      ' '
        JR      NZ,CHOICE

        LD      (SHOW),A
ALL:    CALL    PLOT
        CALL    ISESC
        JR      Z,MENU
        CALL    BEAMS
        CALL    ISESC
        JR      Z,MENU
        CALL    BATTLE
        CALL    ISESC
        JR      Z,MENU
        JR      ALL

BYE:    PUSH    HL
        LD      HL,T_LEAVE
        CALL    PRINT
        POP     HL
        CALL    PRINT
        LD      SP,(OLDSP)
        RET

; ---- the parts.  Each returns with A = the key that ended it, or 0 ----------------------

PLOT:   LD      HL,P_PLOT
        CALL    PRINT
; the picture stays until a key, or for 8 seconds if all are shown in turn
HOLD:   LD      A,(SHOW)
        OR      A
        JP      Z,GETKEY
        LD      DE,8*SECONDS
        JP      WAITKEY

BEAMS:  LD      HL,P_BEAMS
        CALL    PRINT
        LD      HL,400          ; cubes, if all are shown in turn
        LD      (COUNT),HL
        LD      HL,P_CUBES
        LD      (CUBE),HL
TURN:   CALL    MS              ; the time to draw the next one?
        LD      DE,(LAST)
        PUSH    HL
        OR      A
        SBC     HL,DE
        LD      DE,CUBEMS
        OR      A
        SBC     HL,DE
        POP     HL
        JR      C,TURN
        LD      (LAST),HL
        LD      HL,T_THRU
        CALL    PRINT
        LD      HL,(CUBE)
        CALL    PRINT           ; HL: behind it
        LD      (NEXT),HL
        LD      HL,T_NORM
        CALL    PRINT
        CALL    KEY
        CP      ' '
        CALL    Z,GETKEY        ; it stops until the next key
        CP      ' '
        JR      Z,GOON
        CALL    ISESC
        RET     Z
        AND     0DFh
        CP      'S'
        JR      Z,STORE
        CP      'R'
        JR      Z,BEAMS
        LD      B,A
        LD      A,(SHOW)
        OR      A
        JR      Z,GOON
        LD      A,B
        OR      A
        RET     NZ              ; any other key: the next part
        LD      HL,(COUNT)
        DEC     HL
        LD      (COUNT),HL
        LD      A,H
        OR      L
        RET     Z
GOON:   LD      HL,(NEXT)
        LD      A,(HL)
        CP      0FEh
        JR      NZ,KEEP
        LD      HL,P_CUBES
KEEP:   LD      (CUBE),HL
        JR      TURN
STORE:  LD      HL,(CUBE)
        CALL    PRINT
        JR      GOON

; In GIN mode the 4014 answers a key or a mouse button with the key, X and Y in 5 bits
; each, high part first, and CR
SKETCH: LD      HL,P_SKETCH
        CALL    PRINT
        XOR     A
        LD      (PEN),A
AIM:    LD      HL,T_GIN
        CALL    PRINT
        CALL    GETKEY
        LD      HL,ANSWER
        LD      (HL),A
        INC     HL
        LD      B,1
        CALL    REST
        LD      A,(ANSWER)
        CALL    ISESC
        RET     Z
        LD      C,A
        LD      A,B
        CP      5
        JR      C,AIM           ; no place came with it
        LD      A,C
        CP      0Dh
        JR      Z,WHERE
        CP      ' '
        JR      Z,LINE
        JR      C,AIM
        AND     0DFh
        CP      'L'
        JR      Z,LINE
        CP      'M'
        JR      Z,MOVE
        CP      'R'
        JR      Z,SKETCH
        CALL    HERE            ; any other key: this character, here
        LD      A,(ANSWER)
        CALL    PUT
        JR      AIM

MOVE:   XOR     A               ; a new line begins here, with a dot
        LD      (PEN),A
LINE:   LD      A,GS
        CALL    PUT
        LD      A,(PEN)
        OR      A
        LD      HL,ANSWER+1
        JR      Z,DOT
        LD      HL,FROM
DOT:    CALL    ADDR
        LD      HL,ANSWER+1
        CALL    ADDR
        LD      HL,ANSWER+1     ; the next line begins where this one ends
        LD      DE,FROM
        LD      BC,4
        LDIR
        LD      A,1
        LD      (PEN),A
        LD      A,US
        CALL    PUT
        JP      AIM

WHERE:  CALL    HERE            ; writes the position as two numbers
        LD      HL,ANSWER+1
        CALL    NUMBER
        LD      A,','
        CALL    PUT
        LD      HL,ANSWER+3
        CALL    NUMBER
        JP      AIM

; the beam to the crosshair's place, then Alpha mode
HERE:   LD      A,GS
        CALL    PUT
        LD      HL,ANSWER+1
        CALL    ADDR
        LD      A,US
        JP      PUT

; HL -> high X, low X, high Y, low Y of an answer: sends them as an address, Y first
ADDR:   INC     HL
        INC     HL
        LD      A,(HL)          ; high Y stays 20h + 5 bits
        CALL    PUT
        INC     HL
        LD      A,(HL)
        ADD     A,40h           ; low Y: 60h + 5 bits
        CALL    PUT
        DEC     HL
        DEC     HL
        DEC     HL
        LD      A,(HL)
        CALL    PUT             ; high X: 20h + 5 bits
        INC     HL
        LD      A,(HL)
        ADD     A,20h           ; low X: 40h + 5 bits
        JP      PUT

; HL -> high and low part: prints high * 32 + low
NUMBER: LD      A,(HL)
        AND     1Fh
        INC     HL
        LD      E,(HL)
        LD      L,A
        LD      H,0
        ADD     HL,HL
        ADD     HL,HL
        ADD     HL,HL
        ADD     HL,HL
        ADD     HL,HL
        LD      A,E
        AND     1Fh
        OR      L
        LD      L,A
        LD      C,0             ; 1 after the first digit that is not 0
        LD      DE,1000
        CALL    DIGIT
        LD      DE,100
        CALL    DIGIT
        LD      DE,10
        CALL    DIGIT
        LD      A,L
        ADD     A,'0'
        JP      PUT
DIGIT:  LD      B,'0'-1
LESS:   INC     B
        OR      A
        SBC     HL,DE
        JR      NC,LESS
        ADD     HL,DE
        LD      A,B
        CP      '0'
        JR      NZ,SHOWIT
        INC     C
        DEC     C
        RET     Z
SHOWIT: LD      C,1
        JP      PUT

BATTLE: LD      HL,P_BATTLE
SCENE:  LD      A,1             ; two bytes in a millisecond, so that one can watch
        LD      (SLOW),A
        CALL    DRAW
        CALL    ISESC
        RET     Z
        PUSH    HL
        CALL    HOLD
        POP     HL
        CALL    ISESC
        RET     Z
        LD      A,(HL)
        CP      0FEh
        JR      NZ,SCENE
        XOR     A
        RET

; like PRINT, but slowly; a key switches to full speed and back.  -> A = Esc if that was pressed
DRAW:   LD      A,(HL)
        INC     HL
        CP      0FFh
        RET     Z
        CALL    PUT
        LD      A,(HL)
        CP      0FFh
        JR      Z,DRAW
        INC     HL
        CALL    PUT
        CALL    KEY
        CALL    ISESC
        RET     Z
        OR      A
        LD      A,(SLOW)
        JR      Z,SAME
        XOR     1
        LD      (SLOW),A
SAME:   OR      A
        JR      Z,DRAW
        PUSH    HL
TICK:   CALL    MS
        LD      A,(LAST)
        CP      L
        JR      Z,TICK
        LD      (LAST),HL
        POP     HL
        JR      DRAW

; ---- console and time ---------------------------------------------------------------

; Z if A is Esc or Ctrl-C
ISESC:  CP      ESC
        RET     Z
        CP      CTRLC
        RET

; the 4014's answer: waits up to a second for it.  -> B = its length, and it is at ANSWER
REPLY:  XOR     A
        LD      (ANSWER),A
        LD      HL,ANSWER
        LD      B,0
        LD      DE,1*SECONDS
        JR      MORE
; what follows a key at once, at most to the length of an answer
REST:   LD      DE,100
MORE:   CALL    WAITKEY
        OR      A
        RET     Z
        LD      (HL),A
        INC     HL
        INC     B
        LD      A,B
        CP      6
        RET     Z
        JR      REST

; A = a key; waits for it
GETKEY: CALL    KEY
        OR      A
        JR      Z,GETKEY
        RET

; A = a key, or 0 after DE milliseconds without one
WAITKEY:
        PUSH    HL
        PUSH    BC
        CALL    MS
        LD      B,H
        LD      C,L
WAITING:
        CALL    KEY
        OR      A
        JR      NZ,GOTIT
        CALL    MS
        OR      A
        SBC     HL,BC           ; modulo 65536
        OR      A
        SBC     HL,DE
        LD      A,0
        JR      C,WAITING
GOTIT:  POP     BC
        POP     HL
        RET

; HL = milliseconds
MS:     OUT     (MSEC),A
        IN      A,(MSEC)
        LD      L,A
        IN      A,(MSEC+1)
        LD      H,A
        RET

; A = a key, or 0
KEY:    PUSH    HL
        PUSH    DE
        PUSH    BC
        LD      C,6
        LD      E,0FFh
        CALL    BDOS
        POP     BC
        POP     DE
        POP     HL
        RET

PRINT:  LD      A,(HL)          ; to 0FFh; HL is behind it then
        INC     HL
        CP      0FFh
        RET     Z
        CALL    PUT
        JR      PRINT

PUT:    PUSH    HL
        PUSH    DE
        PUSH    BC
        LD      C,6
        LD      E,A
        CALL    BDOS
        POP     BC
        POP     DE
        POP     HL
        RET

; ---- texts, pictures, variables --------------------------------------------------------

T_HELLO:
        DB      'TEKDEMO 1.0 draws on the Tektronix 4014 screen of the video terminal.',0Dh,0Ah
        DB      'Shift-Home shows that screen, and this one again.',0Dh,0Ah,0FFh
T_ENTER:
        DB      ESC,'[?38h',ESC,05h,0FFh
T_LEAVE:
        DB      ESC,'[?38l',0FFh
T_BYE:  DB      'Shift-Home shows the last picture again.',0Dh,0Ah,0FFh
T_NONE: DB      'No Tektronix 4014 answers at this console.  Run TEKDEMO at the MrZ80''s own screen',0Dh,0Ah
        DB      'and keyboard, with a core that has the 4014.',0Dh,0Ah,0FFh
T_THRU: DB      ESC,'p',0FFh
T_NORM: DB      ESC,'`',0FFh
T_GIN:  DB      ESC,'8',ESC,1Ah,0FFh

        INCLUDE tekdemo.inc

OLDSP:  DW      0
SHOW:   DB      0               ; all parts in turn
SLOW:   DB      0
PEN:    DB      0               ; there is a last point
LAST:   DW      0               ; milliseconds
COUNT:  DW      0
CUBE:   DW      0
NEXT:   DW      0
ANSWER: DS      6
FROM:   DS      4
        DS      128
STACK:
        END     START
