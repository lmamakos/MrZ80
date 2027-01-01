; ============================================================================
; tekdemo.asm - demo of the video terminal's Tektronix 4014 mode (doc/TEK4014_DESIGN.md)
; ----------------------------------------------------------------------------
; Build:  make -C testing      -> tekdemo.com
; Run:    TEKDEMO [files]  under RomWBW's CP/M, at the video terminal.  It uses the
;         console (BDOS function 6), the MrZ80's millisecond counter, files with the type
;         TEK and, if it is there, the floating point unit.
;
; A menu on the 4014: a plot; the beams, with a cube that is written through; a sketch
; pad with the crosshair; a battle computer, in files of its own; a gallery of surfaces;
; equations that are computed while one watches; the pictures in files; or all but the
; sketch pad in turn.  Esc or Ctrl-C goes back to the menu, and from there to CP/M.
;
; The pictures are made by tekpics.py: 0FFh ends one, and 0FEh comes after the last of
; several.  80h and 81h begin a path in them; packed() there explains the bytes.
;
; A TEK file has the bytes for a 4014, as gnuplot writes them for "set terminal xterm".
; ============================================================================

        .Z80
        CSEG

BDOS    EQU     0005h
MSEC    EQU     0C4h            ; BenchTimer, channel 1: a write latches the milliseconds
FPD     EQU     0DAh            ; the floating point unit: command and numbers, status and result
FPS     EQU     0DBh            ; a write begins an operation
ADD_    EQU     1               ; its commands
SUB_    EQU     2
MUL_    EQU     3
DIV_    EQU     4
INT_    EQU     7               ; to the nearest integer
ESC     EQU     1Bh
CTRLC   EQU     03h
GS      EQU     1Dh             ; Graph mode: the first address moves the beam, the next one draws
US      EQU     1Fh             ; Alpha mode
SECONDS EQU     1000
CUBEMS  EQU     32              ; from one cube to the next: less than two frames, or it flickers
MAXFILE EQU     64
COLS    EQU     181             ; the waves: points in a row, and rows
ROWS    EQU     62

; one operation with single precision numbers: result = left op right
FP      MACRO   OP,LEFT,RIGHT,RESULT
        CALL    FPU
        DB      OP
        DW      RIGHT,LEFT,RESULT
        ENDM
; result = the integer next to the number
FPINT   MACRO   NUMBER,RESULT
        CALL    FPU
        DB      INT_
        DW      NUMBER,RESULT
        ENDM

START:  LD      (OLDSP),SP
        LD      SP,STACK
        LD      DE,BSSEND+806h  ; CP/M 2.2 has its command processor, 800h bytes, below the BDOS
        LD      HL,(BDOS+1)
        OR      A
        SBC     HL,DE
        LD      HL,T_MEMORY
        JP      C,BYE1
        CALL    NAMED           ; files in the command line?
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
        JR      NC,FIRST
NONE:   LD      HL,T_NONE
        JP      BYE

FIRST:  XOR     A
        LD      (SHOW),A
        LD      A,(AUTO)        ; the files of the command line before the menu
        OR      A
        CALL    NZ,FILES

MENU:   XOR     A
        LD      (SHOW),A
        LD      HL,P_MENU
        CALL    PRINT
CHOICE: CALL    GETKEY
        CALL    ISESC
        LD      HL,T_BYE
        JP      Z,BYE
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
        CP      '5'
        JP      Z,GALLERY
        CP      '6'
        JP      Z,EQUAT
        CP      '7'
        JP      Z,FILES
        POP     DE
        CP      ' '
        JR      NZ,CHOICE

        LD      (SHOW),A
ALL:    CALL    PLOT
        CALL    ISESC
        JP      Z,MENU
        CALL    BEAMS
        CALL    ISESC
        JP      Z,MENU
        CALL    GALLERY
        CALL    ISESC
        JP      Z,MENU
        CALL    HASFPU          ; without the unit, nothing is said about it here
        CALL    Z,EQUAT
        CALL    ISESC
        JP      Z,MENU
        CALL    FILES           ; with those of the battle computer
        CALL    ISESC
        JP      Z,MENU
        JR      ALL

BYE:    PUSH    HL
        LD      HL,T_LEAVE
        CALL    PRINT
        POP     HL
BYE1:   CALL    PRINT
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
NUM:    LD      C,0             ; 1 after the first digit that is not 0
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

GALLERY:
        LD      HL,P_GALLERY
        LD      A,2             ; milliseconds for each vector, so that one can watch
        LD      (PACE),A
