\ loader-port.fs -- the SSP's port of the shared source loader
\ (forth/storage/loader.fth): the source is a file held outside the
\ dictionary, read a block at a time.
\
\ Defined before this file:
\   ld-read  ( off addr u -- f )  copy u bytes at file offset off to addr
\   ld-size  ( -- u )             file length in bytes
\   ld-gen   ( -- u )             changes whenever a new file arrives
\   ld-flags ( -- u )             1 busy, 2 valid, 4 truncated, 8 error
\
\ Block n is the 1 KB at offset n*1024 of the current extent (a byte
\ range of the file; normally all of it), padded with NULs past its end.

: var ( "name" -- )  0 variable ;

0 variable ld-xoff
-1 variable ld-xlen                     \ -1 = to the end of the file
-1 variable ld-cblk                     \ block held in ld-blkbuf, -1 = none
0 variable ld-cgen
: ld-extent ( off len -- )  ld-xlen !  ld-xoff !  -1 ld-cblk ! ;
: ld-whole ( -- )  0 -1 ld-extent ;
: ld-end ( -- u )  ld-size ld-xoff @ - 0 max  ld-xlen @ umin ;
: ld-source ( -- x )  0 ;                \ one source: the file
: ld-limit ( x -- u )  drop ld-end 1023 + 10 rshift ;
: ld-error ( -- )  quit ;

1024 buffer: ld-blkbuf
: ld-block ( n x -- addr )
  drop  pause                            \ once a line: other tasks get a turn
  dup ld-cblk @ =  ld-gen ld-cgen @ =  and if drop ld-blkbuf exit then
  -1 ld-cblk !
  ld-blkbuf 1024 0 fill
  dup 10 lshift  ld-end over - 0 max 1024 umin       ( n off u )
  >r ld-xoff @ +  ld-blkbuf r>  ld-read 0= if ." FILE READ FAILED" cr quit then
  ld-cblk !  ld-gen ld-cgen !
  ld-blkbuf ;

\ An error ends in `quit`, which abandons the loader; hook-quit is
\ borrowed for the outermost load to say where it happened.
0 variable ld-oldq
0 variable ld-stop
: ld-quit ( -- )
  ld-stop @ execute
  ld-oldq @ hook-quit !  ld-oldq @ execute ;
: ld-run ( i*x body stop outer -- j*x )
  if
    ld-stop !  hook-quit @ ld-oldq !  ['] ld-quit hook-quit !
    execute
    ld-oldq @ hook-quit !
  else drop execute then ;
