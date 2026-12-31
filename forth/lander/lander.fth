\ lander.fth -- LANDER, a Moon landing for the TMS9918A, the joystick and the floating
\ point unit, in CamelFORTH.  ../disasm/mkblocks.py makes blocks 168 on of it, which
\ need the words of  fp  before them; load both with  lander .  How it works: README.md.
\
\ Units: meters, seconds, kilograms.  x goes round the Moon every 2048 m, y is up.
\ A name with 2@ and 2! is a floating point number, one with @ and ! an integer.
\ The angle has 25 steps of 7.5 degrees: 0 left, 12 upright, 24 right.

\ ==== lander: video memory
( LANDER flies.  forth/lander/README.md tells how it works   )
BASE @ DECIMAL
( pictures 0, colors 8192, names 6144, sprites 6912, 14336   )
: VREG ( b r -- )  SWAP 153 PC!  128 OR 153 PC! ;
: VADDR ( v -- )  DUP 153 PC!  8 RSHIFT 64 OR 153 PC! ;
: VSYNC ( -- )  BEGIN 153 PC@ 128 AND UNTIL ;
: VPOS ( col row -- v )  32 * + 6144 + ;
CREATE LREGS  2 C, 130 C, 6 C, 255 C, 3 C, 54 C, 7 C, 1 C,
: VON ( -- )  194 1 VREG ;   : VOFF ( -- )  130 1 VREG ;
: ?VDP ( -- )  153 PC@ 255 = ABORT" this core has no TMS9918A"
  180 PC@ 32 = ABORT" Forth runs in the picture memory" ;
\ rows 3 to 23 are a picture: every place its own character;
\ letters only in rows 0 to 7, the first of 3 character sets
: PICNAMES ( first n -- )  OVER 6144 + VADDR
  0 DO DUP 255 AND 152 PC! 1+ LOOP DROP ;
\ @include lcode.fth
\ ==== lander: the letters, space to Z: 7 lines of 5 bits each
CREATE LFONT
X, 00000000000000040404040400040A0A0A000000000A0A1F0A1F0A0A040F
X, 140E051E04181902040813030C12140815120D0404080000000002040808
X, 080402080402020204080004150E1504000004041F040400000000000C04
X, 080000001F00000000000000000C0C000102040810000E11111111110E04
X, 0C040404040E0E11010204081F1F02040201110E02060A121F02021F101E
X, 0101110E0608101E11110E1F0102040808080E11110E11110E0E11110F01
X, 020C000C0C000C0C00000C0C000C04080204081008040200001F001F0000
X, 080402010204080E1101020400040E11010D15150E0E1111111F11111E11
X, 111E11111E0E11101010110E1C12111111121C1F10101E10101F1F10101E
X, 1010100E11101711110F1111111F1111110E04040404040E070202020212
X, 0C111214181412111010101010101F111B1515111111111119151311110E
X, 11111111110E1E11111E1010100E11111115120D1E11111E1412110F1010
X, 0E01011E1F0404040404041111111111110E11111111110A041111111515
X, 150A11110A040A11111111110A0404041F01020408101F
\ ==== lander: text
CREATE GB 8 ALLOT                          \ a letter, 8 bytes
: GLYPH ( char -- )  0 GB 7 + C!  32 - 7 * LFONT +
  7 0 DO  DUP I + C@ 2* 2* GB I + C!  LOOP DROP ;
: GLYPH> ( char n color -- )               \ becomes character n
  >R SWAP GLYPH  8 *  GB 8 2 PICK VMOVE
  8192 + 8 R> VFILL ;
\ characters 0-9 green, 10-19 red, 20-23 - and . in both, 24-31
\ a bar of 1 to 8 pixels, 32-90 white letters
: LETTERS ( -- )  91 32 DO I I 241 GLYPH> LOOP
  10 0 DO  I 48 + I 49 GLYPH>  I 48 + I 10 + 145 GLYPH>  LOOP
  45 20 49 GLYPH> 45 21 145 GLYPH> 46 22 49 GLYPH>
  46 23 145 GLYPH>
  8 0 DO  0 GB C! 0 GB 7 + C!  GB 1+ 6 65408 I RSHIFT 255 AND
    FILL  GB 8 I 24 + 8 * VMOVE  I 24 + 8 * 8192 + 8 177 VFILL
  LOOP ;
\ ==== lander: text on the screen
: TEXT ( a n col row -- )  VPOS VMOVE ;
: MSG ( a n row -- )  >R 32 OVER - 2/ R> TEXT ;     \ centered
: UNMSG ( -- )  96 160 PICNAMES ;          \ the picture again
CREATE TB 10 ALLOT
: UPUT ( u width col row -- )  VPOS >R >R  TB 8 BL FILL
  0 <# #S #>  TB R@ + OVER - SWAP CMOVE  TB R> R> VMOVE ;
VARIABLE T#
: T, ( char -- )  -1 T# +!  TB T# @ + C! ;
\ tenths, 6 wide, in green or red
: TENTHS ( n red col row -- )  VPOS >R  TB 6 BL FILL  6 T# !
  1 AND >R  DUP ABS 10 /MOD SWAP  R@ 10 * + T,  R@ 22 + T,
  BEGIN 10 /MOD SWAP R@ 10 * + T,  DUP 0= UNTIL DROP
  0< IF R@ 20 + T, THEN  R> DROP  TB 6 R> VMOVE ;
