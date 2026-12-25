\ mecrisp-port.fs -- test-only Mecrisp-Quintus port of the block
\ system: two RAM disks in qemu guest memory (qforth mem=64).
\   unit 0  fixed, 16384 sectors (8 MB) at $80100000, like the RAM disk
\   unit 1  MBR disk, 61440 sectors (30 MB) at $80A00000
\   unit 2  MBR disk, 40960 sectors (20 MB) at $82800000, like the
\           SD card on the Z-80
\ Loaded with compiletoflash, as the SSP monitor would be.

: VAR ( "name" -- )  0 variable ;
: L@ ( a -- ud )
  dup c@  over 1+ c@ 8 lshift or  over 2 + c@ 16 lshift or
  swap 3 + c@ 24 lshift or  0 ;
: L! ( ud a -- )
  nip >r  dup r@ c!  dup 8 rshift r@ 1+ c!
  dup 16 rshift r@ 2 + c!  24 rshift r> 3 + c! ;
: LD-ERROR ( -- )  quit ;
: DEVNAME ( u -- addr u )
  case 0 of s" RAM DISK" endof  1 of s" CARD IMAGE" endof
       2 of s" SD CARD" endof  >r 0 0 r> endcase ;
0 variable ld-oldq
0 variable ld-stop
: ld-quit ( -- )
  ld-stop @ execute  ld-oldq @ hook-quit !  ld-oldq @ execute ;
: LD-RUN ( i*x body stop outer -- j*x )
  if ld-stop !  hook-quit @ ld-oldq !  ['] ld-quit hook-quit !
     execute  ld-oldq @ hook-quit !
  else drop execute then ;

\ ==== blocks
\ @include ../blocks.fth
: LD-SOURCE ( -- tag )  VOL-HERE DROP VOL-TAG ;
: LD-BLOCK ( n tag -- addr )  (BLOCK) B-DATA ;
: LD-LIMIT ( tag -- u )  TAG>VOL VOL-BLOCKS ;
\ ==== loader
\ @include ../loader.fth
\ ==== disk
\ @include ../disk.fth

$80100000 constant D0BASE  16384 constant D0SECS
$80A00000 constant D1BASE  61440 constant D1SECS
$82800000 constant D2BASE  40960 constant D2SECS
: DX ( ud base n -- addr -1 | 0 )   \ the sector's address, if any
  2swap if 2drop drop 0 exit then
  tuck u> 0= if 2drop 0 exit then  512 * + -1 ;
: DRD ( ud addr base n -- ior )
  rot >r DX if r> 512 move 0 else r> drop -1 then ;
: DWR ( ud addr base n -- ior )
  rot >r DX if r> swap 512 move 0 else r> drop -1 then ;
: D0@ ( ud addr -- ior )  D0BASE D0SECS DRD ;
: D0! ( ud addr -- ior )  D0BASE D0SECS DWR ;
: D1@ ( ud addr -- ior )  D1BASE D1SECS DRD ;
: D1! ( ud addr -- ior )  D1BASE D1SECS DWR ;
: D2@ ( ud addr -- ior )  D2BASE D2SECS DRD ;
: D2! ( ud addr -- ior )  D2BASE D2SECS DWR ;
: D0SIZE ( -- ud )  D0SECS 0 ;
: D1SIZE ( -- ud )  D1SECS 0 ;
: D2SIZE ( -- ud )  D2SECS 0 ;
: BLK-INIT ( -- )
  UNITS #UNITS U/REC * 0 fill  EMPTY-BUFFERS
  ['] D0@ ['] D0! ['] D0SIZE 1 0 UNIT!
  ['] D1@ ['] D1! ['] D1SIZE 2 1 UNIT!
  ['] D2@ ['] D2! ['] D2SIZE 2 2 UNIT!
  0 0 VOLUME ;