SCENE:  CALL    DRAW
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
DRAW:   CALL    WATCH
        LD      A,1
        LD      (PACED),A
        CALL    PRINT
        PUSH    AF
        XOR     A
        LD      (PACED),A
        POP     AF
        RET
WATCH:  LD      A,1
        LD      (SLOW),A
        RET

; the pace of what is drawn for watching, after each vector or every second character.
; -> carry and A = Esc if that was pressed.  Keeps the other registers
PACER:  PUSH    HL
        PUSH    BC
        CALL    KEY
        CALL    ISESC
        SCF
        JR      Z,PACED2
        OR      A
        LD      A,(SLOW)
        JR      Z,SAME
        XOR     1
        LD      (SLOW),A
SAME:   OR      A
        JR      Z,PACED2
        LD      A,(PACE)
        LD      B,A
TICK:   CALL    MS
        LD      A,(LAST)
        CP      L
        JR      Z,TICK
        LD      (LAST),HL
        DJNZ    TICK
        XOR     A
PACED2: POP     BC
        POP     HL
        RET

; ---- equations, with the floating point unit --------------------------------------------

; Z if it is there.  Port DBh says 01 then, "takes a command", and FF if there is none
HASFPU: OUT     (FPS),A
        IN      A,(FPS)
        CP      1
        RET

EQUAT:  CALL    HASFPU
        LD      HL,T_NOFPU
        JR      Z,HAVEIT
        CALL    PRINT
        JP      GETKEY
HAVEIT: CALL    SINES
        CALL    ROSE
        CALL    EQHOLD
        RET     Z
        CALL    LORENZ
        CALL    EQHOLD
        RET     Z
        CALL    WAVES
        CALL    EQHOLD
        RET     Z
        XOR     A
        RET
; after a picture: Z if it was Esc, now or while it was drawn
EQHOLD: CALL    ISESC
        RET     Z
        CALL    HOLD
        JP      ISESC

; a new page, and its title at HL
PAGE:   PUSH    HL
        LD      HL,T_PAGE
        CALL    PRINT
        LD      HL,T_TITLE
        CALL    PRINT
        POP     HL
        CALL    PRINT
        JP      WATCH

; the sine of every half degree up to 180, each from the one before
SINES:  LD      HL,ZERO
        LD      DE,FS
        LD      BC,4
        LDIR
        LD      HL,K_ONE
        LD      DE,FC
        LD      BC,4
        LDIR
        LD      DE,SINTAB
        LD      BC,360
SINE1:  PUSH    BC
        LD      HL,FS
        LD      BC,4
        LDIR
        PUSH    DE
        FP      MUL_,FS,K_COSD,FT
        FP      MUL_,FC,K_SIND,FU
        FP      MUL_,FS,K_SIND,FV
        FP      ADD_,FT,FU,FS
        FP      MUL_,FC,K_COSD,FT
        FP      SUB_,FT,FV,FC
        POP     DE
        POP     BC
        DEC     BC
        LD      A,B
        OR      C
        JR      NZ,SINE1
        RET

; (DE) = the cosine or the sine of HL half degrees, 0 to 719
COS:    LD      BC,180
        ADD     HL,BC
        CALL    MOD720
SIN:    LD      BC,-360
        ADD     HL,BC
        JR      C,SIN1          ; the second half is the first one with the other sign
        LD      BC,360
        ADD     HL,BC
        OR      A
SIN1:   PUSH    AF
        ADD     HL,HL
        ADD     HL,HL
        LD      BC,SINTAB
        ADD     HL,BC
        LD      BC,4
        LDIR
        POP     AF
        RET     NC
        DEC     DE              ; its highest byte
        LD      A,(DE)
        XOR     80h
        LD      (DE),A
        RET
; HL modulo 720
MOD720: LD      BC,-720
LESS1:  ADD     HL,BC
        JR      C,LESS1
        LD      BC,720
        ADD     HL,BC
        RET

; Maurer rose: the curve r = sin(N t), and the straight lines between its points at every
; D degrees.  Every time it is another one
ROSE:   LD      HL,T_ROSE
        CALL    PAGE
        LD      HL,(NEXTRO)
        CALL    PRINT           ; HL: behind the text
        LD      DE,DT
        LD      BC,8
        LDIR
        LD      A,(HL)
        CP      0FEh
        JR      NZ,ROSE1
        LD      HL,ROSES
ROSE1:  LD      (NEXTRO),HL
        LD      A,6             ; milliseconds for a line
        CALL    CURVE
        RET     C
        LD      HL,(DT2)        ; the curve itself: every degree
        LD      (DT),HL
        LD      HL,(DU2)
        LD      (DU),HL
        LD      A,2
        CALL    CURVE
        RET     C
        XOR     A
        RET

