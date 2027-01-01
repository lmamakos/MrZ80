( 151 GLIFE - the words to use, see doc/FORTH-GLOSSARY.md     )
(   n seed GLIFE!   random cells, until a key                )
(   GCLEAR  x y GPLANT ...  GLIFE   your own cells            )
(   n GRUN          n generations; the display stays up      )
(   GON GOFF        graphics and terminal                    )
(   dead born died alive GCOLORS   the colors, RRRGGGBB      )
: .GLIFE ( ud-start ud-generations -- )
  CR 2DUP <# #S #> TYPE ."  generations"
  IF DROP 2DROP ELSE >R GSINCE R> UM/MOD SWAP DROP
  ." , " U. ." ms each" THEN CR ;
: GLIFE ( -- ) GON MS@ 0 0 BEGIN GGEN 1 M+ KEY? UNTIL
  KEY DROP GOFF .GLIFE ;
: GLIFE! ( n u -- ) GCLEAR GSEED GSPARK GLIFE ;
