\ bench/life/ssp/lifebench.fs -- Conway's Game of Life benchmark, SSP leg.
\
\ Part of the Life benchmark series (bench/life/README.md): a 64x64 board on
\ the Dazzler and a 32x8 board on the front panel LEDs, each from a random
\ soup and from an R-pentomino, LBN generations timed per case.
\
\ To run it: pick this file with OSD "SSP Source File", enter the SSP monitor
\ and type
\     F
\     0 LOADT
\     LB-ALL
\ or one case: LB-DZSOUP, LB-DZRP, LB-FPSOUP, LB-FPRP.  It uses the monitor's
\ words for Z80 memory and ports (GC@, GC!, M-IO!, M-NEED-PARK).
\
\ Method: the SSP's 32-bit cells hold 32 board cells each, and the boards
\ live in SSP memory.  For every row, the 2-bit sum of each cell with its
\ left and right neighbours is computed once; three of those sums (the rows
\ above, at and below) give the 3x3 sum, and a cell lives if that is 3, or
\ 4 and it is alive now.  Only what changed crosses into Z80 space: Dazzler
\ window bytes through gc! (x4 mode, 512 bytes at $A200, one byte per 4x2
\ cells) and front panel LEDs through m-io!.  Both need the Z80 parked.
BASE @ DECIMAL                    \ restored on the last line

$A200 CONSTANT LB-WIN
14 CONSTANT LB-DZCTRL             \ $0E
15 CONSTANT LB-DZMODE             \ $0F
$4F CONSTANT LB-X4                \ x4, 512 bytes, black & white, white
162 CONSTANT LB-FPTR              \ $A2
163 CONSTANT LB-FPRGB             \ $A3
164 CONSTANT LB-FPMODE            \ $A4
166 CONSTANT LB-FPBIT             \ $A6: LED bit, pointer auto-increments
: LB-MIO! ( b p -- ) M-IO! DROP ;
: LB-GC! ( b a -- ) GC! DROP ;

\ ---- adding words of bits ----------------------------------------------------
: LB-FA ( a b c -- sum carry )
  >R 2DUP XOR >R AND R> DUP R@ AND ROT OR SWAP R> XOR SWAP ;
0 VARIABLE LB-S1  0 VARIABLE LB-C2  0 VARIABLE LB-QQ  0 VARIABLE LB-VX
\ s and k are the sum words of the rows above, at and below
: LB-SUMS ( s s s k k k -- )
  LB-FA LB-QQ ! >R  LB-FA LB-C2 ! LB-S1 !  R> LB-C2 @ XOR LB-VX ! ;
: LB-RULE ( self -- next )
  LB-S1 @ LB-VX @ OR INVERT AND  LB-C2 @ LB-QQ @ XOR AND
  LB-S1 @ LB-VX @ AND  LB-QQ @ INVERT AND  OR ;

\ ---- 64x64: two columns of 64 words ------------------------------------------
CREATE LB-BD 512 ALLOT            \ column j at j*256, row y at y*4
CREATE LB-SS 1056 ALLOT           \ row sums, low bit, high bit 528 further;
                                  \ column j at j*264, row y at (y+1)*4
0 VARIABLE LB-A   0 VARIABLE LB-B   0 VARIABLE LB-P
: LB-ROWSUM ( l c r s-addr -- ) >R LB-FA R@ 528 + ! R> ! ;
: LB-ROW ( y -- )                  \ both words of row y, wrapping into each other
  DUP 2 LSHIFT LB-BD + DUP @ LB-A !  256 + @ LB-B !
  1+ 2 LSHIFT LB-SS + LB-P !
  LB-B @ 31 RSHIFT LB-A @ 1 LSHIFT OR  LB-A @
  LB-A @ 1 RSHIFT LB-B @ 31 LSHIFT OR  LB-P @ LB-ROWSUM
  LB-A @ 31 RSHIFT LB-B @ 1 LSHIFT OR  LB-B @
  LB-B @ 1 RSHIFT LB-A @ 31 LSHIFT OR  LB-P @ 264 + LB-ROWSUM ;
\ torus: entry 0 = row 63, entry 65 = row 0
: LB-GHOST ( a -- ) DUP 256 + @ OVER !  DUP 4 + @ SWAP 260 + ! ;
: LB-ALLSUMS ( -- )
  64 0 DO I LB-ROW LOOP
  LB-SS LB-GHOST  LB-SS 264 + LB-GHOST
  LB-SS 528 + LB-GHOST  LB-SS 792 + LB-GHOST ;
: LB-3@ ( a -- x y z ) DUP @ SWAP DUP CELL+ @ SWAP 8 + @ ;
: LB-NEXT ( self s-above-addr -- next )
  DUP >R LB-3@ R> 528 + LB-3@ LB-SUMS LB-RULE ;

