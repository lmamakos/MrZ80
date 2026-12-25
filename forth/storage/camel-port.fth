\ camel-port.fth -- CamelFORTH port of the shared block system
\
\ ../disasm/mkblocks.py expands the "\ @include" lines and packs
\ the result into blocks/NN-storage.fth, one block per "\ ===="
\ section; text before the first marker of each file is dropped.
\ This file holds only what is Camel-specific: the words the
\ shared source expects (README.md, "Port contract"), the units
\ of this machine, and the words the old block system offered.

\ ==== storage: Camel port, words the shared source needs
DECIMAL
: VAR ( "name" -- )  CREATE 0 , ;
: BUFFER: ( u "name" -- )  CREATE ALLOT ;
: D+ ( d1 d2 -- d )  ROT + >R  OVER + DUP ROT U< R> SWAP - ;
: D- ( d1 d2 -- d )  DNEGATE D+ ;
: DU< ( d1 d2 -- f )
  ROT 2DUP = IF 2DROP U< ELSE U> NIP NIP THEN ;
: D= ( d1 d2 -- f )  ROT = >R = R> AND ;
: D0= ( d -- f )  OR 0= ;
: L@ ( a -- ud )  DUP @ SWAP 2 + @ ;
: L! ( ud a -- )  >R R@ 2 + ! R> ! ;
: LD-ERROR ( -- )  ABORT ;
: LD-RUN ( i*x body stop outer -- j*x )
  DROP >R CATCH ?DUP IF R> EXECUTE THROW THEN R> DROP ;
\ @include blocks.fth
\ ==== storage: Camel port, the loader's source is a volume
: LD-SOURCE ( -- tag )  VOL-HERE DROP VOL-TAG ;
: LD-BLOCK ( n tag -- addr )  (BLOCK) B-DATA ;
: LD-LIMIT ( tag -- u )  TAG>VOL VOL-BLOCKS ;
\ @include loader.fth
\ @include disk.fth
\ ==== storage: Camel units
\ The kernel's DEVICES lists the platform's units, four cells
\ each: read xt, write xt, size xt, kind.  Unit 0 is the boot
\ unit.
: DEV! ( addr unit -- )            \ one DEVICES entry
  >R  DUP @  OVER 2 + @  ROT DUP 4 + @  SWAP 6 + @  R> UNIT! ;
: BLK-INIT ( -- )
  UNITS #UNITS U/REC * 0 FILL  EMPTY-BUFFERS
  DEVICES 0 DO  DUP I DEV!  8 +  LOOP DROP  0 0 VOLUME ;
BLK-INIT
VARIABLE SCR  64 CONSTANT B/L  1024 CONSTANT B/BUF
: LINE ( n -- addr )  B/L * SCR @ BLOCK + ;
