( 154 GLIFE in Forth - drawing, and one row                  )
( FT: the two colors for 2 cells, by 4 bits: now, next       )
GP 10 + CONSTANT FB  VARIABLE FC  CREATE FT 32 ALLOT
: FCOL ( n -- c ) DUP 2/ 2/ 1 AND 2* SWAP 1 AND + GP + C@ ;
: FTAB 16 0 DO I FCOL I 2/ FCOL >< OR I 2* FT + ! LOOP ;
: FLINE ( u -- ) FAT
  FB 8 + FB DO I C@ DUP 188 PC! 188 PC! LOOP ;
: FDRAW ( now next -- )                 ( 8 cells, 16 x 2     )
  FB 8 + FB DO  OVER 3 AND 2* 2*  OVER 3 AND + 2* FT + @ I !
    2/ 2/ SWAP 2/ 2/ SWAP  2 +LOOP DROP DROP
  FC @ 2* 2* 2* 2*  DUP GP 4 + @ + FLINE  GP 6 + @ + FLINE ;
: FTWO ( now next mask -- )              ( 16 cells           )
  >R  R@ 255 AND IF OVER OVER FDRAW THEN
  R> 255 U> IF 1 FC +! >< SWAP >< SWAP FDRAW ELSE DROP DROP
  THEN ;
