\ PROFILE -- where a Z80 program spends its time, and on what instructions.
\
\ Statistical sampling by a background task of the SSP.  The Z80 runs on, and so does the
\ operator's session: the live view is opened and closed at will.
\
\   OSD  SSP Console: Video,  SSP Source File: this file,  Enter SSP Monitor
\   F
\   0 LOADT
\   PROFILE              clear the counts, sample, and watch
\
\   PROF-ON              sample in the background, adding to the counts there are
\   PROF-OFF             stop sampling
\   PROF-VIEW            open the live view
\   PROF-ARM             clear the counts, and sample only between two breakpoints:
\                          B 0 aaaa BP-PROF-START    B 1 bbbb BP-PROF-STOP
\   PROF-CLEAR           clear the counts
\   $lo $hi PROF-RANGE   count only instructions at these logical addresses
\   PROF-ALL             count all of them again
\   .PROF                show the result once
\   PROF-DUMP            all counts as text: logical and physical address, time
\                        samples, instructions, not followed by the next
\                        address, bytes, class (decimal but for the addresses
\                        and bytes)
\
\ Keys of the view: T, I order by time or instructions   P pause   C clear
\ Q close the view; the sampling goes on
\
\ Two kinds of sample, both from the instruction history (ssp_hist), which
\ records without disturbing the Z80:
\   time          the newest entry at random moments, some thousands a second:
\                 what the Z80 is doing then, so slow instructions, wait
\                 states, LDIR and HALT count for as long as they take
\   instructions  the history is held still and 64 entries, picked at random all
\                 over it, are counted: how often instructions are executed.  One
\                 that repeats in place (LDIR, DJNZ $) counts once each time it
\                 is reached
\ The Z80 is parked, for some microseconds, only to read the bytes of an instruction not
\ seen before and to disassemble one that is new on the screen.  While somebody has it
\ stopped nothing is counted.
\
\ The source of the file to load is ssp/fw/apps/profile.fs; tools/ssp_loadable.py
\ makes it.  Uses the monitor's words GC@ DZ-OP M-XLATE Z-TAKE Z-GIVE and others.

\ ---- where it goes ----------------------------------------------------------------
\ Code and tables go into the SSP's RAM.  After a typed COMPILETOFLASH the code goes into
\ the unused part of the monitor's ROM instead, and is still there after a Reset SSP.
\ A second copy would only take room: then, or without the room, the load ends here.
: pr-end ( -- )  -1 ld-po ld-lv ! ;       \ the loader's position: end of the text
: pr-load ( -- )
  s" pr-n" find drop ?dup if
    ." THE PROFILER IS LOADED ALREADY ("
    addrinram? if ." Reset SSP" else ." SSP Monitor ROM, picked again," then
    ."  removes it)" cr  pr-end exit
  then
  here addrinram? if
    unused $C800 <
  else
    unused $4400 <  compiletoram unused $8800 < or  compiletoflash
  then
  if ." NOT ENOUGH ROOM FOR THE PROFILER" cr  pr-end then ;
pr-load

BASE @ DECIMAL

\ @include ssp/fw/apps/z80class.fs

\ ---- the table: one entry for each instruction address seen ---------------------
\  0 key: HIST_ENT0 (logical A15:14, physical address) + bit 30, + bit 31 when the
\    bytes have been read;  4 time samples;  8 instructions;  12 of those, how many
\    were not followed by one of the next 4 addresses;  16 the instruction's bytes
1536 constant pr-n
1400 constant pr-full                     \ some stay free: they end the searches
20 constant pr-e
pr-n pr-e * buffer: pr-t
0 variable pr-used

0 variable pr-ts                          \ time samples counted
0 variable pr-xs                          \ instructions counted
0 variable pr-lost                        \ samples with no room in the table
0 variable pr-out                         \ time samples outside the range
0 variable pr-lo   $FFFF variable pr-hi
-1 variable pr-last                       \ newest entry of the last history
0 variable pr-init                        \ the tables hold counts (RAM: not after a reset)
0 variable pr-on                          \ 0 off, 1 waiting for BP-PROF-START, 2 sampling
0 variable pr-pause
4 variable pr-by                          \ order: 4 time, 8 instructions

: pr-log ( key -- a )  dup 28 rshift 3 and 14 lshift  swap $3FFF and or ;
: pr-phys ( key -- a )  $0FFFFFFF and ;
: pr-in? ( key -- f )  pr-log pr-lo @ -  pr-hi @ pr-lo @ -  u<= ;
: pr-entry ( i -- e )  pr-e * pr-t + ;

