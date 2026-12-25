\ disk.fth -- the Forth partition on a disk unit: finding it,
\ VOLUME, the slice table, FORMAT and MKPART.  Shared by
\ CamelFORTH and the SSP monitor; see README.md for the layout.
\ Loaded after blocks.fth and loader.fth.

\ ==== disk: one sector, the MBR
47 CONSTANT FPART                \ partition type: 2Fh
512 BUFFER: SEC
: SEC-IO ( ud unit w -- ior )
  >R U# R> IF U-WR ELSE U-RD THEN @ >R SEC R> EXECUTE ;
: SEC@ ( ud unit -- )
  0 SEC-IO IF ." DISK READ FAILED" CR LD-ERROR THEN ;
: SEC! ( ud unit -- )
  -1 SEC-IO IF ." DISK WRITE FAILED" CR LD-ERROR THEN ;
: W@ ( a -- u )  DUP C@ SWAP 1+ C@ 8 LSHIFT OR ;
: W! ( u a -- )
  OVER 255 AND OVER C!  SWAP 8 RSHIFT SWAP 1+ C! ;

\ ==== disk: the MBR
: MBR? ( -- f )  SEC 510 + W@ 43605 = ;       \ 55 AA
: PENT ( i -- a )  16 * 446 + SEC + ;
: PTYPE ( i -- c )  PENT 4 + C@ ;
: PSTART ( i -- ud )  PENT 8 + L@ ;
: PSIZE ( i -- ud )  PENT 12 + L@ ;

\ ==== disk: partition table
: GPT? ( -- f )  0 4 0 DO I PTYPE 238 = OR LOOP ;
: FPART? ( -- i | -1 )
  -1 4 0 DO I PTYPE FPART = IF DROP I LEAVE THEN LOOP ;
: P-USED? ( i -- f )  PTYPE 0= 0= ;
: P-END ( i -- ud )  DUP PSTART ROT PSIZE D+ ;
: PCAP ( ud -- n )               \ slices a partition holds
  2DUP 18432 0 DU< IF 2DROP 0 EXIT THEN
  2048 0 D- 16384 UM/MOD NIP ;
: MEM= ( a1 a2 u -- f )
  0 DO OVER I + C@ OVER I + C@ <> IF 2DROP 0 UNLOOP EXIT THEN
  LOOP 2DROP -1 ;

\ ==== disk: the header, sector 0 of the partition
: MAGIC ( -- addr u )  S" MRZFORTH" ;
: CRC-B ( crc c -- crc )         \ CRC-16/CCITT, one byte
  8 LSHIFT XOR  8 0 DO
    DUP 32768 AND IF 2* 4129 XOR ELSE 2* THEN 65535 AND
  LOOP ;
: CRC16 ( addr u -- crc )
  65535 SWAP 0 DO OVER I + C@ CRC-B LOOP NIP ;
: HDR-OK? ( -- f )               \ SEC holds a good header
  SEC MAGIC MEM= 0= IF 0 EXIT THEN
  SEC 30 CRC16  SEC 30 + W@ = ;
: HDR-SLICES ( -- n )  SEC 20 + L@ DROP ;

\ ==== disk: making a header
: HDR-MAKE ( n -- )              \ a header for n slices, in SEC
  SEC 512 0 FILL  MAGIC SEC SWAP MOVE
  1 SEC 8 + W!  0 SEC 10 + W!
  2048 0 SEC 12 + L!  16384 0 SEC 16 + L!
  0 SEC 20 + L!  1 0 SEC 24 + L!  32 SEC 28 + W!
  SEC 30 CRC16 SEC 30 + W! ;

\ ==== disk: MOUNT
VAR M-U
: M-REC ( -- a )  M-U @ U# ;
: M-PART ( -- f )                \ the Forth partition, from SEC
  MBR? 0= IF ." NO MBR" CR 0 EXIT THEN
  GPT? IF ." GPT DISK" CR 0 EXIT THEN
  FPART? DUP 0< IF DROP ." NO FORTH PARTITION" CR 0 EXIT THEN
  DUP PSTART M-REC U-BASE 2!  PSIZE M-REC U-PSIZE 2!  -1 ;
