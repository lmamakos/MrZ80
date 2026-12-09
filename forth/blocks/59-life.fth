( 59 LB - 64x64 generation: two rows of a column at a time )
VARIABLE BP  VARIABLE WA  VARIABLE VT  VARIABLE VB
: DRAW ( diff -- )
  DUP 255 AND IF VT @ VB @ WA @ PATCH THEN
 -256 AND IF VT @ 8 RSHIFT VB @ 8 RSHIFT WA @ 1+ 1+ PATCH THEN ;
: PAIR ( -- )
  SB @ SUMS BP @ @ RULE VT !
  SB @ CELL+ SUMS BP @ CELL+ @ RULE VB !
  VT @ BP @ @ XOR  VB @ BP @ CELL+ @ XOR  OR ?DUP IF
    VT @ BP @ !  VB @ BP @ CELL+ !  DRAW THEN ;
: GCOL ( j -- ) DUP COL BP !  DUP SCOL 2 - SB !  4 * WIN + WA !
  32 0 DO PAIR 4 BP +! 4 SB +! 16 WA +! LOOP ;
: DZGEN ( -- ) ALLSUMS 4 0 DO I GCOL LOOP ;
: DZDRAW ( -- ) 4 0 DO I COL BP !  I 4 * WIN + WA !  32 0 DO
  BP @ @ VT !  BP @ CELL+ @ VB !  -1 DRAW  4 BP +!  16 WA +!
  LOOP LOOP ;