0 variable pr-k
: pr-new ( e -- e | 0 )
  pr-used @ pr-full < 0= if drop 0 exit then
  1 pr-used +!  pr-k @ over ! ;
: pr-find ( ent0 -- e | 0 )
  $40000000 or dup pr-k !
  $9E3779B1 *  pr-n um* nip               \ spreads the addresses over the table
  begin
    dup pr-n = if drop 0 then  dup pr-entry
    dup @ $7FFFFFFF and
    dup pr-k @ = if drop nip exit then
    0= if nip pr-new exit then
    drop 1+
  again ;

\ ---- sampling --------------------------------------------------------------------
1 variable pr-seed
: pr-rnd ( -- u )                         \ xorshift
  pr-seed @ dup 13 lshift xor dup 17 rshift xor dup 5 lshift xor dup pr-seed ! ;
0 variable pr-nxt                         \ when to take the next time sample
: pr-next ( -- )  pr-rnd 255 and 20 +  SSP_TICK_US @ +  pr-nxt ! ;     \ in 20 to 275 us
: pr-hclr ( -- )                          \ empty the history, record, show the newest
  SSP_HIST_CTL_EN SSP_HIST_CTL_CLR or SSP_HIST_CTL !  0 SSP_HIST_IDX ! ;
: pr-time1 ( -- )
  \ nothing since the history was emptied: still at the instruction before (HALT)
  SSP_HIST_ENT1 @ $3FF and if SSP_HIST_ENT0 @ dup pr-last ! else pr-last @ then
  dup -1 = if drop exit then
  dup pr-in? 0= if drop 1 pr-out +! exit then
  1 pr-ts +!
  pr-find ?dup if 1 swap 4 + +! else 1 pr-lost +! then ;

: pr-ent ( i -- ent0 )  SSP_HIST_IDX !  SSP_HIST_IDX @ drop  SSP_HIST_ENT0 @ ;
0 variable pr-a
0 variable pr-r
: pr-w1 ( i -- )                          \ count history entry i (not the newest)
  dup pr-ent
  dup pr-in? 0= if 2drop exit then
  SSP_HIST_ENT1 @ $3FF and pr-r !
  1 pr-xs +!  dup pr-log pr-a !
  pr-find dup 0= if 2drop 1 pr-lost +! exit then
  1 over 8 + +!
  swap 1- pr-ent pr-log  pr-a @ - $FFFF and 1- 4 u<  pr-r @ 1 = and
  if drop else 1 swap 12 + +! then ;
: pr-hold ( -- n )                       \ hold the history still; its length
  0 SSP_HIST_CTL !                        \ the Z80 runs on
  m-hcount dup if 0 pr-ent pr-last ! then ;
\ A window: hold the history still, count 64 of it, let it go on.  A few entries per turn of
\ the task, for the other tasks' sake; HIST-BUSY keeps the monitor's T out meanwhile.
0 variable pr-wn                          \ entries still to count (0: no window open)
0 variable pr-wi  0 variable pr-ws        \ steps done, their size
: pr-wclose ( -- )  0 pr-wn !  pr-hclr pr-next  0 hist-busy ! ;
: pr-wopen ( -- )
  1 hist-busy !  pr-hold
  dup 2 < if drop pr-wclose exit then
  1- dup 64 min dup pr-wn !  / pr-ws !  0 pr-wi ! ;
: pr-wnext ( -- )
  \ one at random in each step: even steps would fall into step with loops
  pr-rnd $FFFF and pr-ws @ * 16 rshift  pr-wi @ pr-ws @ * + 1+ pr-w1
  1 pr-wi +!  -1 pr-wn +!
  pr-wn @ 0= if pr-wclose then ;
: pr-window ( -- )  pr-wopen begin pr-wn @ while pr-wnext repeat ;

\ ---- the instructions' bytes ----------------------------------------------------------
\ Where to read the instruction: at its logical address if that is still mapped to
\ the same place, else in SDRAM by the physical one
: pr-src ( key -- a true | false )
  dup pr-log m-xlate if
    over pr-phys = if 0 m-pa ! 0 SSP_MD !  pr-log true exit then
  then
  pr-phys dup $8000000 u< if 1 m-pa ! 1 SSP_MD ! true else drop false then ;
: pr-fetch1 ( e -- )
  dup @ pr-src 0= if drop exit then       ( e a )
  0 4 0 do  over i + m-amask and gc@ if i 3 lshift lshift or else drop then  loop
  nip  over 16 + !
  dup @ $80000000 or swap ! ;
