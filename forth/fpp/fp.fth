\ fp.fth -- floating point for CamelFORTH, with the MrZ80's floating point unit
\ (ports $DA and $DB, Components/FPP).  ../disasm/mkblocks.py makes blocks 160 on
\ of it; load them with  fp .  How to use it: README.md.
\
\ A number is an IEEE single in two cells on the data stack, high half on top, so
\ 2DUP 2SWAP 2OVER 2DROP 2@ 2! work with it.  In stack comments r is such a number.

\ ==== fp: single precision numbers, two cells on the stack
( forth/fpp/README.md: all the words, and how to write 1.5   )
BASE @ DECIMAL
( MCODE name  X, hexbytes  ;MC   as in block 144             )
: MCODE ( "name" -- ) CREATE -3 ALLOT ;
: ;MC ( -- ) 195 C, ['] DROP , ;
: X, ( "hex" -- ) BASE @ >R HEX BL WORD COUNT
  BEGIN DUP WHILE OVER 0 0 ROT 2 >NUMBER 2DROP DROP C,
  2 /STRING REPEAT 2DROP R> BASE ! ;
: ?FPP ( -- )  0 219 PC!  219 PC@ 1 <>
  ABORT" this core has no floating point unit" ;
?FPP
\ @include fpcode.fth
\ ==== fp: arithmetic
: F+ ( r1 r2 -- r )  1 F2 ;   : F- ( r1 r2 -- r )  2 F2 ;
: F* ( r1 r2 -- r )  3 F2 ;   : F/ ( r1 r2 -- r )  4 F2 ;
: D>F ( d -- r )  6 F1 ;         : S>F ( n -- r )  S>D 6 F1 ;
: F>D ( r -- d )  7 F1 ;         \ to the nearest integer
: F>S ( r -- n )  7 F1 DROP ;
: FTRUNC>S ( r -- n )  8 F1 DROP ;
: FNEGATE ( r -- r )  32768 XOR ;  : FABS ( r -- r ) 32767 AND ;
: F0< ( r -- f )  NIP 0< ;  : F0= ( r -- f )  32767 AND OR 0= ;
: F< ( r1 r2 -- f )  5 FCMP -1 = ;
: F> ( r1 r2 -- f )  5 FCMP 1 = ;
: FMIN ( r1 r2 -- r )  2OVER 2OVER F< 0= IF 2SWAP THEN 2DROP ;
: FMAX ( r1 r2 -- r )  2OVER 2OVER F> 0= IF 2SWAP THEN 2DROP ;
: F+! ( r a -- )  DUP >R 2@ F+ R> 2! ;
: FVARIABLE ( "name" -- )  CREATE 0 , 0 , ;
: FCONSTANT ( r "name" -- )  CREATE , , DOES> 2@ ;
\ ==== fp: numbers in the source:  F# 1.622  F# -0.05  F# 45040
( up to 9 digits.  With at most 7 it is the nearest number   )
: F10^ ( n -- r )  1 0 ROT                 \ 0 to 9
  BEGIN DUP WHILE >R 10 1 M*/ R> 1- REPEAT DROP D>F ;
: >F ( a n -- r f )                        \ f = all of it used
  OVER C@ [CHAR] - = DUP >R IF 1 /STRING THEN
  0 0 2SWAP >NUMBER                        ( ud a n )
  DUP IF OVER C@ [CHAR] . = IF
    1 /STRING  DUP >R  >NUMBER             ( ud a n1 )
    2SWAP D>F  R> F10^ F/  2SWAP
  ELSE 2SWAP D>F 2SWAP THEN ELSE 2SWAP D>F 2SWAP THEN
  NIP 0=  R> SWAP >R IF FNEGATE THEN R> ;
: F# ( "number" -- r )  BL WORD COUNT >F 0= ABORT" F# ?"
  STATE @ IF SWAP POSTPONE LITERAL POSTPONE LITERAL THEN ;
IMMEDIATE
\ ==== fp: square root
F# 0.5 FCONSTANT F1/2
: FSQRT ( r -- r )                         \ of 0 or more
  2DUP F0= IF EXIT THEN
  2DUP NIP 1 RSHIFT 8123 + 0 SWAP          \ near it; 3 x Newton
  3 0 DO  2OVER 2OVER F/ F+ F1/2 F*  LOOP  2SWAP 2DROP ;
F# 3.1415927 FCONSTANT FPI    FPI F1/2 F* FCONSTANT FPI/2
FPI FPI F+ FCONSTANT F2PI   FVARIABLE FX2
: FCOEF ( r r1 -- r2 )  F+  FX2 2@ F* ;
\ ==== fp: sine and cosine, right to 6 digits
: FSIN ( r -- r )                          \ radians
  2DUP F2PI F/ F>D D>F F2PI F* F-          \ -pi to pi
  2DUP FABS FPI/2 F> IF  FPI 2OVER F0< IF FNEGATE THEN
    2SWAP F- THEN                          \ -pi/2 to pi/2
  2DUP 2DUP F* FX2 2!
  0 0  F# 0.00000272 FCOEF  F# -0.000198409 FCOEF
  F# 0.008333333 FCOEF  F# -0.166666667 FCOEF
  F# 1 F+  F* ;
: FCOS ( r -- r )  FPI/2 F+ FSIN ;
\ ==== fp: printing, to 6 digits by the unit itself
CREATE FD 4 ALLOT      \ sign and exponent, 3 pairs of digits
CREATE FT 6 ALLOT      \ 6 digits as text
: F>DEC ( r -- )  0 219 PC! 102 218 PC!
  SWAP 2 0 DO DUP 218 PC! 8 RSHIFT 218 PC! LOOP
  BEGIN 218 PC@ 128 AND UNTIL
  4 0 DO  218 PC@ FD I + C!  LOOP
  6 0 DO  FD 3 + I 2/ - C@  I 1 AND 0= IF 4 RSHIFT THEN
    15 AND 48 +  FT I + C!  LOOP ;
: FDIGITS ( n -- )  FT SWAP TYPE ;
: FLEN ( -- n )  1  6 1 DO                 \ without the last 0s
    FT I + C@ 48 <> IF DROP I 1+ THEN  LOOP ;
: F. ( r -- )  2DUP NIP 32640 AND 32640 =
  IF NIP 127 AND IF ." nan " ELSE ." inf " THEN EXIT THEN
  F>DEC  FD C@ 127 AND  DUP 0= IF DROP ." 0 " EXIT THEN
\ ==== fp: printing, continued
  FD C@ 128 AND IF [CHAR] - EMIT THEN      ( e: 0.dddd x 10^e )
  64 -  DUP 1 7 WITHIN IF  DUP FDIGITS
    FLEN OVER > IF [CHAR] . EMIT  FT OVER +  FLEN ROT - TYPE
    ELSE DROP THEN SPACE EXIT THEN
  DUP -4 1 WITHIN IF ." 0."  NEGATE
    BEGIN DUP WHILE [CHAR] 0 EMIT 1- REPEAT DROP
    FLEN FDIGITS SPACE EXIT THEN
  1 FDIGITS  FLEN 1 > IF [CHAR] . EMIT  FT 1+ FLEN 1- TYPE THEN
  [CHAR] E EMIT 1- . ;
BASE !
