( 153 GLIFE in Forth - the sums of a row                     )
( w = the 16 cells to the left, a = where the next 16 are    )
: FSUM ( w a -- w a )
  DUP @ 1 RSHIFT  OVER 2 + C@ 1 AND IF 32768 OR THEN >R
  SWAP 0< OVER @ 2* SWAP -               ( a left   R: right )
  OVER @ OVER OVER AND >R XOR  R> R>     ( a xor carry right )
  ROT OVER OVER XOR FS @ !  AND OR FS @ 6 + !  12 FS +!
  DUP @ SWAP 2 + ;
: FSUMS ( row sums -- ) 2* GS - FS !  DUP C@ OVER 20 + C!
  DUP 18 + @ SWAP  10 0 DO FSUM LOOP DROP DROP ;
( the direct-access pointer to place u in the picture memory )
: FAT ( u -- ) DUP 184 PC! >< 185 PC! 0 186 PC! 8 187 PC! ;
VARIABLE 'FT
: FPAINT ( color -- ) 'FT @ EXECUTE  0 FAT
  32768 0 DO DUP 188 PC! DUP 188 PC! LOOP DROP ;