\ ==== lander: chance, time, sound
VARIABLE LSEED  1 LSEED !
: RND ( n -- 0..n-1 )  LSEED @ DUP 7 LSHIFT XOR DUP 9 RSHIFT XOR
  DUP 8 LSHIFT XOR DUP LSEED !  UM* NIP ;
: MS16 ( -- u )  MS@ DROP ;                \ milliseconds
: SND ( value register -- )  80 PC! 81 PC! ;
: TONE ( period channel -- )  2* 2DUP SND  SWAP 8 RSHIFT
  SWAP 1+ SND ;
: VOL ( 0-15 channel -- )  8 + SND ;
: QUIET ( -- )  3 0 DO 0 I VOL LOOP  220 7 SND ;
( tones on A and B, noise on C                               )
CREATE NOTES 122 ALLOT                     \ periods, from C two
: TUNE ( -- )  F# 1710.3                   \ octaves below
  61 0 DO  2DUP F>S NOTES I 2* + !  F# 0.94387431 F*  LOOP
  2DROP ;
: NOTE ( n channel -- )  SWAP 2* NOTES + @ SWAP TONE ;
\ ==== lander: beeps, and the Moonlight Sonata
VARIABLE BEEP0  VARIABLE BEEPN
: BEEP ( note ms -- )  BEEPN ! MS16 BEEP0 !  0 NOTE  11 0 VOL ;
: BEEPS ( -- )  BEEPN @ IF MS16 BEEP0 @ - BEEPN @ U< 0= IF
  0 0 VOL  0 BEEPN ! THEN THEN ;
( 20 triplets: bass, three notes                             )
CREATE MOON
X, 0D14191C0D14191C0D14191C0D14191C0B14191C0B14191C0B14191C
X, 0B14191C0915191C0915191C06151A1E06151A1E0814181E0814191C
X, 0814191B0812181B0D1014190D14191C0D14191C0D14191C
VARIABLE MUS#  VARIABLE MUS0
: MUSIC0 ( -- )  0 MUS# !  MS16 380 - MUS0 ! ;
: MUSIC ( -- )  MS16 MUS0 @ -  DUP 370 < IF
    40 / 12 SWAP - 4 MAX DUP 1 VOL 1- 0 VOL EXIT THEN DROP
  370 MUS0 +!  MUS# @ 3 /MOD 4 * MOON +  2DUP + 1+ C@ 1 NOTE
  SWAP 0= IF DUP C@ 0 NOTE THEN DROP  MUS# @ 1+ 60 MOD MUS# ! ;
\ ==== lander: the ground, a height for every 8 meters
CREATE HT 514 ALLOT                      \ the last = the first
: HT@ ( i -- m )  255 AND 2* HT + @ ;
: HT! ( m i -- )  2* HT + ! ;
VARIABLE AMP   VARIABLE GAP
: MIDDLE ( i -- )                          \ between i and i+GAP
  DUP HT@  OVER GAP @ + HT@ +  2/  AMP @ RND +  AMP @ 2/ -
  12 MAX 560 MIN  SWAP GAP @ 2/ + HT! ;
: MOUNTAINS ( -- )  180 RND 80 + 0 HT!  640 AMP !  256 GAP !
  BEGIN  256 0 DO I MIDDLE GAP @ +LOOP
    AMP @ 9 16 */ AMP !  GAP @ 2/ DUP GAP !  2 < UNTIL ;
: GROUND ( x -- m )  DUP 3 RSHIFT DUP HT@  SWAP 1+ HT@
  OVER - ROT 7 AND  DUP IF * 2/ 2/ 2/ ELSE NIP THEN + ;
CREATE STARS 64 ALLOT                    \ row and x, 2 a column
: STARS! ( -- )  64 0 DO  130 RND 26 + STARS I + C!  LOOP ;
\ ==== lander: landing pads
( first 8 m, how many, points: 4 pads, one in each quarter   )
CREATE PADS 24 ALLOT
CREATE PADW 6 C, 1 C, 5 C, 2 C, 4 C, 3 C, 3 C, 5 C,
: PADAT ( i -- points | 0 )  255 AND  PADS 24 BOUNDS DO
    DUP I @ - I 2 + @ U< IF DROP I 4 + @ UNLOOP EXIT THEN
  6 +LOOP DROP 0 ;
VARIABLE TURN
: PAD! ( k -- )  DUP 6 * PADS + >R  DUP 64 * 8 + 44 RND + R@ !
  TURN @ + 3 AND 2* PADW + DUP C@ R@ 2 + !  1+ C@ R@ 4 + !
  R@ @ DUP HT@ SWAP R> 2 + @ 1+ BOUNDS DO DUP I HT! LOOP DROP ;
: MOON! ( -- )                             \ a new piece of it
  MOUNTAINS STARS!  4 RND TURN !  4 0 DO I PAD! LOOP
  0 HT@ 256 HT! ;