CURVE:  LD      (PACE),A
        LD      HL,0
        LD      (T),HL
        LD      (U),HL
        LD      HL,361
        LD      (COUNT),HL
        LD      A,GS
        CALL    PUT
CURVE1: LD      HL,(U)
        LD      DE,FR
        CALL    SIN
        FP      MUL_,FR,K_ROSE,FR
        LD      HL,(T)
        LD      DE,FS
        CALL    SIN
        LD      HL,(T)
        LD      DE,FC
        CALL    COS
        FP      MUL_,FR,FC,FX
        FP      MUL_,FR,FS,FY
        FPINT   FX,IX_
        FPINT   FY,IY_
        LD      HL,(IY_)
        LD      DE,372
        ADD     HL,DE
        PUSH    HL
        LD      HL,(IX_)
        LD      DE,512
        ADD     HL,DE
        POP     DE
        CALL    VEC
        CALL    PACER
        RET     C
        LD      HL,(T)
        LD      DE,(DT)
        ADD     HL,DE
        CALL    MOD720
        LD      (T),HL
        LD      HL,(U)
        LD      DE,(DU)
        ADD     HL,DE
        CALL    MOD720
        LD      (U),HL
        LD      HL,(COUNT)
        DEC     HL
        LD      (COUNT),HL
        LD      A,H
        OR      L
        JP      NZ,CURVE1
        RET

; the attractor of E. N. Lorenz, 1963: x' = 10 (y - x), y' = x (28 - z) - y, z' = x y - 8/3 z
LORENZ: LD      HL,T_LORENZ
        CALL    PAGE
        LD      HL,K_LX0        ; and y, z
        LD      DE,FX
        LD      BC,12
        LDIR
        LD      HL,6000
        LD      (COUNT),HL
        LD      A,1
        LD      (PACE),A
        LD      A,GS
        CALL    PUT
LOR1:   FP      MUL_,FX,K_LXX,FT
        FP      MUL_,FY,K_LXY,FU
        FP      ADD_,FT,FU,FT
        FP      MUL_,FZ,K_LYZ,FU
        FPINT   FT,IX_
        FPINT   FU,IY_
        LD      HL,(IY_)
        LD      DE,28
        ADD     HL,DE
        PUSH    HL
        LD      HL,(IX_)
        LD      DE,512
        ADD     HL,DE
        POP     DE
        CALL    VEC
        CALL    PACER
        RET     C
        LD      HL,FX           ; half a step, and from the slope there the whole step
        LD      DE,FX0
        LD      BC,12
        LDIR
        LD      HL,K_HALFST
        CALL    SLOPE
        LD      HL,K_STEP
        CALL    SLOPE
        LD      HL,(COUNT)
        DEC     HL
        LD      (COUNT),HL
        LD      A,H
        OR      L
        JP      NZ,LOR1
        RET
; x, y, z = x0, y0, z0 + the slope at x, y, z times the number at HL
SLOPE:  LD      DE,FH
        LD      BC,4
        LDIR
        FP      SUB_,FY,FX,FT
        FP      MUL_,FT,K_SIGMA,FDX
        FP      SUB_,K_RHO,FZ,FT
        FP      MUL_,FT,FX,FT
        FP      SUB_,FT,FY,FDY
        FP      MUL_,FX,FY,FT
        FP      MUL_,FZ,K_BETA,FU
        FP      SUB_,FT,FU,FDZ
        FP      MUL_,FDX,FH,FT
        FP      ADD_,FX0,FT,FX
        FP      MUL_,FDY,FH,FT
        FP      ADD_,FY0,FT,FY
        FP      MUL_,FDZ,FH,FT
        FP      ADD_,FZ0,FT,FZ
        RET

; the sum of two round waves, in rows from front to back.  HORIZ has the height up to which
; every column is covered by the rows before; only what is above that is drawn
WAVES:  LD      HL,T_WAVES
        CALL    PAGE
        LD      HL,HORIZ
        LD      DE,HORIZ+1
        LD      BC,2*COLS-1
        LD      (HL),0
        LDIR
        LD      HL,K_WMIN
        LD      DE,FY
        LD      BC,4
        LDIR
        LD      HL,K_WRA        ; and K_WRB: about the distances of the first point
        LD      DE,FRA0
        LD      BC,8
        LDIR
        LD      A,1
        LD      (PACE),A
        LD      A,ROWS
        LD      (ROW),A
        LD      HL,130
        LD      (BASE),HL