: M-HEADER ( -- )                \ read the header: slice count
  M-REC U-BASE 2@ M-U @ SEC@
  HDR-OK? 0= IF ." NOT FORMATTED" CR EXIT THEN
  HDR-SLICES M-REC U-PSIZE 2@ PCAP <> IF
    ." HEADER AND MBR DISAGREE" CR EXIT THEN
  HDR-SLICES M-REC U-SLICES ! ;

\ ==== disk: MOUNT and VOLUME
: MOUNT ( unit -- )              \ (re)read what the unit holds
  DUP UNIT? M-U !  FLUSH
  0 0 M-REC U-BASE 2!  0 0 M-REC U-PSIZE 2!  0 M-REC U-SLICES !
  M-REC U-KIND @ 1 = IF
    M-REC U-SZ @ EXECUTE M-REC U-PSIZE 2!  1 M-REC U-SLICES !
    EXIT THEN
  0 0 M-U @ SEC@  M-PART IF M-HEADER THEN ;
: VOL-OK? ( s u -- f )
  U# OVER META = IF
    NIP DUP U-KIND @ 2 = SWAP U-PSIZE 2@ D0= 0= AND EXIT THEN
  U-SLICES @ U< ;
: VOLUME ( s u -- )              \ slice s of unit u
  DUP UNIT?  DUP U# U-SLICES @ 0< IF DUP MOUNT THEN
  2DUP VOL-OK? 0= IF ." NO SUCH VOLUME" CR LD-ERROR THEN
  VOL-U ! VOL-S ! ;

\ ==== disk: the slice table, through BLOCK on META
: SLICES ( -- n )  VOL-U @ U# U-SLICES @ 0 MAX ;
: SLOT ( s -- a )                \ slice s's table entry
  DUP SLICES U<  VOL-U @ U# U-KIND @ 2 = AND 0= IF
    ." NO SUCH SLICE" CR LD-ERROR THEN
  32 UM* 512 0 D+ 1024 UM/MOD
  META VOL-U @ TAG (BLOCK) B-DATA + ;
: LABEL@ ( s -- addr u )  SLOT 16 ;
: LABEL! ( addr u s -- )
  SLOT DUP 16 0 FILL SWAP 16 MIN MOVE UPDATE ;
: GEN@ ( s -- ud )  SLOT 16 + L@ ;
: GEN! ( ud s -- )  SLOT 16 + L! UPDATE ;
: SFLAGS@ ( s -- u )  SLOT 20 + W@ ;
: SFLAGS! ( u s -- )  SLOT 20 + W! UPDATE ;

\ ==== disk: FORMAT
: DISK? ( unit -- )              \ must be a disk unit: M-U
  DUP UNIT? M-U !  M-REC U-KIND @ 2 = IF FLUSH EXIT THEN
  ." NOT A DISK" CR LD-ERROR ;
: F-PREP ( unit -- n )           \ the partition's slice count
  DISK?  0 0 M-U @ SEC@  M-PART 0= IF LD-ERROR THEN
  M-REC U-PSIZE 2@ PCAP DUP IF EXIT THEN
  ." PARTITION TOO SMALL" CR LD-ERROR ;
: (FORMAT) ( n -- )              \ header, empty slice table
  DUP HDR-MAKE  M-REC U-BASE 2@ M-U @ SEC!  SEC 512 0 FILL
  15 + 16 / 0 DO M-REC U-BASE 2@ I 1+ 0 D+ M-U @ SEC! LOOP
  M-U @ MOUNT ;
: FORMAT ( unit -- )   F-PREP  M-REC U-BASE 2@ M-U @ SEC@
  HDR-OK? IF ." ALREADY FORMATTED" CR LD-ERROR THEN (FORMAT) ;
: REFORMAT ( unit -- )  F-PREP (FORMAT) ;

\ ==== disk: MKPART, finding room
2 CELLS BUFFER: P-NEED  2 CELLS BUFFER: P-AT
2 CELLS BUFFER: P-DEV   2 CELLS BUFFER: P-E
: ALIGN-MB ( ud -- ud )  2047 0 D+ SWAP 2047 INVERT AND SWAP ;
: P-FITS? ( -- f )               \ P-AT, P-NEED are free
  P-AT 2@ P-NEED 2@ D+ P-E 2!
  P-DEV 2@ D0= 0= IF P-DEV 2@ P-E 2@ DU< IF 0 EXIT THEN THEN
  4 0 DO I P-USED? IF
    P-AT 2@ I P-END DU<  I PSTART P-E 2@ DU< AND
    IF 0 UNLOOP EXIT THEN THEN LOOP -1 ;