\ ==== lander: two views.  Far: 8 m a pixel.  Near: 1 m
VARIABLE NEAR  VARIABLE WX  VARIABLE WY    \ left and bottom, m
: SX ( x -- px )  NEAR @ IF WX @ - 1024 + 2047 AND 1024 -
  ELSE 3 RSHIFT THEN ;
: SY ( y -- py )  NEAR @ IF WY @ - ELSE 2/ 2/ 2/ THEN
  191 SWAP - ;
: COL>I ( px -- i )  NEAR @ IF WX @ + 3 RSHIFT THEN 255 AND ;
: COLH ( px -- m )  NEAR @ IF WX @ + GROUND ELSE HT@ THEN ;
\ one column of 8 pixels, 192 lines: pattern and color
CREATE CP 200 ALLOT   CREATE CC 200 ALLOT
CREATE TX1 192 ALLOT  CREATE TX2 192 ALLOT \ rock, darker rock
: ROCK! ( -- )  192 0 DO  I 1 AND IF 85 ELSE 170 THEN TX1 I + C!
  I 3 AND DUP 0= IF DROP 136 ELSE 2 = IF 34 ELSE 0 THEN THEN
  TX2 I + C!  LOOP ;
VARIABLE HI  VARIABLE LO  VARIABLE PADY  VARIABLE PADM
CREATE STARC 113 C, 177 C, 225 C, 241 C,   \ their colors
\ ==== lander: the surface in a column, and what is below it
: SURFACE ( col -- )  192 HI !  0 LO !  0 PADM !
  8 * 8 0 DO  DUP I +  DUP COLH SY 24 MAX 191 MIN
    DUP HI @ MIN HI !  DUP LO @ MAX LO !
    CP OVER + DUP C@ 128 I RSHIFT OR SWAP C!
    SWAP COL>I PADAT ?DUP IF PADM ! PADY ! ELSE DROP THEN
  LOOP DROP  CP HI @ +  LO @ HI @ -  SCANOR ;
: BELOW ( line t -- )                    \ from there on like t
  OVER 191 > IF 2DROP EXIT THEN
  OVER + SWAP DUP CP + SWAP 192 SWAP - CMOVE ;
\ ==== lander: draw the picture, column by column
: STAR ( col -- )  2* STARS + 2 0 DO  DUP I + C@
    DUP HI @ 3 - < IF  CP OVER + 1 2 PICK 7 AND LSHIFT SWAP C!
      DUP 3 AND STARC + C@  CC ROT + C!
    ELSE DROP THEN  LOOP DROP ;
VARIABLE VA0
: >SCREEN ( col -- )  8 * 768 + VA0 !  24 3 DO
    I 8 * CP + 8 VA0 @ VMOVE  I 8 * CC + 8 VA0 @ 8192 + VMOVE
    256 VA0 +!  LOOP ;
: LABEL ( col -- )                         \ the points of a pad
  PADS 24 BOUNDS DO
    I @ 8 * I 2 + @ 4 * + SX  3 RSHIFT OVER = IF
    I 4 + @ 48 + GLYPH
    PADY @ 12 - 248 AND
    GB OVER CP + 8 CMOVE  CC + 8 177 FILL  THEN  6 +LOOP DROP ;
\ ==== lander: all of a column
: COLUMN ( col -- )  CP 200 0 FILL  CC 200 225 FILL
  DUP SURFACE  CP LO @ + 6 255 FILL
  LO @ 6 + TX1 BELOW  LO @ 30 + TX2 BELOW
  CC HI @ +  LO @ HI @ - 3 + 241 FILL
  PADM @ IF CC PADY @ + 2 177 FILL  DUP LABEL THEN
  DUP STAR >SCREEN ;
: LAND ( -- )  32 0 DO I COLUMN LOOP ;
\ ==== lander: lines, turned, into a sprite of 16 x 16
FVARIABLE KC  FVARIABLE KS  FVARIABLE FA  FVARIABLE FB
VARIABLE 'SB  VARIABLE X0  VARIABLE Y0  VARIABLE X1  VARIABLE Y1
VARIABLE XD  VARIABLE YD
: XF ( x y -- x' y' )                      \ to 1/256 of a pixel
  S>F FB 2!  S>F FA 2!
  FA 2@ KC 2@ F*  FB 2@ KS 2@ F*  F+ F>S
  FB 2@ KC 2@ F*  FA 2@ KS 2@ F*  F- F>S ;
: PLOT ( x' y' -- )  2048 SWAP - 8 RSHIFT  SWAP 2048 + 8 RSHIFT
  2DUP OR 15 U> IF 2DROP EXIT THEN
  DUP 7 > IF 8 - SWAP 16 + SWAP THEN
  128 SWAP RSHIFT SWAP 'SB @ + DUP C@ ROT OR SWAP C! ;
: LINE ( x0 y0 x1 y1 -- )  XF Y1 ! X1 !  XF Y0 ! X0 !
  X1 @ X0 @ -  Y1 @ Y0 @ -  2DUP ABS SWAP ABS MAX 8 RSHIFT 1+ >R
  R@ / YD !  R@ / XD !  R> 1+ 0 DO  X0 @ Y0 @ PLOT
    XD @ X0 +!  YD @ Y0 +!  LOOP ;
