( 152 GLIFE in Forth - the rule                              )
( The three words of blocks 145-146 again, without machine   )
( code: same parameters, same board, same picture, but 16    )
( cells at a time.  The sums are in the work area at GS, 12  )
( bytes for 16 cells: 2k+s = a cell and its left and right   )
( neighbors, in the order s s s k k k for the three rows.    )
GP 26 + CONSTANT GS   VARIABLE FS
: FA ( a b c -- sum carry ) >R OVER OVER XOR ROT ROT AND SWAP
  DUP R@ AND ROT OR SWAP R> XOR SWAP ;
: FS3 ( -- sum carry ) FS @  DUP @  OVER 2 + @  ROT 4 + @
  6 FS +!  FA ;
( alive next: the 3x3 sum is 3, or it is 4 and alive now     )
: FRULE ( now -- next ) FS3 FS3 >R  OVER XOR  SWAP R@ XOR
  >R OVER OVER OR INVERT R> AND  >R AND R>  ROT AND
  SWAP R> INVERT AND OR ;