WROW:   FP      SUB_,FY,K_WAY,FT
        FP      MUL_,FT,FT,FQA
        FP      SUB_,FY,K_WBY,FT
        FP      MUL_,FT,FT,FQB
        LD      HL,K_WMIN
        LD      DE,FX
        LD      BC,4
        LDIR
        LD      HL,FRA0
        LD      DE,FRA
        LD      BC,8
        LDIR
        LD      HL,HORIZ
        LD      (COLUMN),HL
        LD      HL,64
        LD      (AT),HL
        XOR     A
        LD      (SEEN),A
        LD      A,COLS
        LD      (COL),A
WCOL:   FP      SUB_,FX,K_WAX,FT
        LD      HL,FQA
        LD      DE,FRA
        CALL    WAVE
        LD      HL,FV
        LD      DE,FW
        LD      BC,4
        LDIR
        FP      SUB_,FX,K_WBX,FT
        LD      HL,FQB
        LD      DE,FRB
        CALL    WAVE
        LD      A,(COL)
        CP      COLS
        JR      NZ,WSUM
        LD      HL,FRA          ; the next row begins near to this one
        LD      DE,FRA0
        LD      BC,8
        LDIR
WSUM:   FP      ADD_,FV,FW,FV
        FP      MUL_,FV,K_WHIGH,FV
        FPINT   FV,IY_
        LD      HL,(IY_)
        LD      DE,(BASE)
        ADD     HL,DE
        LD      (HEIGHT),HL
        EX      DE,HL           ; DE: the height
        LD      HL,(COLUMN)
        LD      C,(HL)
        INC     HL
        LD      B,(HL)          ; BC: the horizon here
        LD      H,B
        LD      L,C
        OR      A
        SBC     HL,DE
        JR      NC,HIDDEN
        LD      A,(SEEN)
        OR      A
        JR      NZ,WDRAW
        INC     A               ; it appears: from the horizon at the column before
        LD      (SEEN),A
        LD      A,GS
        CALL    PUT
        LD      HL,(AT)
        LD      A,(COL)
        CP      COLS
        JR      Z,WDRAW1        ; there is none
        LD      DE,-5
        ADD     HL,DE
        PUSH    HL
        LD      HL,(COLUMN)
        DEC     HL
        LD      D,(HL)
        DEC     HL
        LD      E,(HL)
        POP     HL
WDRAW1: CALL    VEC
WDRAW:  LD      HL,(HEIGHT)
        EX      DE,HL
        LD      HL,(COLUMN)
        LD      (HL),E
        INC     HL
        LD      (HL),D
        LD      HL,(AT)
        CALL    VEC
        JR      WNEXT
HIDDEN: LD      A,(SEEN)
        OR      A
        JR      Z,WNEXT
        XOR     A               ; it goes: to the horizon
        LD      (SEEN),A
        LD      D,B
        LD      E,C
        LD      HL,(AT)
        CALL    VEC
WNEXT:  LD      HL,(COLUMN)
        INC     HL
        INC     HL
        LD      (COLUMN),HL
        LD      HL,(AT)
        LD      DE,5
        ADD     HL,DE
        LD      (AT),HL
        FP      ADD_,FX,K_WDX,FX
        LD      A,(COL)
        RRA
        CALL    C,PACER
        RET     C
        LD      HL,COL
        DEC     (HL)
        JP      NZ,WCOL
        FP      ADD_,FY,K_WDY,FY
        LD      HL,(BASE)
        LD      DE,7
        ADD     HL,DE
        LD      (BASE),HL
        LD      HL,ROW
        DEC     (HL)
        JP      NZ,WROW
        XOR     A
        RET

; one wave.  FT: how far to the right of its middle; (HL): the square of how far behind it;
; (DE): about the distance, from the last point.  -> (DE) = the distance, FV = the height
WAVE:   PUSH    DE
        PUSH    DE
        LD      DE,FQ
        LD      BC,4
        LDIR
        POP     HL
        LD      DE,FR
        LD      BC,4
        LDIR
        FP      MUL_,FT,FT,FT
        FP      ADD_,FT,FQ,FQ
        CALL    ROOT
        CALL    ROOT
        LD      HL,FR
        POP     DE
        LD      BC,4
        LDIR
        FP      MUL_,FR,K_WTURN,FT
        FPINT   FT,IX_
        LD      HL,(IX_)
        CALL    MOD720
        LD      DE,FV
        CALL    COS
        FP      MUL_,FR,K_WFADE,FT
        FP      ADD_,FT,K_ONE,FT
        FP      DIV_,FV,FT,FV
        RET
; Newton: FR = (FR + FQ / FR) / 2 is nearer to the root of FQ
ROOT:   FP      DIV_,FQ,FR,FU
        FP      ADD_,FR,FU,FR
        FP      MUL_,FR,K_HALF,FR
        RET