\ ==== lander: the vehicle, in tenths of a pixel
: -X ( x y -- -x y )  SWAP NEGATE SWAP ;
: SPAN ( w y -- )  2DUP -X 2SWAP LINE ;
: LINE2 ( x0 y0 x1 y1 -- )                 \ on both sides
  2OVER 2OVER LINE  -X 2SWAP -X LINE ;
: ASCENT ( -- )  30 20 SPAN 42 26 SPAN 46 32 SPAN 46 38 SPAN
  46 44 SPAN 42 50 SPAN 34 56 SPAN 24 62 SPAN 12 68 SPAN ;
: DESCENT ( -- )  46 13 SPAN 48 7 SPAN 48 1 SPAN 48 -5 SPAN
  48 -11 SPAN 40 -17 SPAN
  48 4 70 -62 LINE2  46 -12 66 -48 LINE2
  56 -68 80 -68 LINE2  12 -22 22 -44 LINE2  22 -44 0 -44 LINE2 ;
\ ==== lander: sines
CREATE SINT 100 ALLOT   CREATE COST 100 ALLOT
: TRIG ( -- )  25 0 DO  I 12 - S>F F# 0.13089969 F*  2DUP
    FSIN SINT I 4 * + 2!  FCOS COST I 4 * + 2!  LOOP ;
: SIN@ ( i -- r )  4 * SINT + 2@ ;
: COS@ ( i -- r )  4 * COST + 2@ ;
\ ==== lander: all its 25 positions, for both views
: SIZE ( -- r )  NEAR @ IF F# 25.6 ELSE F# 12.8 THEN ;
: TURNED ( i -- )  DUP SIN@ SIZE F* KS 2!  COS@ SIZE F* KC 2! ;
CREATE SHIPS 3200 ALLOT                    \ 2 sprites each
: SHIP ( i -- a )  64 * SHIPS +  NEAR @ 0= IF 1600 + THEN ;
: SHIP! ( i -- )  DUP TURNED SHIP  DUP 64 0 FILL
  DUP 'SB ! ASCENT  32 + 'SB ! DESCENT ;
: SHIPS! ( -- )  2 0 DO  I NEAR !  25 0 DO I SHIP! LOOP  LOOP ;
CREATE FLAME 32 ALLOT                    \ drawn anew each time
FVARIABLE THR                              \ throttle, 0 to 1
VARIABLE AI                                \ the angle's step
: FLAME! ( -- )  FLAME 32 0 FILL  FLAME 'SB !
  THR 2@ F# 90 F* F>S 40 RND +  70 SWAP -  ( tip )
  0 70 2 PICK 0 SWAP LINE  8 70 2 PICK 3 SWAP LINE2
  16 70 ROT 70 + 2/ 9 SWAP LINE2 ;
\ ==== lander: other sprites
CREATE THINGS   \ a dot, the Earth's land and sea
X, 000000000000000101000000000000000000000000000080800000000000
X, 0000000E1F3F1F0E07030101010000000000000030980C0480C0F8FCF8F0
X, E0604000071F3F7F7FFFFFFFFFFFFF7F7F3F1F07E0F8FCFEFEFFFFFFFFFF
X, FFFEFEFCF8E0
CREATE THING2                              \ a piece, a flag
X, 000000000003070F070300000000000000000000000080C0C08000000000
X, 0000407F7F7F7F7F404040404040404040400080E0E0E080000000000000
X, 00000000
\ ==== lander: sprites on the screen
CREATE SAT 52 ALLOT                      \ 12, and the end mark
: HIDE ( n -- )  4 * SAT + 209 SWAP C! ;
: SPR ( x y pattern color n -- )  4 * SAT + >R
  R@ 3 + C!  R@ 2 + C!                     \ x y: upper left
  DUP -15 192 WITHIN 0= IF DROP 210 THEN  1- R@ C!
  DUP -15 256 WITHIN 0= IF DROP 209 R@ C! 0 THEN
  DUP 0< IF 32 + R@ 3 + DUP C@ 128 OR SWAP C! THEN  R> 1+ C! ;
: SPRITES0 ( -- )  12 0 DO I HIDE LOOP  208 SAT 48 + C! ;
: SPRITES ( -- )  SAT 49 6912 VMOVE ;      \ right after VSYNC
: EARTH ( y -- )  212 OVER 16 3 9 SPR  212 SWAP 20 5 10 SPR ;
: LOOKS ( -- )  THINGS 96 14432 VMOVE  THING2 64 14528 VMOVE ;
\ ==== lander: the flight, and how it goes on
FVARIABLE PX  FVARIABLE PY   \ the center, 7 m above the feet
FVARIABLE VX  FVARIABLE VY  FVARIABLE FUEL
FVARIABLE ANG FVARIABLE RATE FVARIABLE DT  FVARIABLE DT2
VARIABLE T0   VARIABLE 'P    VARIABLE 'V
\ ==== lander: constants, and the time
F# 1.622 FCONSTANT GM        \ gravity, m/s2
F# 45040 FCONSTANT FT        \ the engine's thrust, N
F# 14.7  FCONSTANT FLOW       \ and what it burns, kg/s
F# 7000  FCONSTANT DRY       \ mass without fuel, kg
: CLOCK0 ( -- )  MS16 T0 ! ;
: CLOCK ( -- )               \ DT = time since the last CLOCK
  MS16 DUP T0 @ -  SWAP T0 !  500 UMIN S>F F# 0.001 F*
  2DUP DT 2!  2DUP F* F1/2 F* DT2 2! ;
