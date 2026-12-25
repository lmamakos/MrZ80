\ blocks.fth -- units, volumes and block buffers.  Shared by
\ CamelFORTH and the SSP monitor; see README.md.  The port
\ defines, before this file (besides the loader's port words):
\   L@ ( addr -- ud )  L! ( ud addr -- )  32-bit little-endian
\   D+ D- DU< D= D0=   the standard double-cell words
\ A unit is a sector device: its driver words read or write one
\ 512-byte sector, ( ud-lba addr -- ior ).  The port fills the
\ unit table with UNIT! .  A volume is one slice of a unit, or
\ its metadata area (slice META), or a whole fixed unit (slice
\ 0); BLOCK n is the 1 KB at sector 2n of the current volume.

\ ==== blocks: unit table
8 CONSTANT #UNITS
-1 CONSTANT META
10 CELLS CONSTANT U/REC
#UNITS U/REC * BUFFER: UNITS
: U# ( u -- addr )  U/REC * UNITS + ;
: U-RD ( a -- a ) ;         : U-WR ( a -- a ) CELL+ ;
: U-SZ ( a -- a ) 2 CELLS + ;    \ xt ( -- ud ), 0 0 unknown
: U-KIND ( a -- a ) 3 CELLS + ;  \ 0 none, 1 fixed, 2 MBR disk
: U-SLICES ( a -- a ) 4 CELLS + ;  \ -1 not mounted
: U-BASE ( a -- a ) 6 CELLS + ;  \ double: first sector
: U-PSIZE ( a -- a ) 8 CELLS + ; \ double: sectors, 0 none
VAR VOL-S   VAR VOL-U            \ the current volume

\ ==== blocks: registering units
\ UNIT! ( rd wr sz kind unit -- )  kind 1: fixed, the whole
\ device is one volume, slice 0.  kind 2: a disk with an MBR
\ and a Forth partition, found by MOUNT.
: UNIT! ( rd wr sz kind unit -- )
  U# >R  R@ U-KIND !  R@ U-SZ !  R@ U-WR !  R@ U-RD !
  0 0 R@ U-BASE 2!  0 0 R@ U-PSIZE 2!  -1 R> U-SLICES ! ;
: UNIT? ( u -- )              \ must be a registered unit
  DUP #UNITS U< IF U# U-KIND @ IF EXIT THEN ELSE DROP THEN
  ." NO SUCH UNIT" CR LD-ERROR ;

\ ==== blocks: from a block to a sector
: VOL-BLOCKS ( s u -- n )     \ blocks in a volume, 0: not there
  U# DUP U-KIND @ 1 = IF NIP U-PSIZE 2@ 2 UM/MOD NIP EXIT THEN
  OVER 0< IF NIP U-PSIZE 2@ OR IF 1024 ELSE 0 THEN EXIT THEN
  U-SLICES @ 0 MAX < IF 8192 ELSE 0 THEN ;
: VOL-LBA ( blk s u -- ud )   \ first sector of the block
  U# >R  SWAP 2* 0 ROT
  R@ U-KIND @ 2 =  OVER 0< 0= AND
  IF 16384 UM* D+ 2048 0 D+ ELSE DROP THEN
  R> U-BASE 2@ D+ ;
: TAG ( s u -- tag )  1024 * + 1+ ;     \ names a volume
: TAG>VOL ( tag -- s u )  1024 /MOD SWAP 1- SWAP ;
: VOL-TAG ( -- tag )  VOL-S @ VOL-U @ TAG ;

\ ==== blocks: buffers
4 CONSTANT #BUF
3 CELLS 1024 + CONSTANT B/REC
#BUF B/REC * BUFFER: BUFS
VAR B-NEXT                       \ next to reuse
VAR B-LAST                       \ record UPDATE marks
: BREC ( i -- rec )  B/REC * BUFS + ;
: B-BLK ( rec -- a ) ;           \ block number, -1 empty
: B-TAG ( rec -- a ) CELL+ ;     \ volume
: B-DIRTY ( rec -- a ) 2 CELLS + ;
: B-DATA ( rec -- a ) 3 CELLS + ;

\ ==== blocks: moving a block between a buffer and its unit
VAR X-REC  VAR X-W  VAR X-U  2 CELLS BUFFER: X-LBA
: X-SEC ( n -- ior )          \ sector n, 0 or 1, of the block
  DUP 512 * X-REC @ B-DATA + >R  0 X-LBA 2@ D+ R>
  X-U @ U# X-W @ IF U-WR ELSE U-RD THEN @ EXECUTE ;
: B-XFER ( rec w -- )         \ w: 0 read, else write
  X-W !  DUP X-REC !
  DUP B-BLK @ SWAP B-TAG @ TAG>VOL DUP X-U ! VOL-LBA X-LBA 2!
  0 X-SEC 1 X-SEC OR 0= IF EXIT THEN
  X-W @ IF ." BLOCK WRITE FAILED" CR LD-ERROR THEN
  -1 X-REC @ B-BLK !  ." BLOCK READ FAILED" CR LD-ERROR ;
: B-SAVE ( rec -- )           \ write it back if it was changed
  DUP B-DIRTY @ IF DUP -1 B-XFER 0 SWAP B-DIRTY ! EXIT THEN
  DROP ;

\ ==== blocks: finding and claiming buffers
VAR F-BLK  VAR F-TAG
: B-FIND ( blk tag -- rec | 0 )
  F-TAG ! F-BLK !  0
  #BUF 0 DO I BREC DUP B-BLK @ F-BLK @ =  OVER B-TAG @ F-TAG @ =
    AND IF NIP LEAVE THEN DROP LOOP ;
: B-STEP ( -- )  B-NEXT @ 1+ #BUF MOD B-NEXT ! ;
: B-GET ( -- rec )            \ a buffer to reuse, saved first
  B-NEXT @ BREC B-LAST @ = IF B-STEP THEN
  B-NEXT @ BREC  B-STEP  DUP B-SAVE  -1 OVER B-BLK ! ;
: B-CLAIM ( blk tag -- rec )  B-GET >R
  R@ B-TAG ! R@ B-BLK !  0 R@ B-DIRTY !  R> ;

\ ==== blocks: BLOCK and BUFFER on any volume
: (BUFFER) ( blk tag -- rec )
  2DUP B-FIND ?DUP IF NIP NIP ELSE B-CLAIM THEN
  DUP B-LAST ! ;
: (BLOCK) ( blk tag -- rec )
  2DUP B-FIND ?DUP IF NIP NIP ELSE B-CLAIM DUP 0 B-XFER THEN
  DUP B-LAST ! ;
: VOL-HERE ( -- n )           \ the current volume's blocks
  VOL-S @ VOL-U @ VOL-BLOCKS DUP IF EXIT THEN
  ." NO SUCH VOLUME" CR LD-ERROR ;   \ MOUNT did not find it
: VOL-CHECK ( n -- )          \ n must be a block of the volume
  VOL-HERE U< IF EXIT THEN
  ." BLOCK OUTSIDE VOLUME" CR LD-ERROR ;

\ ==== blocks: the standard words
: BLOCK ( n -- addr )  DUP VOL-CHECK VOL-TAG (BLOCK) B-DATA ;
: BUFFER ( n -- addr )  DUP VOL-CHECK VOL-TAG (BUFFER) B-DATA ;
: UPDATE ( -- )  -1 B-LAST @ B-DIRTY ! ;
: SAVE-BUFFERS ( -- )  #BUF 0 DO I BREC B-SAVE LOOP ;
: EMPTY-BUFFERS ( -- )
  #BUF 0 DO -1 I BREC B-BLK !  0 I BREC B-DIRTY ! LOOP
  0 BREC B-LAST !  0 B-NEXT ! ;
: FLUSH ( -- )  SAVE-BUFFERS EMPTY-BUFFERS ;
