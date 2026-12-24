( 130 L3 - the table: ms per generation and speed-up )
: L3FP ( case -- ) FPDRAW ['] FPGEN USRUN  ROT DUP >R L3A 2!
  PB 32 HASH R> L3B ! ;
: .CASE ( case -- ) DUP 0= IF ." Dazzler soup  " THEN
  DUP 1 = IF ." Dazzler R-pent" THEN
  DUP 2 = IF ." Panel soup    " THEN
  3 = IF ." Panel R-pent  " THEN ;
: .MS ( ud -- ) LBN @ UD/ <# # # # 46 HOLD #S #>
  11 OVER - SPACES TYPE ;
( time of a case at speed s, in 10 us per generation )
: L3U ( case s -- u ) L3S ! L3A 2@ LBN @ UD/ 10 UD/ DROP ;
: .GAIN ( case s -- ) OVER SWAP L3U SWAP 0 L3U
  100 UM* ROT DUP >R UM/MOD SWAP R> 1 RSHIFT U< 1+ +
  0 <# # # 46 HOLD #S #> 7 OVER - SPACES TYPE ." x" ;
: L3= ( -- f ) -1  12 4 DO  I 2* L3H + @
  I 3 AND 2* L3H + @ = AND LOOP ;
