\ 03 STORAGE REFERENCE 1: units and volumes   (after: blocks)
\ Units: 0 RAM disk (fixed)  1 image on $90  2 SD card on $88
\ .UNITS            each unit: kind, sectors, slices
\ u MOUNT           (re)read unit u's MBR and Forth partition
\ s u VOLUME        use slice s of unit u (mounts it if needed)
\ 0 0 VOLUME        back to the RAM disk
\ VOL.              show the current slice and unit
\ .SLICES           slices of the CURRENT volume's unit:
\                   number, label, generation (0 u VOLUME first)
\ META u VOLUME     unit u's metadata area, 1024 blocks
\ n BLOCK  n LIST  n LOAD  a b THRU   on the current volume
\ n LOADT           load LF or CR LF text from block n to a NUL
\ UPDATE FLUSH EMPTY-BUFFERS   mark changed, write all, discard
\ s LABEL@ ( -- a u )  s GEN@ ( -- ud )   slice s's table entry
\ S" PROJECT" 0 LABEL! FLUSH    name slice 0 of the current disk
\ u .PARTS          unit u's MBR: slot, type (hex), start, size
