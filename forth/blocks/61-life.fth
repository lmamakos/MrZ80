( 61 LB - panel generation, writing only the changed LEDs )
VARIABLE LX  VARIABLE NC
: 3C@ ( a -- x y z ) DUP C@ SWAP 1+ DUP C@ SWAP 1+ C@ ;
: PSUMS ( x -- )  PS + DUP 3C@ FA C2 ! S1 !
  34 + 3C@ FA QQ !  C2 @ XOR VX ! ;
: LEDS ( diff -- )  BEGIN DUP WHILE
    DUP 1 AND IF LX @ FPTR PC!  NC @ 1 AND FPBIT PC! THEN
    NC @ 1 RSHIFT NC !  32 LX +!  1 RSHIFT
  REPEAT DROP ;
: PCOL ( x -- )  DUP PSUMS  DUP PB + C@ RULE
  OVER PB + C@ OVER XOR ?DUP IF  ( x new diff )
    >R DUP NC ! OVER PB + C!  LX !  R> LEDS
  ELSE 2DROP THEN ;
: FPGEN ( -- )  32 0 DO I PSUM LOOP  PS PGHOST  PS 34 + PGHOST
  32 0 DO I PCOL LOOP ;