\ ==== lander: motion
( exact while the acceleration is constant, however long DT: )
: MOVE1 ( r-acceleration position velocity -- )  'V ! 'P !
  2DUP DT2 2@ F*  'V @ 2@ DT 2@ F* F+  'P @ F+!
  DT 2@ F* 'V @ F+! ;
: MASS ( -- r )  FUEL 2@ DRY F+ ;
: BURN ( -- )  THR 2@ FLOW F* DT 2@ F* FNEGATE FUEL F+!
  FUEL 2@ F0< IF 0 0 FUEL 2!  THEN
  FUEL 2@ F0= IF 0 0 THR 2! THEN ;
: TURN1 ( -- )  RATE 2@ DT 2@ F* ANG F+!
  ANG 2@ 0 0 FMAX F# 24 FMIN  2DUP ANG 2!  F>S AI ! ;
\ ==== lander: one step of the flight
: PHYSICS ( -- )
  THR 2@ FT F* MASS F/                     \ along its axis
  2DUP AI @ COS@ F* GM F-  PY VY MOVE1
  AI @ SIN@ F*  PX VX MOVE1
  PX 2@ F0< IF F# 2048 PX F+! THEN
  PX 2@ F# 2048 F< 0= IF F# -2048 PX F+! THEN
  BURN TURN1 ;
: X@ ( -- m )  PX 2@ FTRUNC>S ;
: Y@ ( -- m )  PY 2@ F>S 7 - ;             \ the feet
VARIABLE ALT   \ feet above ground, m
: ALT! ( -- )  Y@  X@ 6 - GROUND  X@ GROUND MAX
  X@ 6 + GROUND MAX -  ALT ! ;
\ ==== lander: choose the view
: PX@ ( -- px )  X@ SX ;     : PY@ ( -- py )  Y@ 7 + SY ;
: CLOSE ( -- )                             \ a window around it
  X@  VX 2@ F>S DUP 4 > IF DROP 56 ELSE
    -4 < IF 200 ELSE 128 THEN THEN - -8 AND WX !
  X@ GROUND 30 -  Y@ 130 - MAX WY ! ;
: REDRAW ( -- )  9 0 DO I HIDE LOOP  VSYNC SPRITES
  NEAR @ IF CLOSE THEN  LAND  CLOCK0 ;
: ?VIEW ( -- )  NEAR @ IF
     ALT @ 190 > IF NEAR OFF REDRAW EXIT THEN
    PX@ 16 240 WITHIN  PY@ 34 188 WITHIN AND 0= IF REDRAW THEN
  ELSE   ALT @ 120 < IF NEAR ON REDRAW THEN THEN ;
\ ==== lander: show the vehicle
VARIABLE TICKS                             \ pictures so far
: SHIP. ( -- )                             \ sprites 0 to 2
  PX@ 8 - PY@ 8 -  2DUP 0 15 0 SPR  4 10 1 SPR
  THR 2@ F0= IF 2 HIDE EXIT THEN
  AI @ TURNED  TICKS @ 3 AND 1 = IF FLAME! THEN
  0 -120 XF  256 / PY@ SWAP - 8 -  SWAP 256 / PX@ + 8 - SWAP
  8  3 RND IF 11 ELSE 9 THEN  2 SPR ;
: UPLOAD ( -- )  AI @ SHIP 64 14336 VMOVE
  FLAME 32 14400 VMOVE ;
\ ==== lander: where it would fall, 6 seconds ahead
VARIABLE PATH                              \ on or off
FVARIABLE PT
: FALL ( r-seconds -- x y )  PT 2!
  VX 2@ PT 2@ F* PX 2@ F+ F>S  VY 2@ PT 2@ F* PY 2@ F+
  PT 2@ 2DUP F* GM F* F1/2 F* F- F>S ;
: DOT ( i -- )                             \ sprite i + 3
  DUP 1+ S>F  NEAR @ 0= IF F# 4 F* THEN FALL
  2DUP SWAP GROUND <  PATH @ 0= OR IF 2DROP 3 + HIDE EXIT THEN
  SY 8 - SWAP 2047 AND SX 8 - SWAP  12 7 4 PICK 3 + SPR DROP ;
VARIABLE DOT#
: PATH. ( -- )  DOT# @ 1+ 6 MOD DUP DOT# ! DOT ;
\ ==== lander: buttons and keys
VARIABLE KT    \ throttle set with keys, %
VARIABLE BTN   VARIABLE PRESS              \ held, just pressed
VARIABLE QUITS
VARIABLE AUTO  \ autopilot: -1 on, 1 demonstration
: AXIS ( port -- n )  PC@ DUP 127 > IF 256 - THEN
  DUP ABS 12 < IF DROP 0 THEN ;
