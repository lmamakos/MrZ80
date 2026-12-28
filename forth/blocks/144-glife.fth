( 144 GLIFE - Conway's Life in color, on the bitmap graphics )
( USAGE: 144 151 THRU  then  4000 1234 GLIFE!               )
(   n seed GLIFE! = n random cells, runs until a key        )
(   160 x 100 cells of 2 x 2 pixels, wrapping at the edges  )
(   green = just born, gray = lives on, red = just died     )
( The inner loops are machine code: blocks 145 and 146.  The )
( same in Forth, to compare: 152 156 THRU, see block 156.    )
( MCODE name  X, hexbytes  ;MC   makes a word of it.  A code )
( field is 3 bytes, which the code replaces; it ends with a  )
( jump to DROP, which takes the last parameter off the stack )
: MCODE ( "name" -- ) CREATE -3 ALLOT ;
: ;MC ( -- ) 195 C, ['] DROP , ;
: X, ( "hex" -- ) BASE @ >R HEX BL WORD COUNT
  BEGIN DUP WHILE OVER 0 0 ROT 2 >NUMBER 2DROP DROP C,
  2 /STRING REPEAT 2DROP R> BASE ! ;
