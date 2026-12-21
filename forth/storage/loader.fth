\ loader.fth -- load Forth source from blocks: classic 16 x 64 blocks,
\ or delimited text lines (LF or CR LF) up to an end character.
\ Shared by CamelFORTH and the SSP monitor (Mecrisp-Quintus); see
\ README.md for the rules.  The port defines, before this file:
\   LD-SOURCE ( -- x )      names the current source (a volume);
\                           a nested load keeps the one it began in
\   LD-BLOCK ( n x -- addr )  block n of source x, 1 KB, valid until
\                           the next LD-BLOCK
\   LD-LIMIT ( x -- u )     blocks in source x
\   LD-RUN ( i*x xt-body xt-stop outer -- j*x )  run xt-body; if it
\       fails, run xt-stop (which reports the position), then let
\       the error go on.  outer is true for the outermost load.
\   LD-ERROR ( -- )         give up, after a message
\   VAR ( "name" -- )       a variable that starts at zero
\   BUFFER: ( u "name" -- ) u bytes of RAM
\ Loaded text owns the data stack, so the loader keeps its state
\ in variables.  A comment, string or other parsing word cannot
\ cross a row or line.  Text ends at the end of the source, at a
\ NUL, or at the end character given to LOAD-UNTIL.

\ ==== loader: one record per nesting level
4 CONSTANT LD-MAX
260 CONSTANT LD-BUFSZ
VAR LD-DEPTH
LD-MAX CELLS BUFFER: LD-SID     \ source
LD-MAX CELLS BUFFER: LD-BLK     \ first block
LD-MAX CELLS BUFFER: LD-NUM     \ classic: row 0-15; text: line
LD-MAX CELLS BUFFER: LD-PB      \ text: block of the next line
LD-MAX CELLS BUFFER: LD-PO      \ text: offset in it, -1 at end
LD-MAX CELLS BUFFER: LD-EOF     \ text: end character
LD-MAX CELLS BUFFER: LD-TEXT    \ 0 = classic block
LD-MAX CELLS BUFFER: LD-LIST    \ 0 = interpret, else show
LD-BUFSZ LD-MAX * BUFFER: LD-BUFS
: LD-LV ( array -- addr )  LD-DEPTH @ 1- CELLS + ;
: LD-BUF ( -- addr )  LD-DEPTH @ 1- LD-BUFSZ * LD-BUFS + ;

\ ==== loader: error position, one unit
: LD-WHERE ( -- )
  BASE @ DECIMAL  ." BLOCK " LD-BLK LD-LV @ .
  LD-TEXT LD-LV @ IF ." LINE " ELSE ." ROW " THEN
  LD-NUM LD-LV @ .  BASE ! ;
: LD-STOPPED ( -- )
  LD-DEPTH @ IF ." STOPPED IN " LD-WHERE CR THEN 0 LD-DEPTH ! ;
: LD-CLEAN ( addr u -- )         \ control characters to blanks
  DUP 0= IF 2DROP EXIT THEN
  OVER + SWAP DO I C@ 32 < IF 32 I C! THEN LOOP ;
: LD-SHOW ( addr u -- )
  BASE @ >R DECIMAL
  LD-NUM LD-LV @ DUP 10 < IF SPACE THEN .
  ." | " TYPE CR  R> BASE ! ;
: LD-UNIT ( addr u -- )
  2DUP LD-CLEAN  LD-LIST LD-LV @ IF LD-SHOW ELSE EVALUATE THEN ;

\ ==== loader: classic blocks, 16 rows of 64
: LD-STOP? ( -- f )              \ any key ends a listing
  LD-LIST LD-LV @ 0= IF 0 EXIT THEN
  KEY? DUP IF KEY DROP THEN ;
: LD-ROW ( -- )                  \ the current row to LD-BUF
  LD-BLK LD-LV @ LD-SID LD-LV @ LD-BLOCK  LD-NUM LD-LV @ 64 * +
  LD-BUF 64 MOVE ;
: LD-ROWS ( -- )
  BEGIN LD-NUM LD-LV @ 16 < WHILE
    LD-ROW  LD-BUF 64 LD-UNIT
    LD-STOP? IF EXIT THEN
    1 LD-NUM LD-LV +!
  REPEAT ;

\ ==== loader: text, scanning a block for the end of a line
VAR LD-N                         \ bytes of the line gathered
VAR LD-HIT
VAR LD-TERM                      \ what ended it, -1 the end
VAR LD-ULEN
: LD-MORE? ( -- f )              \ position inside the source
  LD-PB LD-LV @  LD-SID LD-LV @ LD-LIMIT  U< ;
