( 148 GLIFE - one generation                                 )
( LSUMS adds up each cell of a row and its left and right     )
( neighbors.  LSTEP needs that for the row above, the row    )
( and the one below, in any order; then it changes the row   )
( and draws it: the bytes in which a cell is born or dies,   )
( or did so one generation before.                           )
VARIABLE 'SUMS  VARIABLE 'STEP  VARIABLE 'PAINT
: GCODE ['] LSUMS 'SUMS ! ['] LSTEP 'STEP ! ['] PFILL 'PAINT ! ;
: GSUMS ( row sums -- ) 'SUMS @ EXECUTE ;   GCODE
: GGEN ( -- ) 0 GROW 100 GROW 20 CMOVE
  99 GROW GP 28 + GSUMS  0 GROW GP 26 + GSUMS
  GT 100 0 DO  DUP 2@ GSUMS  DUP 4 + GP 4 + 4 CMOVE
    DUP 2 + @ 42 - GP 'STEP @ EXECUTE  8 +  LOOP DROP ;
( the picture on and off                                     )
220 CONSTANT GCTRL
: GON 128 GCTRL PC! ;  : GOFF 0 GCTRL PC! ;