\ The Z80 is parked, and the addressing mode ours, from pr{ to }pr: no PAUSE in between
0 variable pr-md
: pr{ ( -- f )  SSP_MD @ m-pa @ 1 lshift or pr-md !  z-take ;
: }pr ( -- )  z-give  pr-md @ dup 1 and SSP_MD !  1 rshift m-pa ! ;
: pr-fetch ( e -- )
  dup @ dup 0<> swap 0< 0= and 0= if drop exit then    \ free, or read already
  pr{ if pr-fetch1 else drop then }pr ;
pr-n variable pr-sw                       \ how far the search for new ones has come
0 variable pr-swt
: pr-sweep ( -- )                         \ 8 entries a turn, the whole table once a second
  pr-sw @ pr-n < if
    8 0 do  pr-sw @ i + pr-entry pr-fetch  loop  8 pr-sw +!
  else
    SSP_TICK_US @ pr-swt @ - 1000000 u< 0= if SSP_TICK_US @ pr-swt !  0 pr-sw ! then
  then ;
: pr-fetch-all ( -- )                     \ now
  pr-n 0 do  i pr-entry pr-fetch  i 63 and 0= if pause then  loop ;

1 variable pr-fresh                       \ the history holds what must not be counted
\ ---- the hooks: called by the monitor's service task, the Z80 parked --------------------
: bp-prof-start ( n type paddr pc by -- )
  2drop 2drop drop
  pr-on @ 1 = if
    2 pr-on !  -1 pr-last !  pr-next
    hist-busy @ 0= if pr-hclr 0 pr-fresh ! then
  then ;
: bp-prof-stop ( n type paddr pc by -- )
  2drop 2drop drop
  pr-on @ 2 = if
    pr-pause @ hist-busy @ or 0= if pr-window then
    1 pr-on !
  then ;

\ ---- the task ----------------------------------------------------------------------------
0 variable pr-us  0 variable pr-secs  0 variable pr-mark
: pr-going? ( -- f )  pr-on @ 2 =  pr-pause @ z-op @ or 0=  and ;
: pr-tick ( -- )                          \ keep the time sampled
  SSP_TICK_US @ dup pr-mark @ -  swap pr-mark !
  pr-going? if pr-us +! else drop then
  begin pr-us @ 1000000 u< 0= while -1000000 pr-us +!  1 pr-secs +! repeat ;
0 variable pr-left                        \ time samples until the next window
: pr-turn ( -- )                          \ one short piece of work
  pr-tick  pr-sweep
  pr-wn @ if 4 0 do pr-wn @ if pr-wnext then loop exit then
  hist-busy @  pr-going? 0=  or if 1 pr-fresh !  pr-next exit then
  pr-fresh @ if 0 pr-fresh !  pr-hold drop pr-hclr pr-next exit then
  SSP_TICK_US @ pr-nxt @ - 0< if exit then
  SSP_CTRL @ SSP_CTRL_Z_BUSRQ_N and if pr-next exit then    \ parked: a breakpoint waits
  pr-time1 pr-next
  -1 pr-left +!  pr-left @ 1 < if 16 pr-left !  pr-wopen then ;
task: pr-task
: pr-start ( -- )  pr-task activate  begin pr-turn pause again ;

\ ---- printing --------------------------------------------------------------------
12 buffer: pr-d
: pr-num ( u -- a n )                     \ decimal, whatever BASE is
  pr-d 12 + swap
  begin 10 u/mod  swap 48 + rot 1- dup >r c!  r> swap ?dup 0= until
  pr-d 12 + over - ;
: pr-u. ( u -- )  pr-num type ;
: pr-u.r ( u w -- )  >r pr-num r> over - 0 max spaces type ;
: pr-pct ( n total -- )                   \ 5 columns
  dup 0= if 2drop 4 spaces 45 emit exit then
  1000 swap u*/ 10 u/mod 3 pr-u.r 46 emit 48 + emit ;
: pr-esc ( -- )  27 emit 91 emit ;
: pr-row ( n -- )  pr-esc pr-u. 72 emit ;
: pr-eol ( -- )  pr-esc 75 emit ;

\ ---- the hot spots ----------------------------------------------------------------
20 constant pr-rows
18 constant pr-w
pr-rows cells buffer: pr-top              \ the busiest entries, in order
0 variable pr-tn
pr-rows cells buffer: pr-rk               \ whose instruction text is in ...
pr-rows pr-w * buffer: pr-rt
: pr-rank ( e -- u )  pr-by @ + @ ;
: pr-top@ ( i -- e )  cells pr-top + @ ;
: pr-ins ( e -- )
  dup pr-rank 0= if drop exit then
  pr-tn @ pr-rows = if
    dup pr-rank pr-rows 1- pr-top@ pr-rank u> 0= if drop exit then
  else 1 pr-tn +! then
  pr-tn @ 1-                              ( e i )
  begin
    dup if over pr-rank over 1- pr-top@ pr-rank u> else false then
  while
    dup 1- pr-top@ over cells pr-top + !  1-
  repeat
  cells pr-top + ! ;