\ A window byte is 4 x 2 cells: top row D0 D1 D4 D5, bottom row D2 D3 D6 D7.
CREATE LB-TT 0 , 1 , 2 , 3 , 16 , 17 , 18 , 19 ,
             32 , 33 , 34 , 35 , 48 , 49 , 50 , 51 ,
: LB-NYB ( top bot -- byte )
  15 AND CELLS LB-TT + @ 2 LSHIFT  SWAP 15 AND CELLS LB-TT + @ OR ;
: LB-PATCH ( top bot a -- )        \ the 2 bytes of 8 x 2 cells
  >R 2DUP LB-NYB R@ LB-GC!
  4 RSHIFT SWAP 4 RSHIFT SWAP LB-NYB R> 1+ LB-GC! ;
0 VARIABLE LB-T   0 VARIABLE LB-U   0 VARIABLE LB-W
: LB-DRAW ( diff -- )              \ the patches of a row pair that changed
  4 0 DO
    DUP 255 AND IF
      LB-T @ I 3 LSHIFT RSHIFT  LB-U @ I 3 LSHIFT RSHIFT
      LB-W @ I 2* + LB-PATCH
    THEN 8 RSHIFT
  LOOP DROP ;
0 VARIABLE LB-BP  0 VARIABLE LB-SP
: LB-PAIR ( -- )
  LB-BP @ DUP @ LB-SP @ LB-NEXT LB-T !
  CELL+ @ LB-SP @ CELL+ LB-NEXT LB-U !
  LB-T @ LB-BP @ @ XOR  LB-U @ LB-BP @ CELL+ @ XOR  OR
  DUP IF LB-T @ LB-BP @ !  LB-U @ LB-BP @ CELL+ !  LB-DRAW ELSE DROP THEN ;
: LB-COL ( j -- )
  DUP 8 LSHIFT LB-BD + LB-BP !  DUP 264 * LB-SS + LB-SP !
  3 LSHIFT LB-WIN + LB-W !
  32 0 DO LB-PAIR  8 LB-BP +!  8 LB-SP +!  16 LB-W +! LOOP ;
: LB-GEN64 ( -- ) LB-ALLSUMS 0 LB-COL 1 LB-COL ;
: LB-DZDRAW ( -- )
  2 0 DO
    I 8 LSHIFT LB-BD + LB-BP !  I 3 LSHIFT LB-WIN + LB-W !
    32 0 DO
      LB-BP @ DUP @ LB-T !  CELL+ @ LB-U !  -1 LB-DRAW
      8 LB-BP +!  16 LB-W +!
    LOOP
  LOOP ;

\ ---- 32x8: one word per row ---------------------------------------------------
CREATE LB-PB 32 ALLOT  CREATE LB-PS 32 ALLOT  CREATE LB-PK 32 ALLOT
: LB-PSUM ( y -- )                 \ horizontal wrap = rotate the word
  2 LSHIFT DUP LB-PB + @
  DUP 1 LSHIFT OVER 31 RSHIFT OR SWAP
  DUP 1 RSHIFT OVER 31 LSHIFT OR LB-FA
  >R OVER LB-PS + !  R> SWAP LB-PK + ! ;
: LB-P3@ ( y a -- above here below )
  >R DUP 7 + 7 AND CELLS R@ + @  OVER CELLS R@ + @
  ROT 1+ 7 AND CELLS R> + @ ;
: LB-PNEXT ( self y -- next )
  DUP >R LB-PS LB-P3@ R> LB-PK LB-P3@ LB-SUMS LB-RULE ;
0 VARIABLE LB-NV
: LB-LEDS ( diff index -- )        \ LB-NV holds the new row
  BEGIN OVER WHILE
    OVER 1 AND IF DUP LB-FPTR LB-MIO!  LB-NV @ 1 AND LB-FPBIT LB-MIO! THEN
    1+ SWAP 1 RSHIFT SWAP  LB-NV @ 1 RSHIFT LB-NV !
  REPEAT 2DROP ;
: LB-GEN32 ( -- )
  8 0 DO I LB-PSUM LOOP
  8 0 DO
    I CELLS LB-PB + @ DUP I LB-PNEXT
    DUP LB-NV !  DUP I CELLS LB-PB + !
    XOR I 5 LSHIFT LB-LEDS
  LOOP ;
: FP-INIT ( -- )                   \ framebuffer mode, on = white, off = dim blue
  7 LB-FPMODE LB-MIO! 0 LB-FPTR LB-MIO!
  256 0 DO
    255 LB-FPRGB LB-MIO! 255 LB-FPRGB LB-MIO! 255 LB-FPRGB LB-MIO!
    0 LB-FPRGB LB-MIO! 0 LB-FPRGB LB-MIO! 9 LB-FPRGB LB-MIO!
  LOOP ;