: BUTTONS ( -- )  24 PC@ INVERT 15 AND  BTN @ INVERT OVER AND
  PRESS !  BTN ! ;
CREATE ARROWS 87 C, 83 C, 68 C, 65 C,      \ up down right left
: ESC ( -- char )   \ Esc itself, or an arrow
  MS16 BEGIN  KEY? OVER MS16 SWAP - 20 U> OR UNTIL DROP
  KEY? 0= IF 27 EXIT THEN  KEY DROP KEY 65 - 3 AND ARROWS + C@ ;
: LKEY ( -- char | 0 )  KEY? 0= IF 0 EXIT THEN  KEY
  DUP 27 = IF DROP ESC THEN  DUP 96 > IF 32 - THEN ;
: KT+ ( n -- )  KT @ +  0 MAX 100 MIN KT ! ;
\ ==== lander: somebody flies
: AUTO? ( -- )  AUTO @ 0= AUTO !  0 KT ! ;
: PATH? ( -- )  PATH @ 0= PATH ! ;
: KEYS ( -- )  LKEY
  AUTO @ 1 = IF PRESS @ OR IF QUITS ON THEN EXIT THEN  CASE
    65 OF F# -1 ANG F+! ENDOF   68 OF F# 1 ANG F+! ENDOF
    87 OF 10 KT+ ENDOF          83 OF -10 KT+ ENDOF
    32 OF KT @ IF 0 ELSE 100 THEN KT ! ENDOF
    80 OF AUTO? ENDOF           84 OF PATH? ENDOF
    81 OF QUITS ON ENDOF        27 OF QUITS ON ENDOF  ENDCASE
  PRESS @ 2 AND IF AUTO? THEN  PRESS @ 4 AND IF PATH? THEN
  PRESS @ 8 AND IF QUITS ON THEN ;
: PILOT ( -- )  25 AXIS S>F F# 0.08 F* RATE 2!
  26 AXIS DUP 0 > IF S>F F# 127 F/ ELSE DROP
    KT @ S>F F# 0.01 F* THEN
  BTN @ 1 AND IF 2DROP F# 1 THEN  THR 2! ;
\ ==== lander: the autopilot, where it goes
VARIABLE TPAD  VARIABLE TOPG  FVARIABLE A1
: TX ( -- m )  TPAD @ DUP @ 8 *  SWAP 2 + @ 4 * + ;
: DX ( -- m )  TX X@ - 1024 + 2047 AND 1024 - ;
: HIGHEST ( -- )   \ ground on the way there
  0  DX DUP 0< IF NEGATE TX ELSE X@ THEN 3 RSHIFT
  SWAP 3 RSHIFT 2 + BOUNDS DO I HT@ MAX LOOP TOPG ! ;
: NEWPAD ( -- )  4 RND 6 * PADS + TPAD ! ;
: LIMIT ( r n1 n2 -- r )  >R S>F FMAX  R> S>F FMIN ;
\ ==== lander: the autopilot, how fast
: STEADY? ( -- f )                         \ right above the pad
  DX ABS 7 <  VX 2@ FABS F# 0.8 F< AND ;
: SINK ( -- r )                            \ the VY it wants
  DX ABS 24 > IF  TOPG @ 70 + Y@ - S>F F# 0.12 F* -25 8 LIMIT
  ELSE  ALT @ STEADY? IF 5 + ELSE 20 - THEN  S>F F# -0.17 F*
    -20 3 LIMIT THEN ;
: SIDE ( -- r )                            \ and the VX
  DX DUP ABS 20 < IF S>F F# 0.28 F* EXIT THEN
  DUP ABS S>F F# 1.6 F* FSQRT F# 40 FMIN
  ROT 0< IF FNEGATE THEN ;
\ ==== lander: the autopilot, how it gets there
: AUTOPILOT ( -- )  TICKS @ 7 AND 0= IF HIGHEST THEN
  SIDE VX 2@ F-
  F# -1.8 FMAX F# 1.8 FMIN  A1 2!          \ sideways, m/s2
  SINK VY 2@ F- F# 0.8 F*  GM F+  F# 0.3 FMAX       \ up
   ALT @ 10 < IF 0 0 ELSE
    A1 2@ 2OVER F/ F# 7.64 F* -5 5 LIMIT THEN       \ tilt
  F# 12 F+  ANG 2@ F-  F# 5 F* -9 9 LIMIT  RATE 2!
  MASS F* FT F/  AI @ COS@ F# 0.2 FMAX F/  F# 1 FMIN  THR 2! ;
: CONTROLS ( -- )  BUTTONS KEYS
  AUTO @ 0= IF PILOT ELSE
    TICKS @ 1 AND 0= IF AUTOPILOT THEN THEN
  FUEL 2@ F0= IF 0 0 THR 2! THEN ;
\ ==== lander: the instruments
VARIABLE SCORE  VARIABLE LEVEL  VARIABLE LMS  VARIABLE HIGH
: .TOP ( -- )  S" SCORE         LEVEL       LM    " 0 0 TEXT
  SCORE @ 5 6 0 UPUT  LEVEL @ 2 20 0 UPUT  LMS @ 1 29 0 UPUT ;
