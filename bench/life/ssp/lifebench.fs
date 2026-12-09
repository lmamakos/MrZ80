\ bench/life/ssp/lifebench.fs -- Conway's Game of Life benchmark, SSP leg.
\
\ The SSP target of the four-way Life benchmark series (bench/life/README.md):
\ the same algorithm, pattern data and report as the CamelFORTH blocks
\ (forth/blocks 50-63), so the numbers compare across the Z80 asm, CamelFORTH
\ and this RISC-V interpreter.  Included by ssp/fw/apps/monitor.fs; from the
\ monitor's FORTH REPL (F) run LB-ALL, LB-SUITE, FP-SUITE, or the individual
\ words: PATTERN n, SPARK n, LBRUN n, FP-PATTERN n, FP-SOUP n, FP-RUN n,
\ with SEED/RNDX/NG/LBN exposed as in the blocks.
\
\ Engine: the bit-plane 64x64 Dazzler board of blocks 51-53 (256 words, 16
\ cells per word, B3/S23 by full-adder neighbour sums, changed words redrawn
\ into the Dazzler window at $A200 through gc!) and the byte-per-cell 32x8
\ front-panel board of blocks 59-60 (changed cells written to the LED
\ framebuffer through $A2/$A6).  Soup: the block-54 seedable 16-bit xorshift
\ (SEED/RNDX/SPARK), so seed 1234 gives the same board on every target.
\
\ Mecrisp cells are 32 bits where the CamelFORTH words are 16; the board
\ keeps its data in bits 0-15 and the few operations that would leak past
\ bit 15 are masked (marked "32-bit" below): LCR's bit-15 test (0< becomes
\ 15 RSHIFT 1 AND) and its 2* (masked to 65535), and RNDX's shift-xor steps.
\ NEWW's INVERT sets bits 16-31 but its result is always ANDed with 16-bit
\ values, so the leak never survives.
\
\ Timing: the 1 MHz SSP_TICK_US register around the generation loop, reported
\ as "us total, ms total, us/gen" like block 61's LBQ (a timed run must stay
\ under 2^31 us; LBN must be >= 1).  gc!/gc! and m-io! need the Z80 parked,
\ so every entry word checks m-need-park first.
DECIMAL

\ ---- constants and Z80 access helpers (blocks 50, 59) ------------------------
$A200 CONSTANT LB-WIN          \ Dazzler window, Z80 logical RAM
14 CONSTANT LB-DZCTRL           \ $0E: Dazzler enable + window base page
15 CONSTANT LB-DZMODE           \ $0F: Dazzler mode
160 CONSTANT LB-FPBRIGHT        \ $A0: panel brightness
162 CONSTANT LB-FPTR            \ $A2: LED framebuffer pointer (auto-inc)
163 CONSTANT LB-FPRGB           \ $A3: LED colour stream
164 CONSTANT LB-FPMODE          \ $A4: panel mode (7 = framebuffer mode)
166 CONSTANT LB-FPBIT           \ $A6: LED framebuffer bit write
: LB-MIO! ( b p -- ) M-IO! DROP ;
: LB-GC! ( b a -- ) GC! DROP ;

\ ---- the 64x64 bit-plane board (blocks 50, 51, 53) ----------------------------
\ Two boards of 256 cells; a cell holds 16 board bits (word i: row i>>2,
\ cells 16*(i&3)+b at bit b, bit 0 = leftmost).  4 bytes per cell here.
CREATE LB-ROWS 2048 ALLOT
0 VARIABLE LB-CUR
0 VARIABLE LB-NXT
0 VARIABLE LB-CI
0 VARIABLE LB-DA                 \ LB-DRAWW's window address
: LB-W@ ( i -- w ) LB-CUR @ SWAP cells + @ ;
: LB-PK ( i -- j ) DUP 252 AND SWAP 1- 3 AND OR ;
: LB-NK ( i -- j ) DUP 252 AND SWAP 1+ 3 AND OR ;
\ r c l: the cells right of, at, and left of every bit of word i; the edge
\ cells come from the neighbouring words (torus wrap within the row).
: LB-LCR ( i -- r c l )
  DUP LB-PK LB-W@ 15 RSHIFT 1 AND >R   \ 32-bit: 0< tested bit 15
  DUP LB-NK LB-W@ 1 AND NEGATE 32768 AND >R
  LB-W@ DUP 2/ 32767 AND R> OR
  SWAP DUP 2* 65535 AND R> OR ;        \ 32-bit: 2* could set bit 16