: LB-FPDRAW ( -- )
  0 LB-FPTR LB-MIO!
  8 0 DO
    I CELLS LB-PB + @
    32 0 DO DUP 1 AND LB-FPBIT LB-MIO!  1 RSHIFT LOOP DROP
  LOOP ;

\ ---- starting boards: soup (16-bit xorshift, seed 1234) and R-pentomino -------
0 VARIABLE LB-RND
: RNDX ( -- u )
  LB-RND @
  DUP 7 LSHIFT XOR 65535 AND
  DUP 9 RSHIFT XOR
  DUP 8 LSHIFT XOR 65535 AND
  DUP 0= IF DROP 1 THEN
  DUP LB-RND ! ;
: LB-MARK ( x a -- f )             \ set bit x of the word at a; false if set
  SWAP 31 AND 1 SWAP LSHIFT SWAP
  2DUP @ AND IF 2DROP FALSE ELSE DUP @ ROT OR SWAP ! TRUE THEN ;
: LB-SET64 ( x y -- f ) 2 LSHIFT LB-BD +  OVER 5 RSHIFT 8 LSHIFT +  LB-MARK ;
: LB-SET32 ( x y -- f ) CELLS LB-PB + LB-MARK ;
: LB-SOUP64 ( -- )
  LB-BD 512 0 FILL 1234 LB-RND ! 1200
  BEGIN RNDX 63 AND RNDX 63 AND LB-SET64 IF 1- THEN DUP 0= UNTIL DROP ;
: LB-SOUP32 ( -- )
  LB-PB 32 0 FILL 1234 LB-RND ! 64
  BEGIN RNDX 31 AND RNDX 7 AND LB-SET32 IF 1- THEN DUP 0= UNTIL DROP ;
: LB-RP64 ( -- )
  LB-BD 512 0 FILL
  33 32 LB-SET64 DROP 34 32 LB-SET64 DROP 32 33 LB-SET64 DROP
  33 33 LB-SET64 DROP 33 34 LB-SET64 DROP ;
: LB-RP32 ( -- )
  LB-PB 32 0 FILL
  17 4 LB-SET32 DROP 18 4 LB-SET32 DROP 16 5 LB-SET32 DROP
  17 5 LB-SET32 DROP 17 6 LB-SET32 DROP ;

\ ---- timing and the four cases ------------------------------------------------
10 VARIABLE LBN                    \ generations per timed run
: LB-.U ( u -- )                   \ decimal, no trailing space
  1000000000
  BEGIN 2DUP U< OVER 1 U> AND WHILE 10 / REPEAT
  BEGIN 2DUP / 10 MOD 48 + EMIT 10 / DUP 0= UNTIL 2DROP ;
: LB-DIGIT ( u div -- u ) OVER SWAP / 10 MOD 48 + EMIT ;
: LB-REPORT ( us -- )
  DUP LB-.U ."  us total, "
  LBN @ 1 MAX /  DUP 1000 / LB-.U 46 EMIT
  100 LB-DIGIT 10 LB-DIGIT 1 LB-DIGIT DROP ."  ms/gen" CR ;
: LB-TIMED ( xt -- )
  SSP_TICK_US @ >R
  LBN @ 1 MAX 0 DO DUP EXECUTE LOOP DROP
  SSP_TICK_US @ R> - LB-REPORT ;
: LB-DZCASE ( -- )
  LB-X4 LB-DZMODE LB-MIO!  LB-WIN 9 RSHIFT 128 OR LB-DZCTRL LB-MIO!
  LB-DZDRAW  ['] LB-GEN64 LB-TIMED
  LB-WIN 9 RSHIFT LB-DZCTRL LB-MIO! ;      \ give the screen back
: LB-FPCASE ( -- ) LB-FPDRAW ['] LB-GEN32 LB-TIMED ;
: LB-DZSOUP ( -- )
  M-NEED-PARK 0= IF EXIT THEN ." DZ SOUP: " LB-SOUP64 LB-DZCASE ;
: LB-DZRP ( -- )
  M-NEED-PARK 0= IF EXIT THEN ." DZ RPENT: " LB-RP64 LB-DZCASE ;
: LB-FPSOUP ( -- )
  M-NEED-PARK 0= IF EXIT THEN FP-INIT ." FP SOUP: " LB-SOUP32 LB-FPCASE ;
: LB-FPRP ( -- )
  M-NEED-PARK 0= IF EXIT THEN FP-INIT ." FP RPENT: " LB-RP32 LB-FPCASE ;
: LB-ALL ( -- ) CR LB-DZSOUP LB-DZRP LB-FPSOUP LB-FPRP ;

\ ---- inspection words for the regression checker ------------------------------
: LB-WDUMP ( -- ) 512 0 DO LB-WIN I + GC@ DROP . LOOP CR ;
: LB-PDUMP ( -- ) 8 0 DO I CELLS LB-PB + @ U. LOOP CR ;

BASE !