; the command behind the call, then the places of the right number, of the left one if it
; takes two, and of the result.  Uses all registers but IX and IY
FPU:    POP     HL
        LD      A,(HL)
        INC     HL
        OUT     (FPS),A
        OUT     (FPD),A
        LD      C,FPD
        LD      E,(HL)
        INC     HL
        LD      D,(HL)
        INC     HL
        EX      DE,HL
        OUTI
        OUTI
        OUTI
        OUTI
        EX      DE,HL
        CP      INT_
        JR      Z,FPWAIT
        LD      E,(HL)
        INC     HL
        LD      D,(HL)
        INC     HL
        EX      DE,HL
        OUTI
        OUTI
        OUTI
        OUTI
        EX      DE,HL
FPWAIT: IN      A,(FPD)
        OR      A
        JP      P,FPWAIT
        LD      E,(HL)
        INC     HL
        LD      D,(HL)
        INC     HL
        EX      DE,HL
        INI
        INI
        INI
        INI
        EX      DE,HL
        JP      (HL)

; ---- files ------------------------------------------------------------------------------

; the command line: TEKDEMO B:, or TEKDEMO name.  The CCP has put it at 5Ch, with ? for *
NAMED:  LD      A,(5Ch)
        LD      (PATTERN),A
        LD      (AUTO),A        ; only a drive: all TEK files there
        LD      A,(5Dh)
        CP      ' '
        RET     Z
        LD      (AUTO),A
        LD      HL,5Dh
        LD      DE,PATTERN+1
        LD      BC,8
        LDIR
        LD      A,(HL)
        CP      ' '
        RET     Z               ; without a type: TEK
        LD      BC,3
        LDIR
        RET

BATTLE: LD      HL,T_NOBAT
        LD      DE,BATPAT
        JR      FILES1
FILES:  LD      HL,T_NOFILE
        LD      DE,PATTERN
FILES1: LD      (WHICH),DE
        PUSH    HL              ; what to say if there are none
        CALL    FIND
        POP     HL
        LD      A,(FOUND)
        OR      A
        JR      NZ,SOME
        LD      A,(SHOW)        ; A = 0: nothing is said if all parts are shown in turn
        XOR     ' '
        RET     Z
        CALL    PRINT
        JP      GETKEY
SOME:   XOR     A
        LD      (FILENO),A
        LD      HL,NAMES
PLAY1:  PUSH    HL
        CALL    PLAY
        POP     HL
        CALL    ISESC
        RET     Z
        PUSH    HL
        CALL    CAPTION
        CALL    HOLD
        POP     HL
        CALL    ISESC
        RET     Z
        LD      DE,11
        ADD     HL,DE
        LD      A,(FILENO)
        INC     A
        LD      (FILENO),A
        LD      B,A
        LD      A,(FOUND)
        CP      B
        JR      NZ,PLAY1
        XOR     A
        RET

; the names that fit the pattern at (WHICH), in alphabetical order, at NAMES
FIND:   XOR     A
        LD      (FOUND),A
        LD      DE,BUFFER
        LD      C,26            ; where the directory goes
        CALL    BDOS
        LD      HL,(WHICH)
        CALL    SETFCB
        LD      C,17            ; search for the first one
FIND1:  LD      DE,FCB
        CALL    BDOS
        CP      4
        RET     NC
        RRCA                    ; an entry has 32 bytes
        RRCA
        RRCA
        LD      E,A
        LD      D,0
        LD      HL,BUFFER+1
        ADD     HL,DE
        PUSH    HL
        LD      A,(FOUND)
        CALL    NAME            ; HL: the next place in the list
        EX      DE,HL
        POP     HL
        LD      B,11
FIND2:  LD      A,(HL)
        AND     7Fh             ; bit 7: attributes of the file
        LD      (DE),A
        INC     HL
        INC     DE
        DJNZ    FIND2
        LD      A,(FOUND)
        INC     A
        LD      (FOUND),A
        DEC     A
FIND3:  OR      A               ; up, until the one before it is not greater
        JR      Z,FIND5
        PUSH    AF
        CALL    NAME
        EX      DE,HL           ; DE: this name
        LD      HL,-11
        ADD     HL,DE           ; HL: the one before
        PUSH    HL
        PUSH    DE
        LD      B,11
FIND4:  LD      A,(DE)
        CP      (HL)
        JR      NZ,FIND6
        INC     HL
        INC     DE
        DJNZ    FIND4
FIND6:  POP     DE
        POP     HL
        JR      NC,FIND7
        LD      B,11