\ HA/FA add bit-planes: a sum word and a carry word (block 51, verbatim).
: LB-HA ( a b -- sum carry ) 2DUP XOR ROT ROT AND ;
: LB-FA ( a b c -- sum carry )
  >R 2DUP XOR ROT ROT AND SWAP DUP R@ AND ROT OR SWAP R> XOR SWAP ;
\ The rule (block 52, verbatim): a cell is alive next time if it is alive
\ now, and exactly one of x0 c0 is set with x1 clear -- 2 or 3 neighbours.
: LB-NEWW ( i -- w )
  DUP LB-CI !
  4 - 255 AND LB-LCR LB-FA >R
  LB-CI @ LB-LCR SWAP DROP LB-HA >R
  LB-CI @ 4 + 255 AND LB-LCR LB-FA >R
  LB-FA R> R> R> LB-FA >R
  XOR R> INVERT AND
  SWAP LB-CI @ LB-W@ OR AND ;

\ Nybble pairs for the window: a window byte holds 2 cells, even x in the
\ low nibble; PAIRV selects the table (colour for the game, white for the
\ benchmark) -- blocks 53, 56.  Mecrisp has no comma-byte (C,), so the
\ tables and the pattern data are cells, read with @ (the panel board stays
\ byte-per-cell, C@/C!).
CREATE LB-PAIRC 0 , 10 , 160 , 170 ,
CREATE LB-PAIRM 0 , 15 , 240 , 255 ,
0 VARIABLE LB-PAIRV
LB-PAIRC LB-PAIRV !

\ Window byte address of word i: 4 quadrants of 32x32 cells, q = 2*[y>=32]
\ + [x>=32], off = q*512 + yq*16 + xq/2 (doc/DAZZLER.md) -- block 53.
: LB-DADDR ( i -- a )
  DUP 128 AND 3 LSHIFT OVER 124 AND 2 LSHIFT +
  OVER 2 AND 8 LSHIFT + SWAP 1 AND 3 LSHIFT + LB-WIN + ;
\ One word is 16 cells = 8 window bytes; write them through gc!.  The
\ nybble-pair table is cells (see above), so the index is scaled by 4.
: LB-DRAWW ( w i -- )
  LB-DADDR LB-DA !
  8 0 DO
    DUP 3 AND 4 * LB-PAIRV @ + @
    LB-DA @ I +
    LB-GC!
    2 RSHIFT
  LOOP DROP ;
\ The window is Z80 RAM, so clearing it is a gc! loop (block 50 FILLs it).
: LB-WINCLR ( -- ) 2048 0 DO 0 LB-WIN I + LB-GC! LOOP ;
\ Next generation: compute each word from CUR into NXT and draw it if it
\ changed, then swap the two boards (block 53).
: LB-GEN ( -- )
  256 0 DO
    I LB-NEWW DUP I LB-W@ <>
    IF DUP I LB-DRAWW THEN
    I cells LB-NXT @ + !
  LOOP
  LB-CUR @ LB-NXT @ LB-CUR ! LB-NXT ! ;

\ ---- cell access and planting (block 54) --------------------------------------
: LB-CELL ( x y -- a m )
  2 LSHIFT SWAP DUP 4 RSHIFT ROT + cells LB-CUR @ +
  SWAP 15 AND 1 SWAP LSHIFT ;
: LB-LIVE? ( x y -- f ) LB-CELL OVER @ AND SWAP DROP ;
: LB-PLANTAT ( x y -- )
  LB-CELL OVER @ OR OVER ! DUP @ SWAP LB-CUR @ - 2/ 2/ LB-DRAWW ;

\ ---- the soup RNG (block 54): 16-bit xorshift, masked for 32-bit cells -------
0 VARIABLE LB-RND
1 LB-RND !
0 VARIABLE NG
: SEED ( u -- ) DUP 0= IF DROP 1 THEN LB-RND ! ;
: RNDX ( -- u )
  LB-RND @
  DUP 7 LSHIFT XOR 65535 AND         \ 32-bit: mask the <<7 overflow
  DUP 9 RSHIFT XOR
  DUP 8 LSHIFT XOR 65535 AND         \ 32-bit: mask the <<8 overflow
  DUP 0= IF DROP 1 THEN
  DUP LB-RND ! ;
\ Rejection-sample n distinct cells (SPARK), drawing and counting as it goes.
: SPARK ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  4096 MIN 0 NG !
  BEGIN DUP NG @ = 0= WHILE
    BEGIN RNDX 63 AND RNDX 63 AND 2DUP LB-LIVE? WHILE 2DROP REPEAT
    LB-PLANTAT 1 NG +!
  REPEAT DROP ;

