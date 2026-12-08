( 58 LB - pattern planting: PLANTL walks a pair list, planting )
( PCX+dx, PCY+dy cells; PATTERN n clears the 64x64 board and   )
( plants pattern n 1-7.  PTAB maps n to its pair list.         )
VARIABLE PX  VARIABLE PY  VARIABLE PCX  VARIABLE PCY
: PLANTL ( a -- )
  BEGIN DUP C@ 99 = 0= WHILE
    DUP C@ 128 XOR 128 - PCX @ + PX ! 1+ DUP C@ 128 XOR 128 -
    PCY @ + PY ! 1+ PX @ PY @ PLANTAT REPEAT DROP ;
CREATE PTAB 14 ALLOT
: PTAB! ( a n -- ) 2* PTAB + ! ;
PBLNK 0 PTAB!  PTOAD 1 PTAB!  PBEAC 2 PTAB!  PGLID 3 PTAB!
PLWSS 4 PTAB!  PPULS 5 PTAB!  PRPEN 6 PTAB!
: PATTERN ( n -- ) DZM-INIT 32 PCX ! 32 PCY !
  DUP 1- 6 U> IF DROP ." bad pattern" EXIT THEN
  1- 2 * PTAB + @ PLANTL ;
