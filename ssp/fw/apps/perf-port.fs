\ perf-port.fs -- the SSP's port of the performance counter words
\ (forth/perf/perf.fth): the counters are read through the Z80's port $D9
\ while the Z80 is parked, so measuring costs the measured program nothing.
\
\ A running Z80 is parked for the time of the read (about a millisecond) and let go.

96 buffer: pf-a      96 buffer: pf-b       96 buffer: pf-c
96 buffer: pf-sum    96 buffer: pf-least   96 buffer: pf-most
8 buffer: pf-w  8 buffer: pf-x  8 buffer: pf-y  24 buffer: pf-t
0 variable pf-cy  0 variable pf-u  0 variable pf-runs

$D9 constant pfp
: pf-get ( set -- f )
  1 pfp m-io! 0= if drop false exit then
  96 0 do pfp m-io@ 0= if drop false unloop exit then  over i + c! loop
  drop true ;
: pf-park ( xt -- f )                       \ run it ( -- f ) with the Z80 parked
  SSP_CTRL @ m-fctl !
  m-fctl @ SSP_CTRL_Z_BUSRQ_N and 0= if m-fctl @ SSP_CTRL_Z_BUSRQ_N or SSP_CTRL ! then
  m-parked? if 0 SSP_WDG_PARK_KICK !  execute else drop false then
  m-funpark ;
0 variable pf-set
: pf-get1 ( -- f )  pf-set @ pf-get ;
: pf-clr1 ( -- f )  2 pfp m-io! ;
: pf-ok ( f -- )  0= if ." Z80 I/O FAILED" cr then ;
: perf-read ( set -- )  pf-set !  ['] pf-get1 pf-park pf-ok ;
: perf-reset ( -- )  ['] pf-clr1 pf-park pf-ok ;
: pf-more ( -- f )  pf-get1 if pfp m-io@ if 0= else false then else false then ;
: perf? ( -- f )  pf-c pf-set !  ['] pf-more pf-park ;
: perf-start ( -- )  pf-b perf-read  96 0 do pf-b i + c@ pf-a i + c! loop ;