\ ---- running and the timing report (blocks 55, 61) ----------------------------
: LB-RUN ( n -- )
  0 NG !
  BEGIN DUP NG @ = 0= WHILE
    LB-GEN 1 NG +!
  REPEAT DROP ;
0 VARIABLE LB-RUNN
0 VARIABLE LB-T0
0 VARIABLE LB-T1
: LB-LBQ ( us -- )
  DUP U. ." us total, "
  OVER 1000 / U. ." ms total, "
  LB-RUNN @ / U. ." us/gen" CR ;
: LBRUN ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-RUNN !
  SSP_TICK_US @ LB-T0 !
  LB-RUNN @ LB-RUN
  SSP_TICK_US @ LB-T1 !
  LB-T1 @ LB-T0 @ - LB-LBQ ;

\ ---- Dazzler init and the pattern table (blocks 56, 57, 58) -------------------
: LB-DZ-INIT ( -- )
  M-NEED-PARK 0= IF EXIT THEN
  48 LB-DZMODE LB-MIO!               \ $0F = $30
  LB-WIN 9 RSHIFT 128 OR LB-DZCTRL LB-MIO!   \ $0E = $D1: on, base $A200
  LB-PAIRC LB-PAIRV !
  LB-WINCLR
  LB-ROWS 2048 0 FILL
  LB-ROWS LB-CUR !
  LB-ROWS 1024 + LB-NXT ! ;
: LB-DZM-INIT ( -- )
  LB-DZ-INIT 40 LB-DZMODE LB-MIO! LB-PAIRM LB-PAIRV ! ;   \ $0F = $28 mono

\ Pattern data: (dx,dy) pairs from the pattern centre as cells, 99-terminated
\ (blocks 56, 57 -- the same values; negative offsets are signed cells, and
\ the panel table skips the pulsar, it does not fit 32x8).
CREATE LB-PBLNK 0 , 0 , 1 , 0 , 2 , 0 ,
    99 ,
CREATE LB-PTOAD 1 , 0 , 2 , 0 , 3 , 0 , 0 , 1 , 1 , 1 , 2 , 1 ,
    99 ,
CREATE LB-PBEAC 0 , 0 , 1 , 0 , 0 , 1 , 1 , 1 , 2 , 2 , 3 , 2 , 2 , 3 ,
    3 , 3 ,
    99 ,
CREATE LB-PGLID 1 , 0 , 2 , 1 , 0 , 2 , 1 , 2 , 2 , 2 ,
    99 ,
CREATE LB-PLWSS 1 , 0 , 2 , 0 , 3 , 0 , 4 , 0 , 0 , 1 , 4 , 1 , 4 , 2 ,
    0 , 3 , 3 , 3 ,
    99 ,
CREATE LB-PRPEN 1 , 0 , 2 , 0 , 0 , 1 , 1 , 1 , 1 , 2 ,
    99 ,
CREATE LB-PPULS -4 , -6 , -3 , -6 , -2 , -6 , 2 , -6 , 3 , -6 , 4 , -6 ,
    -6 , -4 , -1 , -4 , 1 , -4 , 6 , -4 , -6 , -3 , -1 , -3 , 1 , -3 ,
    6 , -3 , -6 , -2 , -1 , -2 , 1 , -2 , 6 , -2 , -4 , -1 , -3 , -1 ,
    -2 , -1 , 2 , -1 , 3 , -1 , 4 , -1 , -4 , 1 , -3 , 1 , -2 , 1 , 2 , 1 ,
    3 , 1 , 4 , 1 , -6 , 2 , -1 , 2 , 1 , 2 , 6 , 2 , -6 , 3 , -1 , 3 ,
    1 , 3 , 6 , 3 , -6 , 4 , -1 , 4 , 1 , 4 , 6 , 4 , -4 , 6 , -3 , 6 ,
    -2 , 6 , 2 , 6 , 3 , 6 , 4 , 6 ,
    99 ,

0 VARIABLE LB-PCX                \ pattern origin
0 VARIABLE LB-PCY
0 VARIABLE LB-PX                 \ current cell
0 VARIABLE LB-PY
\ The pair lists are cells (dx,dy per 4-byte cell, 99-terminated), so the
\ walk reads @ and steps 4; negative offsets are already signed (no 128 XOR
\ 128 - byte sign extension as in the CamelFORTH blocks).
: LB-PLANTL ( a -- )
  BEGIN DUP @ 99 = 0= WHILE
    DUP @ LB-PCX @ + LB-PX !
    4 + DUP @ LB-PCY @ + LB-PY !
    4 + LB-PX @ LB-PY @ LB-PLANTAT
  REPEAT DROP ;