: LD-AT ( -- addr u )            \ rest of the block
  LD-PB LD-LV @ LD-SID LD-LV @ LD-BLOCK  LD-PO LD-LV @ +
  1024 LD-PO LD-LV @ - ;
: LD-ADV ( u -- )                \ move the position on by u
  LD-PO LD-LV +!
  LD-PO LD-LV @ 1024 = IF
    0 LD-PO LD-LV !  1 LD-PB LD-LV +! THEN ;

\ ==== loader: text, the end of a line
: LD-END? ( c -- f )             \ LF, NUL or the end character
  DUP 10 =  OVER 0= OR  SWAP LD-EOF LD-LV @ = OR ;
: LD-SCAN ( addr u -- i )        \ first line end, or -1
  -1 LD-HIT !  DUP 0= IF 2DROP -1 EXIT THEN
  0 DO DUP I + C@ LD-END? IF I LD-HIT ! LEAVE THEN LOOP
  DROP LD-HIT @ ;
: LD-TAKE ( addr u -- )          \ append to the line
  >R LD-BUF LD-N @ + R@ MOVE  R> LD-N +! ;

\ ==== loader: text, gathering one line
: LD-STEP ( -- f )               \ true at the line end
  LD-MORE? 0= IF -1 LD-TERM ! -1 EXIT THEN
  LD-AT 257 LD-N @ - UMIN
  DUP 0= IF ." LINE TOO LONG" CR LD-ERROR THEN
  2DUP LD-SCAN
  DUP 0< IF DROP DUP LD-ADV LD-TAKE 0 EXIT THEN
  NIP 2DUP + C@ LD-TERM !
  DUP 1+ LD-ADV LD-TAKE -1 ;
: LD-TRIM ( -- )                 \ drop a CR, check the length
  LD-N @ DUP IF DUP 1- LD-BUF + C@ 13 = IF 1- THEN THEN
  DUP 255 > IF ." LINE TOO LONG" CR LD-ERROR THEN
  LD-ULEN ! ;

\ ==== loader: text, line by line
: LD-LINE ( -- f )               \ next line to LD-BUF, LD-ULEN
  LD-PO LD-LV @ 0< IF 0 EXIT THEN
  LD-MORE? 0= IF 0 EXIT THEN
  1 LD-NUM LD-LV +!  0 LD-N !
  BEGIN LD-STEP UNTIL
  LD-TERM @ 10 = IF LD-TRIM -1 EXIT THEN
  -1 LD-PO LD-LV !               \ the text ends with this line
  LD-N @ 0= IF 0 EXIT THEN
  LD-TRIM -1 ;
: LD-LINES ( -- )
  BEGIN LD-LINE WHILE
    LD-BUF LD-ULEN @ LD-UNIT
    LD-STOP? IF EXIT THEN
  REPEAT ;

\ ==== loader: driver
: LD-CHECK ( n -- )
  LD-SOURCE LD-LIMIT U< IF EXIT THEN
  ." BLOCK OUTSIDE FILE" CR LD-ERROR ;
: LD-ENTER ( -- )
  LD-DEPTH @ LD-MAX < 0= IF
    ." LOAD NESTED TOO DEEP" CR LD-ERROR THEN
  1 LD-DEPTH +! ;

\ ==== loader: driver, LD-GO
: LD-BODY ( -- )
  LD-TEXT LD-LV @ IF
    LD-BLK LD-LV @ LD-PB LD-LV !  0 LD-PO LD-LV !  LD-LINES
  ELSE LD-ROWS THEN ;
: LD-GO ( i*x n text eof list -- j*x )
  >R >R >R  DUP LD-CHECK  LD-ENTER
  LD-BLK LD-LV !  LD-SOURCE LD-SID LD-LV !
  R> LD-TEXT LD-LV !  R> LD-EOF LD-LV !  R> LD-LIST LD-LV !
  0 LD-NUM LD-LV !
  ['] LD-BODY ['] LD-STOPPED  LD-DEPTH @ 1 =  LD-RUN
  -1 LD-DEPTH +! ;

\ ==== loader: user words
: LOAD ( i*x n -- j*x )  0 0 0 LD-GO ;
: THRU ( i*x first last -- j*x )
  1+ SWAP 2DUP > IF DO I LOAD LOOP ELSE 2DROP THEN ;
: LIST ( n -- )  0 0 -1 LD-GO ;
: LOAD-UNTIL ( i*x n c -- j*x )  -1 SWAP 0 LD-GO ;
: LOADT ( i*x n -- j*x )  0 LOAD-UNTIL ;
: LIST-UNTIL ( n c -- )  -1 SWAP -1 LD-GO ;
: LISTT ( n -- )  0 LIST-UNTIL ;
