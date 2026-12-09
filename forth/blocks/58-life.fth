( 58 LB - the rule: 3x3 sum = 3, or 4 and alive now )
VARIABLE S1  VARIABLE C2  VARIABLE QQ  VARIABLE VX
: 3@ ( a -- x y z ) DUP @ SWAP CELL+ DUP @ SWAP CELL+ @ ;
: SUMS ( a -- )  DUP 3@ FA C2 ! S1 !
  528 + 3@ FA QQ !  C2 @ XOR VX ! ;
: RULE ( self -- next )
  S1 @ VX @ OR INVERT AND  C2 @ QQ @ XOR AND
  S1 @ VX @ AND  QQ @ INVERT AND  OR ;
( PATCH: the 2 window bytes of 8 cells x 2 rows )
: PATCH ( top bot a -- )  >R
  2DUP 15 AND BT + C@ SWAP 15 AND TT + C@ OR R@ C!
  4 RSHIFT 15 AND BT + C@ SWAP 4 RSHIFT 15 AND TT + C@ OR
  R> 1+ C! ;