CREATE LB-PTAB 28 ALLOT           \ 7 entries, one cell each
: LB-PTAB! ( a n -- ) cells LB-PTAB + ! ;
LB-PBLNK 0 LB-PTAB!  LB-PTOAD 1 LB-PTAB!  LB-PBEAC 2 LB-PTAB!
LB-PGLID 3 LB-PTAB!  LB-PLWSS 4 LB-PTAB!  LB-PPULS 5 LB-PTAB!
LB-PRPEN 6 LB-PTAB!
\ PATTERN n clears the board and plants pattern n (1-7) at the centre.
: PATTERN ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-DZM-INIT 32 LB-PCX ! 32 LB-PCY !
  DUP 1- 6 U> IF DROP ." bad pattern" EXIT THEN
  1- cells LB-PTAB + @ LB-PLANTL ;

\ ---- the 32x8 front-panel board (blocks 59, 60, 62) ---------------------------
\ Byte-per-cell in every target, so the panel numbers compare 1:1.  Two
\ boards; LB-FBC is the one the LEDs mirror, LB-FNB the one being computed.
CREATE LB-FPB 256 ALLOT
CREATE LB-FPB2 256 ALLOT
0 VARIABLE LB-FS
0 VARIABLE LB-RU
0 VARIABLE LB-RM
0 VARIABLE LB-RD
0 VARIABLE LB-FN
0 VARIABLE LB-FBC
0 VARIABLE LB-FNB
: LB-FPC ( x row -- ) + C@ LB-FS +! ;
: LB-FPCLEAR ( -- )
  LB-FBC @ 256 0 FILL LB-FNB @ 256 0 FILL
  256 0 DO I LB-FPTR LB-MIO! 0 LB-FPBIT LB-MIO! LOOP ;
