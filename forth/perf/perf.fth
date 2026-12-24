\ perf.fth -- the performance counters of port $D9 in Forth, shared by
\ CamelFORTH (blocks 132 on) and the SSP monitor.  README.md has the
\ words, the rules for this file and what a port must define.
\
\ A set of counters is 12 numbers of 8 bytes, least significant byte
\ first, as the port delivers them.  Three sets:
\   PF-A, PF-B  what PERF-START found: B at the start itself; B - A is
\               what the measuring costs (A = B if it costs nothing)
\   PF-C        read at the end, then the result: C - B - (B - A)
\ Everything works on bytes, so the cell size does not matter.

\ ==== perf: 8-byte numbers
12 CONSTANT #PERF                  \ counters
: PF-N ( n set -- a )  SWAP 8 * + ;
: PF-COPY ( a1 a2 -- )
  8 0 DO  OVER I + C@  OVER I + C!  LOOP  2DROP ;
: PF-0= ( a -- f )  0  8 0 DO  OVER I + C@ OR  LOOP  NIP 0= ;
: PF+ ( a1 a2 -- )                 \ add the first to the second
  0 PF-CY !  8 0 DO
    OVER I + C@  OVER I + C@ +  PF-CY @ +
    DUP 8 RSHIFT PF-CY !  OVER I + C!
  LOOP  2DROP ;
: PF< ( a1 a2 -- f )
  8 0 DO  OVER 7 + I - C@  OVER 7 + I - C@
    2DUP = IF 2DROP ELSE < NIP NIP UNLOOP EXIT THEN
  LOOP  2DROP 0 ;
\ ==== perf: division, printing
: PF-DIV ( a u -- rem )            \ divide the number at a by u
  PF-U !  0  8 0 DO                \ top byte first: ( a rem )
    OVER 7 + I -  DUP C@  ROT 256 UM*  >R + R>
    PF-U @ UM/MOD  ROT C!
  LOOP  NIP ;
: PF. ( a w -- )                   \ print, decimal, w columns
  SWAP PF-W PF-COPY  0
  BEGIN  PF-W 10 PF-DIV 48 +  OVER PF-T + C!  1+
    PF-W PF-0= UNTIL
  SWAP OVER - 0 MAX SPACES
  BEGIN  ?DUP WHILE  1- DUP PF-T + C@ EMIT  REPEAT ;
: PF-U. ( u w -- )                 \ the same, u < 65536
  PF-X 8 0 FILL  SWAP DUP PF-X C!  8 RSHIFT PF-X 1+ C!
  PF-X SWAP PF. ;
\ ==== perf: start and end of a measurement
\ PERF-START ( -- ) is the port's
: PF-DIFF ( n -- )                 \ C = C - 2B + A, at least 0
  0 PF-CY !  8 0 DO  DUP 8 * I +
    DUP PF-C + C@  OVER PF-A + C@ +  OVER PF-B + C@ 2* -
    PF-CY @ +  512 +  DUP 8 RSHIFT 2 - PF-CY !
    SWAP PF-C + C!
  LOOP
  PF-CY @ 0< IF PF-C PF-N 8 0 FILL ELSE DROP THEN ;
: PERF-DELTA ( -- )                \ the counts since PERF-START
  PF-C PERF-READ  #PERF 0 DO  I PF-DIFF  LOOP ;
\ ==== perf: names
: PF-NAME ( n -- )
  DUP  0 = IF ." Cache read hits    " THEN
  DUP  1 = IF ." Cache read misses  " THEN
  DUP  2 = IF ." Cache write hits   " THEN
  DUP  3 = IF ." Cache write misses " THEN
  DUP  4 = IF ." T-states           " THEN
  DUP  5 = IF ." Instructions       " THEN
  DUP  6 = IF ." I/O reads          " THEN
  DUP  7 = IF ." I/O writes         " THEN
  DUP  8 = IF ." Wait T-states      " THEN
  DUP  9 = IF ." 50 MHz clocks      " THEN
  DUP 10 = IF ." M1 cycles          " THEN
      11 = IF ." Interrupts         " THEN ;
\ ==== perf: hits in percent
: PF-2@ ( a -- u )  DUP C@ SWAP 1+ C@ 256 * + ;
: PF-BIG? ( a -- f )               \ 65536 or more?
  0  8 2 DO  OVER I + C@ OR  LOOP  NIP ;
: PF-PCT ( a -- )                  \ hits at a, then misses
  DUP PF-X PF-COPY  DUP PF-Y PF-COPY  8 + PF-Y PF+
  PF-Y PF-0= IF EXIT THEN
  BEGIN  PF-Y PF-BIG? WHILE
    PF-X 2 PF-DIV DROP  PF-Y 2 PF-DIV DROP  REPEAT
  PF-X PF-2@ 1000 UM*  PF-Y PF-2@ UM/MOD  NIP
  10 /MOD 6 PF-U. ." ." 0 PF-U. ." %" ;
\ ==== perf: the report
: .PERF ( -- )                     \ print the last result
  CR  #PERF 0 DO
    I PF-NAME  I PF-C PF-N DUP 15 PF.
    I 0= I 2 = OR IF PF-PCT ELSE DROP THEN  CR
  LOOP ;
: PERF-STOP ( -- )  PERF-DELTA .PERF ;
\ ==== perf: many runs, average and extremes
: PERF-CLEAR ( -- )                \ forget the runs so far
  0 PF-RUNS !  PF-SUM 96 0 FILL
  PF-LEAST 96 255 FILL  PF-MOST 96 0 FILL ;
: PF-KEEP ( n -- )                 \ counter n of this run
  >R  R@ PF-C PF-N
  DUP R@ PF-SUM PF-N PF+
  R@ PF-LEAST PF-N  2DUP PF< IF 2DUP PF-COPY THEN DROP
  R> PF-MOST PF-N  2DUP SWAP PF< IF 2DUP PF-COPY THEN 2DROP ;
: PERF-LAP ( -- )                  \ end of a run, silent
  PERF-DELTA  1 PF-RUNS +!  #PERF 0 DO  I PF-KEEP  LOOP ;
\ ==== perf: many runs, the table
: .PERF-LAPS ( -- )
  CR  PF-RUNS @ 0= IF ." No runs" CR EXIT THEN
  PF-RUNS @ 0 PF-U. ."  runs"
  12 SPACES ." average           least            most" CR
  #PERF 0 DO
    I PF-NAME
    I PF-SUM PF-N PF-X PF-COPY  PF-X PF-RUNS @ PF-DIV DROP
    PF-X 15 PF.  I PF-LEAST PF-N 16 PF.  I PF-MOST PF-N 16 PF.
    CR
  LOOP ;
PERF-CLEAR
