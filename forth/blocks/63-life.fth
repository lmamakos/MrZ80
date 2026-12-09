( 63 LB - timing, the four cases.  LBN = generations )
VARIABLE LBN 10 LBN !   VARIABLE T0L  VARIABLE T0H
: UD/ ( ud u -- udq )
  >R T0H ! T0L ! T0H @ 0 R@ UM/MOD T0L @ >R T0H ! T0L !
  R> T0L @ R> UM/MOD >R DROP R> T0H @ ;
: TIMED ( xt -- ) US@ T0H ! T0L !  LBN @ 0 DO DUP EXECUTE LOOP
  DROP US@ T0L @ T0H @ DNEGATE D+
  2DUP <# #S #> TYPE ."  us total, "
  LBN @ UD/ <# # # # 46 HOLD #S #> TYPE ."  ms/gen" CR ;
: DZCASE ( -- ) 79 DZMODE PC!  WIN 9 RSHIFT 128 OR DZCTRL PC!
  DZDRAW ['] DZGEN TIMED ;
: LB-DZ ( -- ) ." DZ SOUP: " DZSOUP DZCASE
  ." DZ RPENT: " DZRP DZCASE  WIN 9 RSHIFT DZCTRL PC! ;
: LB-FP ( -- ) FP-INIT ." FP SOUP: " FPSOUP FPDRAW ['] FPGEN
  TIMED ." FP RPENT: " FPRP FPDRAW ['] FPGEN TIMED ;
: LB-ALL ( -- ) CR LB-DZ LB-FP ;
