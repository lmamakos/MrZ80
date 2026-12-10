\ Load Forth source from a file held outside the dictionary: 1 KB blocks, either
\ classic (16 lines of 64) or delimited text lines up to an end-of-file character.
\
\ Block n is the 1 KB at offset n*1024 of the current extent (a byte range of the
\ file; normally all of it).
\
\ Port, defined before this file is loaded:
\   ld-read  ( off addr u -- f )  copy u bytes at file offset off to addr
\   ld-size  ( -- u )             file length in bytes
\   ld-gen   ( -- u )             changes whenever a new file arrives
\   ld-flags ( -- u )             1 busy, 2 valid, 4 truncated, 8 error
\
\ Loaded text owns the data stack, so the loader keeps all of its own state in
\ variables.  A comment, string or other parsing word cannot cross a line.

\ ---- extent --------------------------------------------------------------------
0 variable ld-xoff
-1 variable ld-xlen                     \ -1 = to the end of the file
-1 variable ld-cblk                     \ block held in ld-blkbuf, -1 = none
0 variable ld-cgen
: ld-extent ( off len -- )  ld-xlen !  ld-xoff !  -1 ld-cblk ! ;
: ld-whole ( -- )  0 -1 ld-extent ;
: ld-end ( -- u )  ld-size ld-xoff @ - 0 max  ld-xlen @ umin ;
: ld-xread ( off addr u -- )
  rot ld-xoff @ + -rot
  ld-read 0= if ." FILE READ FAILED" cr quit then ;
: ld-check ( n -- )                     \ block n must start inside the extent
  ld-end 1023 + 10 rshift u>= if ." BLOCK OUTSIDE FILE" cr quit then ;

\ ---- one record per nesting level (a loaded file may load) ---------------------
4 constant ld-max
260 constant ld-bufsz
0 variable ld-depth
ld-max cells buffer: ld-pos             \ text: offset of the next line
ld-max cells buffer: ld-blk             \ first block
ld-max cells buffer: ld-num             \ classic: row 0-15; text: line from 1
ld-max cells buffer: ld-eof             \ text: end-of-file character
ld-max cells buffer: ld-text            \ 0 = classic block
ld-max cells buffer: ld-list            \ 0 = interpret, else show
ld-bufsz ld-max * buffer: ld-bufs
: ld-lv ( array -- addr )  ld-depth @ 1- cells + ;
: ld-buf ( -- addr )  ld-depth @ 1- ld-bufsz * ld-bufs + ;

\ ---- error position ------------------------------------------------------------
\ Any error ends in `quit`, which abandons the loader; hook-quit is borrowed for
\ the duration to say where it happened.
0 variable ld-oldq
: ld-where ( -- )
  base @ decimal
  ." BLOCK " ld-blk ld-lv @ .
  ld-text ld-lv @ if ." LINE " else ." ROW " then
  ld-num ld-lv @ .
  base ! ;
: ld-quit ( -- )
  ld-depth @ if ." STOPPED IN " ld-where cr then
  0 ld-depth !
  ld-oldq @ hook-quit !  ld-oldq @ execute ;
