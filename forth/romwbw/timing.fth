\ timing: timing a word:  ' word utimed UD.
\ @mrz80
\ MS@ and US@, the milliseconds and microseconds, are in the kernel.
\ @portable
\ MS@ counts HBIOS timer ticks: usually it moves in steps of 20 ms.
\ @end
BASE @ DECIMAL
\ @portable
: MS@ ( -- ud )  0 0 63696 8 SVC DROP 255 AND 1000 SWAP M*/ ;
\ @end
: timed ( xt -- ud )  MS@ ROT EXECUTE MS@ 2SWAP D- ;
\ @mrz80
: utimed ( xt -- ud )  US@ ROT EXECUTE US@ 2SWAP D- ;
\ @end
: times ( xt n -- )  CR MS@ 2SWAP 0 DO I . DUP timed UD. ." ms"
  CR LOOP DROP MS@ 2SWAP D- ." total " UD. ." ms" CR ;
BASE !