: pr-sort ( -- )
  0 pr-tn !
  pr-n 0 do  i pr-entry dup @ if pr-ins else drop then  i 63 and 0= if pause then  loop ;

0 variable pr-cp  0 variable pr-ce
: pr-cap ( c -- )  pr-cp @ pr-ce @ u< if pr-cp @ c! 1 pr-cp +! else drop then ;
: pr-dis ( key a -- )                     \ the instruction as text at a; within pr{ }pr
  dup pr-w 32 fill  dup pr-cp !  pr-w + pr-ce !
  pr-src 0= if exit then
  hook-emit @ >r  ['] pr-cap hook-emit !  dz-op drop  r> hook-emit ! ;
: pr-texts ( -- )                         \ the text of the rows that changed
  pr-tn @ 0 ?do
    i pr-top@ @ i cells pr-rk + @ <> if
      pr{ if
        i pr-top@ @ dup i cells pr-rk + !  i pr-w * pr-rt + pr-dis
      then }pr pause
    then
  loop ;
: pr-hot ( i -- )                         \ 47 columns
  dup pr-tn @ < 0= if drop 47 spaces exit then
  dup pr-top@
  dup 4 + @ pr-ts @ pr-pct 2 spaces  dup 8 + @ pr-xs @ pr-pct 2 spaces
  @ dup pr-log m-h4 2 spaces  pr-phys m-h7 2 spaces
  pr-w * pr-rt + pr-w type ;

\ ---- the instruction mix ------------------------------------------------------------
32 cells buffer: pr-gi                    \ instructions by group
32 cells buffer: pr-gt                    \ time samples by group
0 variable pr-ct  0 variable pr-cx        \ conditional ones: taken, all
0 variable pr-m-i  0 variable pr-m-t
: pr-add ( slot -- )  cells dup pr-gi + pr-m-i @ swap +!  pr-gt + pr-m-t @ swap +! ;
: pr-mix1 ( e -- )
  dup 4 + @ pr-m-t !  dup 8 + @ pr-m-i !
  dup @ 0< if dup 16 + @ z80-class else 0 then      ( e class )
  dup 64 and if 30 pr-add then  dup 128 and if 31 pr-add then
  31 and dup pr-add
  dup 2 = over 4 = or swap 6 = or if
    pr-m-i @ pr-cx +!  12 + @ pr-ct +!
  else drop then ;
: pr-mix ( -- )
  pr-gi 128 0 fill  pr-gt 128 0 fill  0 pr-ct !  0 pr-cx !
  pr-n 0 do  i pr-entry dup @ if pr-mix1 else drop then  i 63 and 0= if pause then  loop ;
: pr-gname ( g -- )                       \ 18 columns
  case
    0 of ." (not read yet)    " endof     1 of ." Call, RST         " endof
    2 of ." Conditional call  " endof     3 of ." Return            " endof
    4 of ." Conditional return" endof     5 of ." Jump              " endof
    6 of ." Conditional jump  " endof     7 of ." Push, pop         " endof
    8 of ." Load from memory  " endof     9 of ." Store to memory   " endof
    10 of ." Register load     " endof    11 of ." Arithmetic, CP    " endof
    12 of ." Logic             " endof    13 of ." Rotate, shift, bit" endof
    14 of ." Block move, search" endof    15 of ." Input, output     " endof
    16 of ." CPU control, NOP  " endof    17 of ." Forth opcodes     " endof
    30 of ." * reads data      " endof    31 of ." * writes data     " endof
  endcase ;
: pr-mixrow ( i -- )                      \ 30 columns
  dup 17 < if 1+ else dup 17 = if drop 0 else 12 + then then
  dup pr-gname
  cells dup pr-gi + @ pr-xs @ pr-pct 2 spaces  pr-gt + @ pr-ts @ pr-pct ;

\ ---- the screen --------------------------------------------------------------------
: pr-state ( -- )
  pr-on @ 0= if ." OFF     " exit then
  z-op @ if ." STOPPED " exit then
  pr-on @ 1 = if ." WAITING " exit then
  pr-pause @ if ." PAUSED  " else ." SAMPLING" then ;
: pr-show ( keys? -- )
  pr-sort pr-texts pr-mix
  1 pr-row ."  Z80 PROFILE  " pr-state 2 spaces pr-secs @ pr-u. ."  s  "
  pr-ts @ pr-u. ."  time samples  " pr-xs @ pr-u. ."  instructions" pr-eol
  3 pr-row pr-by @ 4 = if ." TIME% instr%" else ." time% INSTR%" then
  ."   addr  physical instruction        |MIX              instr%  time%" pr-eol
  pr-rows 0 do
    i 4 + pr-row  i pr-hot ."  |"  i pr-mixrow  pause
  loop
  24 pr-row ."  " pr-used @ pr-u. ."  addresses  " pr-lost @ pr-u. ."  no room  "
  pr-out @ pr-u. ."  out of range  conditions met " pr-ct @ pr-cx @ pr-pct ." %" pr-eol
  25 pr-row if ."  T time  I instructions  P pause  C clear  Q close (sampling goes on)" then
  pr-eol ;

\ ---- the operator's words -------------------------------------------------------------
: pr-clear ( -- )
  begin pr-wn @ while pause repeat        \ not under an open window
  pr-t pr-n pr-e * 0 fill  pr-rk pr-rows cells 0 fill
  0 pr-used !  0 pr-ts !  0 pr-xs !  0 pr-lost !  0 pr-out !
  0 pr-us !  0 pr-secs !  1 pr-fresh ! ;
: pr-ready ( -- )                         \ after loading, and after a reset
  pr-init @ if exit then
  pr-clear  SSP_TICK_US @ dup pr-mark ! 1 or pr-seed !
  1 pr-init !  pr-start ;
0 variable pr-due                         \ when the screen was drawn
0 variable pr-end                         \ close the view
: pr-key ( c -- )
  m-up case
    [char] T of 4 pr-by ! endof
    [char] I of 8 pr-by ! endof
    [char] C of pr-clear endof
    [char] P of pr-pause @ 0= pr-pause ! endof
    [char] Q of 1 pr-end ! endof
    drop exit
  endcase
  SSP_TICK_US @ 1000000 - pr-due ! ;      \ show the effect at once
: prof-view ( -- )
  pr-ready  0 pr-end !
  pr-esc ." 2J" pr-esc ." ?25l"
  SSP_TICK_US @ 1000000 - pr-due !
  begin
    pause
    key? if key pr-key then
    SSP_TICK_US @ pr-due @ - 1000000 u< 0= if SSP_TICK_US @ pr-due !  1 pr-show then
    pr-end @  z-op @ or  m-console? 0= or   \ closed; the Z80 stopped; the console is gone
  until
  pr-end @ 0= if 0 pr-show then
  25 pr-row pr-eol pr-esc ." ?25h"
  z-op @ if ."  THE Z80 IS STOPPED (MON, then RUN or G, lets it go on)" else
    pr-on @ if ."  THE SAMPLING GOES ON (PROF-OFF STOPS IT)" then
  then cr ;
: prof-clear ( -- )  pr-ready pr-clear ;
: prof-on ( -- )  pr-ready  0 pr-pause !  2 pr-on !  z-run drop ;
: prof-off ( -- )  0 pr-on !  0 pr-pause ! ;
: prof-arm ( -- )  prof-clear  0 pr-pause !  1 pr-on !  z-run drop ;
: profile ( -- )  prof-clear prof-on prof-view ;
: .prof ( -- )  pr-ready  pr-fetch-all  pr-esc ." 2J" 0 pr-show cr ;
: prof-range ( lo hi -- )  $FFFF and pr-hi !  $FFFF and pr-lo ! ;
: prof-all ( -- )  0 $FFFF prof-range ;
: prof-dump ( -- )
  pr-ready  pr-fetch-all  cr pr-n 0 do
    i pr-entry dup @ if
      dup @ dup pr-log m-h4 space pr-phys m-h7
      dup 4 + @ 9 pr-u.r  dup 8 + @ 9 pr-u.r  dup 12 + @ 9 pr-u.r  space
      dup 16 + 4 0 do dup i + c@ m-h2 loop drop
      dup @ 0< if 16 + @ z80-class else drop 0 then 4 pr-u.r cr
      pause
    else drop then
  loop ;
BASE !
: pr-hello ( -- )
  ." PROFILE PROF-ON PROF-OFF PROF-VIEW PROF-ARM PROF-CLEAR" cr
  ." PROF-RANGE PROF-ALL .PROF PROF-DUMP" cr ;
pr-hello