FIND8:  LD      C,(HL)
        LD      A,(DE)
        LD      (HL),A
        LD      A,C
        LD      (DE),A
        INC     HL
        INC     DE
        DJNZ    FIND8
        POP     AF
        DEC     A
        JR      FIND3
FIND7:  POP     AF
FIND5:  LD      A,(FOUND)
        CP      MAXFILE
        RET     Z
        LD      C,18            ; search for the next one
        JR      FIND1

; HL -> name A
NAME:   LD      HL,NAMES
        LD      DE,11
        OR      A
        RET     Z
NAME1:  ADD     HL,DE
        DEC     A
        JR      NZ,NAME1
        RET

; HL -> drive and name: to the FCB, with zeros behind them
SETFCB: LD      DE,FCB
        LD      BC,12
        LDIR
        EX      DE,HL
        LD      B,24
SETF1:  LD      (HL),0
        INC     HL
        DJNZ    SETF1
        RET

; the picture with the name at HL.  -> A = Esc if that was pressed.  What would leave the
; 4014, or make it answer, is left out: CSI sequences, ESC ETX, ESC ENQ and ESC SUB
PLAY:   LD      DE,WANTED+1
        LD      BC,11
        LDIR
        LD      HL,(WHICH)
        LD      A,(HL)          ; the drive
        LD      (WANTED),A
        LD      HL,WANTED
        CALL    SETFCB
        LD      HL,T_PAGE
        CALL    PRINT
        CALL    WATCH
        LD      A,1
        LD      (PACE),A
        LD      (CLEAN),A       ; nothing has been drawn
        XOR     A
        LD      (INSIDE),A
        LD      DE,FCB
        LD      C,15            ; open
        CALL    BDOS
        INC     A
        RET     Z
RECORD: LD      DE,BUFFER
        LD      C,26
        CALL    BDOS
        LD      DE,FCB
        LD      C,20            ; read the next record
        CALL    BDOS
        OR      A
        LD      A,0
        RET     NZ
        LD      HL,BUFFER
BYTE:   LD      A,(HL)
        AND     7Fh
        LD      C,A
        LD      A,(INSIDE)
        OR      A
        JR      Z,PLAIN
        DEC     A
        JR      Z,AFTER
        LD      A,C             ; in a CSI sequence: to its last character
        CP      40h
        JR      C,NEXTB
        JR      ENDSEQ
AFTER:  LD      A,C             ; after ESC
        CP      ESC
        JR      Z,NEXTB
        CP      '['
        LD      A,2
        JR      Z,SETSEQ
        LD      A,C
        CP      03h
        JR      Z,ENDSEQ
        CP      05h
        JR      Z,ENDSEQ
        CP      1Ah
        JR      Z,ENDSEQ
        CP      0Ch
        JR      Z,NEWPAGE
        LD      A,ESC
        CALL    PUT
        LD      A,C
        CALL    PUT
ENDSEQ: XOR     A
SETSEQ: LD      (INSIDE),A
        JR      NEXTB
PLAIN:  LD      A,C
        CP      1Ah             ; the end of a text
        LD      A,0
        RET     Z
        LD      A,C
        CP      05h
        JR      Z,NEXTB
        CP      ESC
        LD      A,1
        JR      Z,SETSEQ
        LD      A,C
        CALL    PUT
        CP      ' '
        JR      C,NEXTB
        XOR     A
        LD      (CLEAN),A
NEXTB:  XOR     A
        BIT     0,L             ; every second byte
        CALL    NZ,PACER
        CALL    ISESC
        RET     Z
        INC     HL
        LD      DE,BUFFER+128
        LD      A,L
        CP      E
        JR      NZ,BYTE
        JR      RECORD
; an erase: not if the screen is empty, since each takes a second; else the picture stays for
; two seconds, or until a key
NEWPAGE:
        LD      A,(CLEAN)
        OR      A
        JR      NZ,ENDSEQ
        LD      A,(SLOW)
        OR      A
        LD      DE,2*SECONDS
        CALL    NZ,WAITKEY
        CALL    ISESC
        RET     Z
        LD      A,1
        LD      (CLEAN),A
        PUSH    HL
        LD      HL,T_ERASE
        CALL    PRINT
        POP     HL
        JR      ENDSEQ

; the name of the file at HL, and which one it is, in the lowest line at the right
CAPTION:
        PUSH    HL
        LD      HL,T_CAPT
        CALL    PRINT
        POP     HL
        LD      B,8
        CALL    LETTERS
        LD      A,'.'
        CALL    PUT
        LD      B,3
        CALL    LETTERS
        LD      HL,T_NO
        CALL    PRINT
        LD      A,(FILENO)
        INC     A
        CALL    COUNTS
        LD      HL,T_OF
        CALL    PRINT
        LD      A,(FOUND)
