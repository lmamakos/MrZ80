( 150 GLIFE - clearing, colors, time                         )
( a core without the page reads 255 at its ports             )
: ?GFX GOFF GCTRL PC@ ABORT" this core has no bitmap graphics"
  180 PC@ 32 = ABORT" Forth runs in the picture memory" ;
: GCLEAR ( -- ) ?GFX  0 222 PC!  GB 4242 0 FILL
  GP C@ 'PAINT @ EXECUTE ;
: GCOLORS ( dead born died alive -- )
  4 0 DO GP 3 + I - C! LOOP ;
: GRUN ( n -- ) GON BEGIN DUP WHILE GGEN 1- REPEAT DROP ;
: GMS ( -- ud ) 0 192 PC!  192 PC@ 193 PC@ >< OR
  194 PC@ 195 PC@ >< OR ;
( milliseconds, and those since ud1                          )
: GSINCE ( ud1 -- ud2 ) DNEGATE GMS >R M+ R> + ;
