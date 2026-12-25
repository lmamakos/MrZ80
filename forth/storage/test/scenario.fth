\ scenario.fth -- the block-system test, run unchanged by CamelFORTH
\ (z80sim) and Mecrisp (qforth).  check.py compares the two
\ transcripts and checks the disks with tools/forthdisk.py.
\ Units: 0 fixed (RAM disk); 1 a disk image made by forthdisk.py
\ (3 slices; slice 1 holds text.fth from block 0, slice 2 two blocks
\ written by check.py: block 0 loads block 1, which has an error);
\ 2 a blank 20 MB disk: room for 2 slices, not 3.
DECIMAL
DEPTH .
.UNITS
VOL.
: T-TEXT ( -- addr u )  S" : T-WORD 7 7 * . ;  T-WORD" ;
300 BLOCK 1024 32 FILL UPDATE
T-TEXT 300 BLOCK SWAP MOVE UPDATE FLUSH EMPTY-BUFFERS
300 LOAD
T-WORD
300 BLOCK 20 TYPE
1 MOUNT
.UNITS
.SLICES
1 .PARTS
0 .PARTS
1 1 VOLUME
VOL.
0 LOADT
T-SUM .
T-DEPTH-OK .
2 1 VOLUME
0 LOAD
T-MARK @ .
DEPTH .
5 1 VOLUME
VOL.
1 1 VOLUME
9000 BLOCK
-1 1 VOLUME 0 BLOCK 8 TYPE
2 MOUNT
2 FORMAT
3 2 MKPART
2 NEWMBR
2 NEWMBR
3 2 MKPART
2 2 MKPART
.UNITS
2 2 MKPART
2 MOUNT
.UNITS
2 FORMAT
2 FORMAT
.UNITS
2 .PARTS
: T-LBL ( -- addr u )  S" SCRATCH" ;
T-LBL 1 2 VOLUME 1 LABEL!  12345 0 1 GEN!  5 1 SFLAGS!
1 BLOCK 1024 65 FILL UPDATE FLUSH
.SLICES
1 GEN@ . . 1 SFLAGS@ .
2 MOUNT 1 2 VOLUME 1 BLOCK C@ .
2 REFORMAT .SLICES
DEPTH .
\ The partition of the current volume goes away: no block can be used
\ until the disk is mounted again.  MKPART puts the entry back.
VOL.
0 0 2 SEC@  0 0 PENT 4 + C!  0 0 2 SEC!
2 MOUNT
VOL.
5 BLOCK
5 BUFFER
0 LOAD
0 LOADT
0 LABEL@
0 2 VOLUME
-1 2 VOLUME
2 2 MKPART
5 BUFFER
2 MOUNT
1 BLOCK C@ .
DEPTH .
