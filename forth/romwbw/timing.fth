\ timing: MS@ and US@, and timing a word:  ' word utimed UD.
\ MS@ counts HBIOS timer ticks, so it moves in steps of 20 ms.  US@
\ reads the MrZ80's microsecond timer directly.
BASE @ DECIMAL
: MS@ ( -- ud )  0 0 63696 8 API DROP 255 AND 1000 SWAP M*/ ;
: US@ ( -- ud )  0 200 PC!  200 PC@ 201 PC@ 256 * OR
  202 PC@ 203 PC@ 256 * OR ;
: timed ( xt -- ud )  MS@ ROT EXECUTE MS@ 2SWAP D- ;
: utimed ( xt -- ud )  US@ ROT EXECUTE US@ 2SWAP D- ;
: times ( xt n -- )  CR MS@ 2SWAP 0 DO I . DUP timed UD. ." ms"
  CR LOOP DROP MS@ 2SWAP D- ." total " UD. ." ms" CR ;
BASE !
