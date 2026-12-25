\ 03 STORAGE REFERENCE 1: units and volumes     (after: INIT)
\ Units: 0 RAM disk  1 SD card image  2 SD card  (CP/M: 0 only)
\ .UNITS            each unit: name, blocks or slices
\ u MOUNT           (re)read unit u's MBR and Forth partition
\ s u VOLUME        use slice s of unit u (mounts it if needed)
\ 0 0 VOLUME        back to unit 0, the library
\ VOL.              show the current slice and unit
\ .SLICES           slices of the CURRENT volume's unit:
\                   number, label, generation (0 u VOLUME first)
\ META u VOLUME     unit u's metadata area, 1024 blocks
\ n BLOCK  n LIST  n LOAD  a b THRU   on the current volume
\ n LOADT           load LF or CR LF text from n to a NUL or ^Z
\ UPDATE FLUSH EMPTY-BUFFERS   mark changed, write all, discard
\ s LABEL@ ( -- a u )  s GEN@ ( -- ud )   slice s's table entry
\ S" PROJECT" 0 LABEL! FLUSH    name slice 0 of the current disk
\ u .PARTS          unit u's MBR: slot, type (hex), start, size
