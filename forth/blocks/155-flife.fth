( 155 GLIFE in Forth - one row                               )
: FCELLS ( a -- )                        ( 16 cells           )
  DUP @ DUP FRULE ROT OVER OVER !        ( now next a         )
  22 + DUP @ >R  ROT DUP ROT !           ( next now  R: before )
  SWAP OVER OVER XOR  ROT DUP R> XOR     ( next xor now xor   )
  ROT OR  ROT SWAP  DUP IF FTWO ELSE 2DROP DROP THEN ;
: FSTEP ( row params -- ) DROP  GS FS !
  20 0 DO I FC !  DUP I + FCELLS  2 +LOOP DROP ;
