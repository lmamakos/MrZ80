( 129 L3 - the Life benchmark at 10, 16.7 and 25 MHz )
( Load: 50 63 THRU  128 131 THRU    Run: 100 LIFE3 = 100 )
( generations of each case and speed.  L3. = the table again )
CREATE L3T 48 ALLOT   CREATE L3H 24 ALLOT   VARIABLE L3S
( times in us and hashes of the last boards, by speed and case )
: L3A ( case -- a ) L3S @ 4 * + 4 * L3T + ;
: L3B ( case -- a ) L3S @ 4 * + 2* L3H + ;
: HASH ( a n -- u ) 0 ROT ROT OVER + SWAP DO
  31 * I C@ + LOOP ;
: USRUN ( xt -- ud ) US@ T0H ! T0L !
  LBN @ 0 DO DUP EXECUTE LOOP DROP
  US@ T0L @ T0H @ DNEGATE D+ ;
: L3DZ ( case -- ) 79 DZMODE PC!  WIN 9 RSHIFT 128 OR DZCTRL PC!
  DZDRAW ['] DZGEN USRUN  ROT DUP >R L3A 2!
  BD 512 HASH R> L3B ! ;
