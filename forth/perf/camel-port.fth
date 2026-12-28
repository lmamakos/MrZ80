\ camel-port.fth -- CamelFORTH port of the performance counter words
\ (README.md).  ../disasm/mkblocks.py packs this and perf.fth into
\ blocks/NN-perf.fth, one block per "\ ====" section.

\ ==== perf: performance counters, port D9h.  Camel port
BASE @ DECIMAL   217 CONSTANT PFP
: PF-BUF ( u "name" -- )  CREATE ALLOT ;
96 PF-BUF PF-A    96 PF-BUF PF-B       96 PF-BUF PF-C
96 PF-BUF PF-SUM  96 PF-BUF PF-LEAST   96 PF-BUF PF-MOST
8 PF-BUF PF-W  8 PF-BUF PF-X  8 PF-BUF PF-Y  24 PF-BUF PF-T
VARIABLE PF-CY  VARIABLE PF-U  VARIABLE PF-RUNS
: PERF-RESET ( -- )  2 PFP PC! ;   \ all counters to zero
\ ==== perf: Camel port, reading
\ The kernel has PERF-READ ( set -- ): latch all, then read them
: PERF? ( -- f )                   \ does this core have them?
  PF-C PERF-READ  PFP PC@ 0= ;     \ 0 after the last, not 255
\ From the latch for A to the one for B, as many words begin and
\ end as from B to the one in  PERF-START PERF-STOP
: PF-A0 PF-A PERF-READ ;  : PF-A1 PF-A0 ;  : PF-A2 PF-A1 ;
: PF-B0 PF-B PERF-READ ;  : PF-B1 PF-B0 ;
: PERF-START ( -- )  PF-A2 PF-B1 ;
\ @core
\ ==== perf: Camel port, counts for other words
: PERF@ ( n -- ud )                \ last result, or all ones
  PF-C PF-N  DUP 4 + @ OVER 6 + @ OR
  IF DROP -1 -1 EXIT THEN
  DUP @ SWAP 2 + @ ;
BASE !
