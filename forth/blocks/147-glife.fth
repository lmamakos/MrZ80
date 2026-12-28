( 147 GLIFE - the board, and what the inner loops need       )
160 CONSTANT GW  100 CONSTANT GH
( A row is 42 bytes, 8 cells each, bit 0 left: 20 for now, a )
( copy of the first, 1 not used, 20 for one generation ago.  )
( Row 100 is a copy of row 0.                                )
CREATE GB 4242 ALLOT  : GROW ( y -- a ) 42 * GB + ;
( parameters: 4 colors RRRGGGBB, picture places, work area,  )
( and at 26 the neighbor sums of 3 rows, 120 bytes           )
CREATE GP 0 C, 28 C, 192 C, 146 C, 142 ALLOT
( where line r of the picture is: 51 lines in each 16 KB     )
: GLINE ( r -- u ) 51 /MOD 16384 * SWAP 320 * + ;
( for each row y: place of the sums of row y+1, row y+1, and )
( the two lines of row y.  Row y has its sums at y MOD 3.    )
: GTAB, 100 0 DO  I 1+ DUP 3 MOD GP + 26 + ,  GROW ,
    I 2* DUP GLINE , 1+ GLINE ,  LOOP ;  CREATE GT  GTAB,
