( 128 CPU speed, port D8h.  n: 0 = 10, 1 = 16.7, 2 = 25 MHz )
BASE @ DECIMAL   216 CONSTANT SPD
( It reads n, + 128 if software chose it and not the OSD, + 64 )
( while an SSP data breakpoint holds the CPU at 10 MHz. )
( Writing back what was read restores the setting. )
: CPU? ( -- f ) SPD PC@ DUP 60 AND 0= SWAP 3 AND 3 < AND ;
: CPU@ ( -- n ) SPD PC@ 3 AND ;
: CPU! ( n -- ) 2 MIN 128 OR SPD PC! ;
: CPU-OSD ( -- ) 0 SPD PC! ;
: .MHZ ( n -- ) DUP 0= IF ." 10" THEN DUP 1 = IF ." 16.7" THEN
  2 = IF ." 25" THEN ."  MHz" ;
: .CPU ( -- ) CPU? 0= IF ." no CPU speed port" CR EXIT THEN
  CPU@ .MHZ SPD PC@ DUP 128 AND IF ."  (software)" ELSE
  ."  (OSD)" THEN 64 AND IF
  ." , held at 10 MHz by a data breakpoint" THEN CR ;
BASE !
