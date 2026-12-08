( 56 LB - Conway Life benchmark series: monochrome Dazzler, )
( pattern and soup starts, microsecond timing.  Load 50 63 )
( THRU.  See block 63 for the suites.                       )
CREATE PAIRM 0 C, 15 C, 240 C, 255 C,  ( white nybble pairs )
: DZ-INIT ( -- ) 48 DZMODE PC!  WIN 9 RSHIFT 128 OR DZCTRL PC!
  PAIRC PAIRV !  WIN 2048 0 FILL  ROWS 1024 0 FILL
  ROWS CUR !  ROWS 512 + NXT ! ;
: DZM-INIT ( -- ) DZ-INIT  40 DZMODE PC!  PAIRM PAIRV ! ;
CREATE PBLNK  0 C, 0 C,  1 C, 0 C,  2 C, 0 C,  99 C,
CREATE PTOAD  1 C, 0 C,  2 C, 0 C,  3 C, 0 C,
  0 C, 1 C,  1 C, 1 C,  2 C, 1 C,  99 C,
CREATE PBEAC  0 C, 0 C,  1 C, 0 C,  0 C, 1 C,  1 C, 1 C,
  2 C, 2 C,  3 C, 2 C,  2 C, 3 C,  3 C, 3 C,  99 C,
CREATE PGLID  1 C, 0 C,  2 C, 1 C,  0 C, 2 C,  1 C, 2 C,
  2 C, 2 C,  99 C,