\ Mode 7 (framebuffer writes on), full brightness, pointer 0, then the
\ 256-LED colour stream: on = white, off = dark blue (block 59).
: FP-INIT ( -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-FPB LB-FBC ! LB-FPB2 LB-FNB !
  7 LB-FPMODE LB-MIO! 255 LB-FPBRIGHT LB-MIO! 0 LB-FPTR LB-MIO!
  256 0 DO 255 LB-FPRGB LB-MIO! 255 LB-FPRGB LB-MIO!
    255 LB-FPRGB LB-MIO! 0 LB-FPRGB LB-MIO! 0 LB-FPRGB LB-MIO!
    9 LB-FPRGB LB-MIO! LOOP
  LB-FPCLEAR ;
: LB-FP-PLANT ( x y -- )
  5 LSHIFT + DUP LB-FBC @ + DUP C@ 1 OR SWAP C!
  DUP LB-FPTR LB-MIO! 1 LB-FPBIT LB-MIO! DROP ;
: LB-FPLIVE? ( x y -- f ) 5 LSHIFT + LB-FBC @ + C@ ;
\ One 32x8 generation on the torus, writing only the changed cells to the
\ LED framebuffer, then swapping the boards (block 60, verbatim).
: LB-FPSTEP ( -- )
  8 0 DO
    I 7 + 7 AND 5 LSHIFT LB-FBC @ + LB-RU !
    I 5 LSHIFT LB-FBC @ + LB-RM !
    I 1+ 7 AND 5 LSHIFT LB-FBC @ + LB-RD !
    32 0 DO
      0 LB-FS !
      I 31 + 31 AND LB-RU @ LB-FPC
      I LB-RU @ LB-FPC
      I 1+ 31 AND LB-RU @ LB-FPC
      I 31 + 31 AND LB-RM @ LB-FPC
      I 1+ 31 AND LB-RM @ LB-FPC
      I 31 + 31 AND LB-RD @ LB-FPC
      I LB-RD @ LB-FPC
      I 1+ 31 AND LB-RD @ LB-FPC
      LB-FS @ 3 = IF 1 ELSE LB-FS @ 2 = I LB-RM @ + C@ AND THEN
      LB-FN !
      LB-FN @ J 5 LSHIFT I + LB-FNB @ + C!
      J 5 LSHIFT I + LB-FBC @ + C@ LB-FN @ = 0= IF
        J 5 LSHIFT I + LB-FPTR LB-MIO! LB-FN @ LB-FPBIT LB-MIO! THEN
    LOOP
  LOOP
  LB-FBC @ >R LB-FNB @ LB-FBC ! R> LB-FNB ! ;

\ Panel patterns: the same cell pair lists, planted at (16,4); the pulsar
\ entry is 0 -- it does not fit 32x8 (block 62).
: LB-FPPLANTL ( a -- )
  BEGIN DUP @ 99 = 0= WHILE
    DUP @ LB-PCX @ + LB-PX !
    4 + DUP @ LB-PCY @ + LB-PY !
    4 + LB-PX @ LB-PY @ LB-FP-PLANT
  REPEAT DROP ;
CREATE LB-FPTAB 28 ALLOT
: LB-FPTAB! ( a n -- ) cells LB-FPTAB + ! ;
LB-PBLNK 0 LB-FPTAB!  LB-PTOAD 1 LB-FPTAB!  LB-PBEAC 2 LB-FPTAB!
LB-PGLID 3 LB-FPTAB!  LB-PLWSS 4 LB-FPTAB!  0 5 LB-FPTAB!
LB-PRPEN 6 LB-FPTAB!
: FP-PATTERN ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-FPCLEAR 16 LB-PCX ! 4 LB-PCY !
  DUP 1- 6 U> IF DROP ." bad pattern" EXIT THEN
  1- cells LB-FPTAB + @ DUP 0= IF DROP ." does not fit 32x8" EXIT THEN
  LB-FPPLANTL ;
: FP-SOUP ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-FPCLEAR 256 MIN 0 NG !
  BEGIN DUP NG @ = 0= WHILE
    BEGIN RNDX 31 AND RNDX 7 AND 2DUP LB-FPLIVE? WHILE 2DROP REPEAT
    LB-FP-PLANT 1 NG +!
  REPEAT DROP ;
\ n timed FPSTEPs.  A counter loop, not DO: Mecrisp runs away on a DO whose
\ limit equals its index, and n = 0 must simply do nothing.
0 VARIABLE LB-GENC
: FP-RUN ( n -- )
  M-NEED-PARK 0= IF EXIT THEN
  LB-RUNN !
  SSP_TICK_US @ LB-T0 !
  0 LB-GENC !
  LB-RUNN @ BEGIN DUP LB-GENC @ = 0= WHILE LB-FPSTEP 1 LB-GENC +! REPEAT DROP
  SSP_TICK_US @ LB-T1 !
  LB-T1 @ LB-T0 @ - LB-LBQ ;

\ ---- the suites (block 63): LBN generations per timed run, default 10 --------
0 VARIABLE LBN
10 LBN !
: LB-SUITE ( -- )
  CR ." === LIFE BENCH: DAZZLER 64x64, MONOCHROME ===" CR
  8 1 DO CR ." pattern " I . SPACE I PATTERN LBN @ LBRUN LOOP
  CR ." soup 1200 " LB-DZM-INIT 1234 SEED 1200 SPARK LBN @ LBRUN ;
\ The panel suite skips pattern 6 (the pulsar does not fit 32x8).
: FP-SUITE ( -- )
  CR ." === LIFE BENCH: FRONT PANEL 32x8 ===" CR FP-INIT
  6 1 DO CR ." pattern " I . SPACE I FP-PATTERN LBN @ FP-RUN LOOP
  CR ." pattern 7 " 7 FP-PATTERN LBN @ FP-RUN
  CR ." soup 64 " 1234 SEED 64 FP-SOUP LBN @ FP-RUN ;
: LB-ALL ( -- ) LB-SUITE FP-SUITE ;

\ ---- checker helpers (not part of the CamelFORTH interface) --------------------
\ LB-ALLW dumps the 256 board words, LB-FPDUMP the 256 panel bytes, LB-WNC
\ one Dazzler window byte, LB-VDUMP the whole window; LB-CK64/LB-CKFP are
\ the position-weighted board checksums of the BASIC bench's V command.
0 VARIABLE LB-CKSUM
: LB-ALLW ( -- ) 256 0 DO I LB-W@ . LOOP CR ;
: LB-FPDUMP ( -- ) 256 0 DO I LB-FBC @ + C@ . LOOP CR ;
: LB-WNC ( off -- b ) LB-WIN + GC@ DROP ;
: LB-VDUMP ( -- ) 2048 0 DO I LB-WIN + GC@ DROP . LOOP CR ;
: LB-CK64 ( -- )
  0 LB-CKSUM !
  64 0 DO 64 0 DO
    I J LB-LIVE? IF J 64 * I + 1 + LB-CKSUM +! THEN
  LOOP LOOP
  ." chkdz " LB-CKSUM @ U. CR ;
: LB-CKFP ( -- )
  0 LB-CKSUM !
  256 0 DO I LB-FBC @ + C@ IF I 1 + LB-CKSUM +! THEN LOOP
  ." chkfp " LB-CKSUM @ U. CR ;