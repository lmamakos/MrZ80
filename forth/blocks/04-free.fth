\ 04 STORAGE REFERENCE 2: preparing a disk    (after: blocks)
\ u NEWMBR          an empty MBR, only on a disk that has none
\ n u MKPART        add an n-slice Forth partition, type 2Fh,
\                   in free space after the existing partitions
\ u FORMAT          header and empty slice table (new partition)
\ u REFORMAT        the same over a formatted one: labels lost
\ A partition is 1 MB + 8 MB per slice.  The SD card cannot
\ report its size: read the planned last sector first,
\ lo hi 2 SEC@ fails with DISK READ FAILED past the card's end.
\ Errors: NO MBR  NO FORTH PARTITION  NOT FORMATTED
\         NO SUCH VOLUME  NO SUCH SLICE  BLOCK OUTSIDE VOLUME
\ 4 LOAD defines  u .PT  : unit u's MBR partition table
\ columns: slot, type (2Eh RomWBW, 0Ch FAT, 2Fh Forth), start
\ sector, sectors
: .PT ( u -- )  >R 0 0 R> SEC@  BASE @ DECIMAL  4 0 DO CR I .
  I PTYPE . I PSTART .UD I PSIZE .UD LOOP CR BASE ! ;
