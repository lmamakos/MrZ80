( 156 GLIFE in Forth - the words to use                      )
(   n seed FLIFE!   as GLIFE!, all in Forth                  )
(   n GCOMPARE      time both for n generations              )
(   GFORTH GCODE    which one GLIFE, GLIFE! and GRUN use     )
: GFORTH ['] FSUMS 'SUMS ! ['] FSTEP 'STEP !
  ['] FPAINT 'PAINT ! ['] FTAB 'FT ! FTAB ;
: FLIFE! ( n u -- ) GFORTH GLIFE! GCODE ;
: GHASH ( -- u ) 0  GB 4242 OVER + SWAP DO 31 * I C@ + LOOP ;
: GTIME ( n -- u ) GCLEAR 1234 GSEED 4000 GSPARK
  MS@ ROT DUP >R GRUN GSINCE R> UM/MOD SWAP DROP GOFF ;
: GCOMPARE ( n -- ) 1 MAX  GFORTH DUP GTIME GHASH
  ROT GCODE GTIME GHASH  ROT = 0= IF ." BOARDS DIFFER" THEN
  CR ." Forth " OVER U. ." ms, machine code " DUP U.
  ." ms a generation: " >R 10 UM* R> UM/MOD SWAP DROP
  0 <# # 46 HOLD #S #> TYPE ." x" CR ;
