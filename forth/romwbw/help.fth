\ packages and storage words, shown by the word help
\
\ Load a package by name:
\   see        SEE a word's definition
\   disasm     addr n DISASM, Z-80 disassembler
\   editor     line editor for blocks: n LIST, P DL CP MV L >> <<
\   screen     full-screen block editor: n EDIT
\ @mrz80
\   timing     ' word timed UD.   milliseconds; utimed: microseconds
\   perf       PERF-START ... PERF-STOP: cache, T-states, I/O
\   mmu        mmu. shows the MMU registers
\ @portable
\   timing     ' word timed UD.   milliseconds
\ @end
\ 0 LISTT      lists the library's files and their blocks
\ bye          back to the RomWBW boot loader
\
\ @mrz80
\ Storage units:  0 FORTH.LIB (read only)  1 mounted image
\                 2 SD card                3 RAM disk (forth.ram)
\ @portable
\ Storage units:  0 FORTH.LIB (read only)
\ @end
\ .UNITS            each unit: name, blocks or slices
\ u MOUNT           (re)read unit u's MBR and Forth partition
\ @mrz80
\ s u VOLUME        use slice s of unit u     0 3 VOLUME RAM disk
\ @portable
\ s u VOLUME        use slice s of unit u
\ @end
\ 0 0 VOLUME        back to FORTH.LIB
\ VOL.  .SLICES     the current volume; slices of its unit
\ n LIST  n LOAD  a b THRU       16 x 64 blocks
\ n LISTT  n LOADT               text, ending at a NUL or ^Z
\ UPDATE FLUSH EMPTY-BUFFERS     mark changed, write all, discard
\
\ Preparing a disk:  u NEWMBR  n u MKPART  u FORMAT  u .PARTS