: LABELS ( -- )  .TOP
  S" ALT     M  VS        HS         " 0 1 TEXT
  S" THR    %   FUEL                 " 0 2 TEXT ;
: .ALT ( -- )  ALT @ 0 MAX 4 4 1 UPUT ;
: .VS ( -- )  VY 2@ F# 10 F* F>S DUP -30 < 14 1 TENTHS ;
: .HS ( -- )  VX 2@ F# 10 F* F>S DUP ABS 20 > 24 1 TENTHS ;
: .THR ( -- )  THR 2@ F# 100 F* F>S 3 4 2 UPUT ;
: .FUEL ( -- )  FUEL 2@ F>S DUP 3 16 2 UPUT
  10 /  10 0 DO  DUP 8 MIN  DUP IF 23 + ELSE DROP 32 THEN
    TB I + C!  8 - 0 MAX  LOOP DROP  TB 10 21 2 TEXT ;
\ ==== lander: all of it, once a frame
CREATE PANEL ' .ALT , ' .VS , ' .HS , ' .THR ,
  ' .ALT , ' .VS , ' .HS , ' .FUEL ,
: ROAR ( -- )  THR 2@ F# 13 F* F>S 2 VOL
  THR 2@ F# 14 F* F>S 31 SWAP - 6 SND
  TICKS @ 31 AND 0= IF FUEL 2@ F# 100 F< IF 48 60 BEEP THEN THEN
  BEEPS ;
: SHOW ( -- )                   \ not all the work at a time
  SHIP.  TICKS @ 1 AND AUTO @ 0= OR  TICKS @ 3 AND 1 = 0= AND
  IF PATH. THEN  TICKS @ 7 AND 2* PANEL + @ EXECUTE ;
: FLY ( -- )                               \ to the ground, or Q
  CLOCK0  BEGIN  VSYNC SPRITES UPLOAD  1 TICKS +!
    CLOCK CONTROLS PHYSICS ALT!  ?VIEW SHOW ROAR
   ALT @ 1 <  QUITS @ OR UNTIL ;
\ ==== lander: how the flight begins
: START ( -- )  MOON!  NEAR OFF  LABELS  UNMSG  LAND  34 EARTH
  300 RND 80 + S>F PX 2!   F# 1200 PY 2!
  LEVEL @ 6 * 30 + 80 MIN S>F VX 2!   F# -6 VY 2!
  F# 9 ANG 2!  9 AI !  0 0 RATE 2!  0 0 THR 2!  0 KT !
  840 LEVEL @ 40 * - 440 MAX S>F FUEL 2!
  QUITS OFF  NEWPAD HIGHEST  0 TICKS !  ALT! ;
: IDLE ( ms -- )   \ or until a button, key
  MS16 BEGIN  VSYNC SPRITES BEEPS BUTTONS
    2DUP MS16 SWAP - U<  PRESS @ OR LKEY OR UNTIL 2DROP ;
\ ==== lander: judged on the ground
VARIABLE WHY                               \ a counted string
: SAY: ( "name" -- )  CREATE 34 WORD COUNT DUP C,
  HERE OVER ALLOT SWAP CMOVE ;
SAY: MISSED YOU MISSED THE PAD"
SAY: HARD TOO FAST DOWN"
SAY: SKID TOO FAST SIDEWAYS"
SAY: TILT NOT UPRIGHT"
: VERDICT ( -- points | 0 )
  X@ 6 - 3 RSHIFT PADAT  X@ 6 + 3 RSHIFT PADAT
  OVER = 0= IF DROP 0 THEN
  DUP 0= IF MISSED WHY ! THEN
  AI @ 11 14 WITHIN 0= IF DROP 0 TILT WHY ! THEN
  VX 2@ FABS F# 2 F> IF DROP 0 SKID WHY ! THEN
  VY 2@ F# -3 F< IF DROP 0 HARD WHY ! THEN ;
\ ==== lander: a landing
: PARK ( -- )   \ upright, on the ground
  X@ GROUND 7 + S>F PY 2!  F# 12 ANG 2! 12 AI !
  0 0 VX 2! 0 0 VY 2! 0 0 THR 2!  9 3 DO I HIDE LOOP
  SHIP.  VSYNC SPRITES UPLOAD ;
: FLAG. ( up -- )  PX@ 12 + PY@ ROT - 28 9 11 SPR ;
: LANDED ( points -- )  QUIET
  100 * FUEL 2@ F>S 4 / +  VY 2@ F# -1 F> IF 50 + THEN
  DUP SCORE +!  PARK  .TOP .VS .HS .THR .ALT
  S" THE EAGLE HAS LANDED" 5 MSG   5 14 7 UPUT
  12 0 DO  I FLAG.  I 4 / 3 AND 3 * 36 + I 3 AND 4 * + 110 BEEP
    120 IDLE  LOOP  4000 IDLE ;
\ ==== lander: a crash
CREATE PARTS 64 ALLOT   \ x y vx vy, 1/16 pixel
: PARTS! ( -- )  PARTS 64 BOUNDS DO
    PX@ 8 - 16 * I !  PY@ 8 - 16 * I 2 + !
    65 RND 32 - I 4 + !  60 RND -70 + I 6 + !  8 +LOOP ;
