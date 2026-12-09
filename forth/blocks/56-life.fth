( 56 LB - Life benchmark, load with 50 63 THRU, run: LB-ALL )
( 8 or 16 cells at once; each row sum is computed only once. )
( BD: 64x64 as 4 columns of 64 words.  SS: their row sums,   )
( low bit then 528 bytes on the high bit, 66 rows per column )
CREATE BD 512 ALLOT   CREATE SS 1056 ALLOT
( x4 Dazzler: top / bottom nybble to the bits of a byte      )
CREATE TT 0 C, 1 C, 2 C, 3 C, 16 C, 17 C, 18 C, 19 C,
  32 C, 33 C, 34 C, 35 C, 48 C, 49 C, 50 C, 51 C,
CREATE BT 0 C, 4 C, 8 C, 12 C, 64 C, 68 C, 72 C, 76 C,
  128 C, 132 C, 136 C, 140 C, 192 C, 196 C, 200 C, 204 C,
VARIABLE CB  VARIABLE LB  VARIABLE RB  VARIABLE SB
: COL ( j -- a ) 3 AND 128 * BD + ;
: SCOL ( j -- a ) 132 * SS + CELL+ ;  ( row 0 of column j )