: ld-enter ( -- )
  ld-depth @ ld-max >= if ." LOAD NESTED TOO DEEP" cr quit then
  ld-depth @ 0= if hook-quit @ ld-oldq !  ['] ld-quit hook-quit ! then
  1 ld-depth +! ;
: ld-leave ( -- )
  -1 ld-depth +!
  ld-depth @ 0= if ld-oldq @ hook-quit ! then ;

\ ---- one unit (row or line): clean, then interpret or show ---------------------
0 variable ld-ulen
: ld-clean ( addr u -- )                \ control characters count as blanks
  over + swap ?do i c@ 32 < if 32 i c! then loop ;
: ld-show ( addr u -- )
  base @ >r decimal
  ld-num ld-lv @ dup 10 < if space then .
  ." | " type cr
  r> base ! ;
: ld-unit ( addr u -- )
  2dup ld-clean
  ld-list ld-lv @ if ld-show else evaluate then ;
: ld-stop? ( -- f )                     \ any key ends a listing
  ld-list ld-lv @ 0= if false exit then
  key? dup if key drop then ;

\ ---- classic blocks: 16 rows of 64 ---------------------------------------------
: ld-row ( -- )                         \ fetch the current row, blank past the end
  ld-buf 64 32 fill
  ld-blk ld-lv @ 10 lshift ld-num ld-lv @ 6 lshift +
  dup ld-end u>= if drop exit then
  ld-end over - 64 umin
  ld-buf swap ld-xread ;
: ld-rows ( -- )
  begin ld-num ld-lv @ 16 < while
    ld-row ld-buf 64 ld-unit
    ld-stop? if exit then
    1 ld-num ld-lv +!
  repeat ;

\ ---- delimited text: lines ending in LF or CR LF -------------------------------
0 variable ld-n                         \ bytes of the line gathered so far
0 variable ld-hit
: ld-chunk ( -- u )
  ld-end ld-pos ld-lv @ - ld-n @ -  64 umin  257 ld-n @ - umin ;
: ld-scan ( from to -- i )              \ first LF or end character, or -1
  -1 ld-hit !
  swap ?do
    ld-buf i + c@ dup 10 =  swap ld-eof ld-lv @ =  or if i ld-hit ! leave then
  loop
  ld-hit @ ;
: ld-more ( -- i )                      \ gather the next chunk and look in it
  ld-chunk >r
  ld-pos ld-lv @ ld-n @ +  ld-buf ld-n @ +  r@ ld-xread
  ld-n @ dup r> + dup ld-n !
  ld-scan ;
: ld-trim ( len -- )                    \ drop the CR of CR LF, check the length
  dup if dup 1- ld-buf + c@ 13 = if 1- then then
  dup 255 > if ." LINE TOO LONG" cr quit then
  ld-ulen ! ;
: ld-line ( -- f )                      \ next line to ld-buf / ld-ulen
  ld-pos ld-lv @ ld-end u>= if false exit then
  1 ld-num ld-lv +!  0 ld-n !
  begin
    ld-chunk 0= if                      \ last line has no LF, or no room left
      -1 ld-pos ld-lv !  ld-n @ ld-trim true exit
    then
    ld-more dup 0<
  while drop repeat
  dup ld-buf + c@ ld-eof ld-lv @ = if
    -1 ld-pos ld-lv !
    dup 0= if drop false exit then
  else
    dup 1+ ld-pos ld-lv +!
  then
  ld-trim true ;
: ld-lines ( -- )
  begin ld-line while
    ld-buf ld-ulen @ ld-unit
    ld-stop? if exit then
  repeat ;

\ ---- driver --------------------------------------------------------------------
: ld-go ( n text eof list -- )
  3 pick ld-check
  ld-enter
  ld-list ld-lv !  ld-eof ld-lv !  ld-text ld-lv !  ld-blk ld-lv !
  0 ld-num ld-lv !
  ld-text ld-lv @ if ld-blk ld-lv @ 10 lshift ld-pos ld-lv !  ld-lines
  else ld-rows then
  ld-leave ;

\ ---- user words ----------------------------------------------------------------
: load ( n -- )  0 0 0 ld-go ;
: thru ( first last -- )
  swap 2>r                              \ R: last next
  begin 2r@ >= while  r@ load  r> 1+ >r  repeat
  2rdrop ;
: list ( n -- )  0 0 -1 ld-go ;
: load-until ( n eof -- )  -1 swap 0 ld-go ;
: loadt ( n -- )  0 load-until ;
: list-until ( n eof -- )  -1 swap -1 ld-go ;
: listt ( n -- )  0 list-until ;

1024 buffer: ld-blkbuf
: block ( n -- addr )                   \ read only; padded with NUL past the end
  dup ld-cblk @ =  ld-gen ld-cgen @ =  and if drop ld-blkbuf exit then
  dup ld-check
  -1 ld-cblk !
  ld-blkbuf 1024 0 fill
  dup 10 lshift  ld-end over -  1024 umin  ld-blkbuf swap ld-xread
  ld-cblk !  ld-gen ld-cgen !
  ld-blkbuf ;

: ld-classic? ( -- f )                  \ block 0 holds no LF and no NUL: 64-column rows
  ld-end 1024 u< if false exit then
  0 block
  1024 0 do
    dup i + c@ dup 10 = swap 0= or if drop false unloop exit then
  loop
  drop true ;
: ld-auto ( -- )                        \ what autoload runs: block 0 of the whole file
  ld-whole  ld-classic? if 0 load else 0 loadt then ;

: file-info ( -- )
  base @ decimal
  ld-flags
  dup 2 and 0= if ." NO FILE  " then
  dup 1 and if ." BUSY  " then
  dup 4 and if ." TRUNCATED  " then
  8 and if ." ERROR  " then
  ." SIZE " ld-size .  ." BLOCKS " ld-size 1023 + 10 rshift .  ." GEN " ld-gen . cr
  base ! ;
