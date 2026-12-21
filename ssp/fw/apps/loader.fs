\ loader.fs -- SSP words on top of the shared source loader: BLOCK on the
\ file, what autoload runs, and the file's state.  Loaded after
\ loader-port.fs and forth/storage/loader.fth.

: block ( n -- addr )                   \ read only; padded with NUL past the end
  dup 0 ld-limit u< 0= if ." BLOCK OUTSIDE FILE" cr quit then
  0 ld-block ;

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
