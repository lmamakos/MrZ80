\ 04 STORAGE REFERENCE 2: preparing a disk      (after: INIT)
\ u NEWMBR          an empty MBR, only on a disk that has none
\ n u MKPART        add an n-slice Forth partition, type 2Fh,
\                   in free space after the existing partitions
\ u FORMAT          header and empty slice table (new partition)
\ u REFORMAT        the same over a formatted one: labels lost
\ A partition is 1 MB + 8 MB per slice.  MKPART says NO ROOM if
\ it does not fit.  SDSIZE .UD and IMGSIZE .UD show the size of
\ the card and the image in sectors: 2048 make 1 MB, 0 unknown.
\ Errors: NO MBR  NO FORTH PARTITION  NOT FORMATTED
\         NO SUCH VOLUME  NO SUCH SLICE  BLOCK OUTSIDE VOLUME
\ u .PARTS          the partition table: slot, type in hex
\                   (2E RomWBW, C FAT, 2F Forth), start, sectors
\ After MKPART the unit reads NOT MOUNTED until u FORMAT.
