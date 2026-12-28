( 149 GLIFE - the starting cells                             )
VARIABLE GRND  1 GRND !
: GSEED ( u -- ) DUP 0= IF DROP 1 THEN GRND ! ;
: GRNDX ( -- u ) GRND @ DUP 7 LSHIFT XOR DUP 9 RSHIFT XOR
  DUP 8 LSHIFT XOR DUP GRND ! ;
: GPICK ( n -- u ) GRNDX UM* SWAP DROP ;     ( 0 to n-1 )
( cell to address of its byte, and its bit                   )
: GCELL ( x y -- a m ) GROW OVER 3 RSHIFT +
  SWAP 7 AND 1 SWAP LSHIFT ;
: GSET ( a m -- ) OVER C@ OR SWAP C! ;
: GPLANT ( x y -- ) GCELL GSET ;
( n different cells, at most half the board                  )
: GSPARK ( n -- ) DUP 8000 U> IF DROP 8000 THEN
  BEGIN DUP WHILE BEGIN GW GPICK GH GPICK GCELL 2DUP SWAP C@ AND
    WHILE 2DROP REPEAT GSET 1- REPEAT DROP ;
