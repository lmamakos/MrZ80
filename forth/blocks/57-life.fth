( 57 LB - row sums: each cell plus its left and right )
: RSUM ( y*2 -- )
  DUP CB @ + @ >R
  DUP LB @ + @ 0< NEGATE R@ 2* OR            ( off left )
  OVER RB @ + @ 1 AND NEGATE 32768 AND
  R@ 1 RSHIFT OR                             ( off left right )
  R> SWAP FA                                 ( off s k )
  >R >R SB @ + R> OVER !  528 + R> SWAP ! ;
: GHOST ( a -- )  DUP 126 + @ OVER 2 - !  DUP @ SWAP 128 + ! ;
: ALLSUMS ( -- ) 4 0 DO
    I COL CB !  I 3 + COL LB !  I 1+ COL RB !  I SCOL SB !
    128 0 DO I RSUM 2 +LOOP
    SB @ GHOST  SB @ 528 + GHOST
  LOOP ;