: P-ROOM ( -- f )                \ a 1 MB aligned start, in P-AT
  2048 0 P-AT 2!  P-FITS? IF -1 EXIT THEN
  4 0 DO I P-USED? IF I P-END ALIGN-MB P-AT 2!
    P-FITS? IF -1 UNLOOP EXIT THEN THEN LOOP 0 ;
: P-FREE ( -- i | -1 )
  -1 4 0 DO I P-USED? 0= IF DROP I LEAVE THEN LOOP ;

\ ==== disk: MKPART
: P-WRITE ( i -- )               \ our entry, in table slot i
  PENT DUP 16 0 FILL  254 OVER 1+ C!  255 OVER 2 + C!
  255 OVER 3 + C!  FPART OVER 4 + C!  254 OVER 5 + C!
  255 OVER 6 + C!  255 OVER 7 + C!
  P-AT 2@ ROT DUP >R 8 + L!  P-NEED 2@ R> 12 + L! ;
: MKPART ( nslices unit -- )     \ add the Forth partition
  DISK?  DUP 1 < IF ." NO SLICES" CR LD-ERROR THEN
  16384 UM* 2048 0 D+ P-NEED 2!  0 0 M-U @ SEC@
  MBR? 0= IF ." NO MBR: SEE NEWMBR" CR LD-ERROR THEN
  GPT? IF ." GPT DISK" CR LD-ERROR THEN
  FPART? 0< 0= IF ." FORTH PARTITION EXISTS" CR LD-ERROR THEN
  P-FREE DUP 0< IF ." PARTITION TABLE FULL" CR LD-ERROR THEN
  M-REC U-SZ @ EXECUTE P-DEV 2!
  P-ROOM 0= IF ." NO ROOM" CR LD-ERROR THEN
  P-WRITE  0 0 M-U @ SEC!  -1 M-REC U-SLICES ! ;  \ FORMAT next

\ ==== disk: NEWMBR
: NEWMBR ( unit -- )             \ an empty MBR, if none
  DISK?  0 0 M-U @ SEC@
  MBR? IF ." DISK HAS AN MBR" CR LD-ERROR THEN
  SEC 512 0 FILL  43605 SEC 510 + W!  0 0 M-U @ SEC! ;

\ ==== disk: showing units, slices, the volume
: .UD ( ud -- )  <# #S #> TYPE SPACE ;
: .PARTS ( unit -- )             \ its MBR: slot type start size
  DUP UNIT?  0 0 ROT SEC@  MBR? 0= IF ." NO MBR" CR EXIT THEN
  BASE @  4 0 DO CR DECIMAL I . HEX I PTYPE . DECIMAL
    I PSTART .UD I PSIZE .UD LOOP  CR BASE ! ;
: .UNIT ( u -- )
  DUP .  DUP DEVNAME 13 OVER - >R TYPE R> SPACES
  U# DUP U-KIND @ 1 = IF
    U-SZ @ EXECUTE 2 UM/MOD NIP U. ." BLOCKS" EXIT THEN
  U-SLICES @ DUP 0< IF DROP ." NOT MOUNTED" EXIT THEN
  . ." SLICES" ;
: .UNITS ( -- )  BASE @ DECIMAL
  #UNITS 0 DO I U# U-KIND @ IF CR I .UNIT THEN LOOP CR BASE ! ;

\ ==== disk: showing slices and the volume
: .LABEL ( s -- )
  LABEL@ 0 DO DUP I + C@ DUP 32 < IF DROP 32 THEN EMIT LOOP
  DROP ;
: .SLICES ( -- )                 \ of the current volume's disk
  VOL-U @ U# U-KIND @ 2 = 0= IF
    ." VOLUME IS NOT ON A DISK: SEE VOLUME" CR EXIT THEN
  BASE @ DECIMAL  SLICES ?DUP IF 0 DO
    CR I . I .LABEL ."  GEN " I GEN@ .UD LOOP
  ELSE ." NO SLICES" THEN CR BASE ! ;
: VOL. ( -- )  BASE @ DECIMAL ." SLICE " VOL-S @ . ." UNIT "
  VOL-U @ . BASE ! ;