COUNTS: LD      L,A
        LD      H,0
        JP      NUM
LETTERS:
        LD      A,(HL)
        INC     HL
        CP      ' '
        CALL    NZ,PUT
        DJNZ    LETTERS
        RET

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

; the picture or text at HL, to 0FFh; HL is behind it then.  A = Esc if that ended it, which
; is only possible in DRAW
PRINT:  LD      A,(HL)
        INC     HL
        CP      0FFh
        RET     Z
        CP      80h
        JR      NC,PATH
        CALL    PUT
        LD      A,(PACED)
        AND     L               ; every second character
        CALL    NZ,PACER
        RET     C
        JR      PRINT

PATH:   LD      (CODING),A
        LD      A,GS
        CALL    PUT
FAR:    LD      E,(HL)          ; x and y as words
        INC     HL
        LD      D,(HL)
        INC     HL
        LD      (X),DE
        LD      E,(HL)
        INC     HL
        LD      D,(HL)
        INC     HL
        LD      (Y),DE
        JR      REACHED
STEP:   LD      C,(HL)
        INC     HL
        LD      A,(CODING)
        RRA
        LD      A,C
        JR      C,NIBBLES
        CP      80h
        JR      Z,PRINT         ; the end of the path
        CP      81h
        JR      Z,FAR
BYTES:  LD      B,A             ; B, C: to the right and up
        LD      C,(HL)
        INC     HL
        JR      GO
NIBBLES:
        CP      1
        JR      Z,FAR
        CP      2
        JR      Z,PRINT
        OR      A
        LD      A,(HL)
        JR      NZ,SMALL
        INC     HL
        JR      BYTES
SMALL:  LD      A,C
        RRCA
        RRCA
        RRCA
        RRCA
        AND     0Fh
        SUB     8
        LD      B,A
        LD      A,C
        AND     0Fh
        SUB     8
        LD      C,A
GO:     PUSH    HL
        LD      A,B
        LD      HL,(X)
        CALL    SIGNED
        LD      (X),HL
        LD      A,C
        LD      HL,(Y)
        CALL    SIGNED
        LD      (Y),HL
        POP     HL
REACHED:
        PUSH    HL
        LD      DE,(Y)
        LD      HL,(X)
        CALL    VEC
        POP     HL
        LD      A,(PACED)
        OR      A
        CALL    NZ,PACER
        RET     C
        JR      STEP
; HL + A, from -128 to 127
SIGNED: LD      E,A
        RLCA
        SBC     A,A
        LD      D,A
        ADD     HL,DE
        RET

; the address of x = HL, y = DE: high and low Y, high and low X.  In Graph mode it draws a
; line to there, and the first one after GS only moves the beam
VEC:    PUSH    HL
        EX      DE,HL
        LD      C,60h
        CALL    HALF
        POP     HL
        LD      C,40h
HALF:   LD      A,L
        AND     1Fh
        OR      C
        LD      C,A
        ADD     HL,HL
        ADD     HL,HL
        ADD     HL,HL
        LD      A,H             ; the 5 bits above
        OR      20h
        CALL    PUT
        LD      A,C
        JP      PUT

; A to the console.  Keeps all registers
PUT:    PUSH    HL
        PUSH    DE
        PUSH    BC
        PUSH    AF
        LD      C,6
        LD      E,A
        CALL    BDOS
        POP     AF
        POP     BC
        POP     DE
        POP     HL
        RET

; ---- texts, pictures, variables --------------------------------------------------------

T_HELLO:
        DB      'TEKDEMO 1.2 draws on the Tektronix 4014 screen of the video terminal.',0Dh,0Ah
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

T_MEMORY:
        DB      'Not enough memory.',0Dh,0Ah,0FFh
T_PAGE: DB      ESC,0Ch,ESC,'`',ESC,'8',0FFh
T_ERASE:
        DB      ESC,0Ch,0FFh
T_TITLE:                        ; at the bottom, at 8, 8; then at the top, at 8, 752
        DB      ESC,':',GS,20h,68h,20h,48h,US
        DB      'computed now by the Z-80, with its floating point unit',ESC,'8',GS,37h,70h,20h,48h,US,0FFh
T_ROSE: DB      'Maurer rose, ',0FFh
T_LORENZ:
        DB      'Lorenz attractor',0FFh
T_WAVES:
        DB      'Two waves',0FFh