CREATE HEAT 15 C, 11 C, 9 C, 8 C, 6 C, 14 C,
: PARTS. ( frame -- )  8 0 DO  PARTS I 8 * + >R
    R@ 4 + @ R@ +!  R@ 6 + @ R@ 2 + +!  1 R@ 6 + +!
    R@ @ 16 /  R> 2 + @ 16 /  24  3 PICK 24 / 5 MIN HEAT + C@
    I SPR  LOOP DROP ;
: CRASHED ( -- )  QUIET  .TOP .VS .HS .ALT  PARTS! 8 HIDE
  31 6 SND  0 11 SND 60 12 SND  16 2 VOL  0 13 SND
  S" CRASH" 5 MSG  WHY @ COUNT 7 MSG
  140 0 DO  VSYNC SPRITES  I PARTS.  LOOP
  8 0 DO I HIDE LOOP  QUIET 2500 IDLE ;
\ ==== lander: big letters
CREATE GRAD 241 C, 241 C, 241 C, 177 C, 177 C, 177 C, 161 C,
  161 C, 145 C, 145 C, 145 C, 129 C, 129 C, 97 C, 97 C, 97 C,
CREATE BB 32 ALLOT   \ 2 upper, 2 lower places
: DOUBLE ( b -- u )  0 SWAP 8 0 DO  DUP 128 AND IF
    SWAP 4 * 3 + ELSE SWAP 4 * THEN  SWAP 2*  LOOP DROP ;
: BIG ( char col row -- )  256 * SWAP 8 * + >R  GLYPH
  8 0 DO  GB I + C@ DOUBLE  I 3 AND 2* I 4 AND 4 * + BB +
    OVER 8 RSHIFT OVER C!  OVER 8 RSHIFT OVER 1+ C!
    8 + 2DUP C! 1+ C!  LOOP
  BB 16 R@ VMOVE  BB 16 + 16 R@ 256 + VMOVE
  R> 8192 +  2 0 DO  GRAD 8 2 PICK VMOVE
    GRAD 8 + 8 2 PICK 256 + VMOVE  8 +  LOOP DROP ;
: BIGS ( a n col row -- )  2SWAP BOUNDS DO
    I C@ 2 PICK 2 PICK BIG  SWAP 2 + SWAP  LOOP 2DROP ;
\ ==== lander: the title
: TITLE ( -- 0 quit | 1 fly | 2 demonstration )
  MOON! NEAR OFF LAND  6144 96 32 VFILL  SPRITES0 80 EARTH
  S" LUNAR LANDER" 4 3 BIGS
  S" HIGH SCORE" 9 0 TEXT  HIGH @ 5 20 0 UPUT
  S" BUTTON 1 OR SPACE TO FLY" 5 MSG
  S" P AUTOPILOT  T PATH  Q QUIT" 7 MSG
  NEAR ON  X@ 128 - WX !  0 WY !  F# 90 PY 2!  12 AI !
  F# 0.4 THR 2!  MUSIC0  MS16
  BEGIN  1 TICKS +!  SHIP.  VSYNC SPRITES UPLOAD
    MUSIC BUTTONS  LKEY
    DUP 81 = OVER 27 = OR PRESS @ 8 AND OR IF 2DROP 0 EXIT THEN
    32 = PRESS @ 1 AND OR IF DROP 1 EXIT THEN
  MS16 OVER - 24000 U> UNTIL DROP 2 ;
\ ==== lander: a game, and the demonstration
: FLIGHT ( -- )  START FLY  QUIET
  QUITS @ 0= IF  VERDICT ?DUP IF LANDED ELSE
    CRASHED -1 LMS +! THEN THEN  QUIET ;
: GAME ( -- )  0 SCORE !  1 LEVEL !  3 LMS !  PATH ON  AUTO OFF
  BEGIN  LMS @ >R FLIGHT  LMS @ R> = IF 1 LEVEL +! THEN
    QUITS @ LMS @ 0= OR UNTIL
  LMS @ 0= IF UNMSG S" GAME OVER" 6 MSG 3000 IDLE THEN
  SCORE @ HIGH @ UMAX HIGH ! ;
: DEMO ( -- )  0 SCORE !  1 LEVEL !  1 LMS !  PATH ON  1 AUTO !
  FLIGHT ;
\ ==== lander: LANDER
: SETUP ( -- )  ?VDP ?FPP  8 0 DO LREGS I + C@ I VREG LOOP
  VOFF  LETTERS LOOKS SPRITES0 QUIET
  SAT 49 6912 VMOVE  0 768 PICNAMES
  MS16 1 OR LSEED ! ;
VARIABLE READY   \ the pictures are drawn
: DRAWN ( -- )  READY @ 0= IF ." One moment.. " TRIG ROCK! TUNE
  SHIPS! READY ON THEN ;
: (LANDER) ( -- )  SETUP VON  BEGIN TITLE  QUIET DUP WHILE
    1 = IF GAME ELSE DEMO THEN REPEAT DROP ;
: LANDER ( -- )  ?FPP DRAWN  ['] (LANDER) CATCH
  QUIET VOFF  CR THROW ;
BASE !