T_NOFPU:
        DB      ESC,0Ch,ESC,'`',ESC,'8',0Dh,0Ah,0Ah
        DB      'These pictures are computed with the floating point unit,',0Dh,0Ah
        DB      'and this core has none: nothing answers at port DBh.',0Dh,0Ah,0Ah
        DB      'Any key: the menu',0FFh
T_NOFILE:
        DB      ESC,0Ch,ESC,'`',ESC,'8',0Dh,0Ah,0Ah
        DB      'There are no such files.  Without a name, TEKDEMO plays all files of the',0Dh,0Ah
        DB      'type TEK in this user area, and with one these:',0Dh,0Ah,0Ah
        DB      '   TEKDEMO B:        the TEK files of drive B',0Dh,0Ah
        DB      '   TEKDEMO D*        the TEK files that begin with D',0Dh,0Ah,0Ah
        DB      'Any key: the menu',0FFh
T_NOBAT:
        DB      ESC,0Ch,ESC,'`',ESC,'8',0Dh,0Ah,0Ah
        DB      'The pictures of the battle computer are in the files BATTLE1.TEK to',0Dh,0Ah
        DB      'BATTLE3.TEK, and these are not in this drive and user area.',0Dh,0Ah,0Ah
        DB      'Any key: the menu',0FFh
T_CAPT: DB      ESC,'`',ESC,';',GS,20h,64h,3Ah,48h,US,0FFh      ; at the right: 840, 4
T_NO:   DB      '   ',0FFh
T_OF:   DB      ' of ',0FFh

        INCLUDE tekdemo.inc

ZERO:   DB      0,0,0,0
NEXTRO: DW      ROSES
PATTERN:
        DB      0,'????????TEK'
BATPAT: DB      0,'BATTLE? TEK'
WHICH:  DW      0               ; one of these two
AUTO:   DB      0               ; there is a drive or a name in the command line
PACED:  DB      0               ; 1 in DRAW
OLDSP:  DW      0
SHOW:   DB      0               ; all parts in turn
SLOW:   DB      0
PACE:   DB      0               ; milliseconds
PEN:    DB      0               ; there is a last point
LAST:   DW      0               ; milliseconds
COUNT:  DW      0
CUBE:   DW      0
NEXT:   DW      0
ANSWER: DS      6
FROM:   DS      4
        DS      128
STACK:
; what follows is not in the file
CODING  EQU     STACK           ; of a path: 80h or 81h
X       EQU     CODING+1
Y       EQU     X+2
FILENO  EQU     Y+2             ; files: this one, and how many there are
FOUND   EQU     FILENO+1
CLEAN   EQU     FOUND+1         ; nothing has been drawn since the last erase
INSIDE  EQU     CLEAN+1         ; 1 after ESC, 2 after ESC [
WANTED  EQU     INSIDE+1
FCB     EQU     WANTED+12
BUFFER  EQU     FCB+36
DT      EQU     BUFFER+128      ; a rose: steps of the two angles, for the lines and the curve
DU      EQU     DT+2
DT2     EQU     DU+2
DU2     EQU     DT2+2
T       EQU     DU2+2
U       EQU     T+2
ROW     EQU     U+2             ; the waves
COL     EQU     ROW+1
BASE    EQU     COL+1
AT      EQU     BASE+2
HEIGHT  EQU     AT+2
COLUMN  EQU     HEIGHT+2
SEEN    EQU     COLUMN+2
IX_     EQU     SEEN+1          ; integers
IY_     EQU     IX_+4
FX      EQU     IY_+4           ; single precision numbers
FY      EQU     FX+4
FZ      EQU     FY+4
FX0     EQU     FZ+4
FY0     EQU     FX0+4
FZ0     EQU     FY0+4
FDX     EQU     FZ0+4
FDY     EQU     FDX+4
FDZ     EQU     FDY+4
FH      EQU     FDZ+4
FS      EQU     FH+4
FC      EQU     FS+4
FT      EQU     FC+4
FU      EQU     FT+4
FV      EQU     FU+4
FW      EQU     FV+4
FR      EQU     FW+4
FQ      EQU     FR+4
FQA     EQU     FQ+4
FQB     EQU     FQA+4
FRA     EQU     FQB+4           ; FRB has to follow, and FRB0 after FRA0
FRB     EQU     FRA+4
FRA0    EQU     FRB+4
HORIZ   EQU     FRA0+8
SINTAB  EQU     HORIZ+2*COLS
NAMES   EQU     SINTAB          ; the names of the files: the table is made again when it is needed
BSSEND  EQU     SINTAB+4*360    ; has to be more than NAMES+11*MAXFILE
        END     START
