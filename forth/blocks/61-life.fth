( 61 LB - timing: LBRUN/FP-RUN run n timed gens and report   )
VARIABLE RUNN  VARIABLE T0L  VARIABLE T0H
VARIABLE T1L  VARIABLE T1H
: D+ ( d1 d2 -- d3 ) >R M+ R> + ;
: UD. ( ud -- ) <# #S #> TYPE SPACE ;
: UD/ ( ud u -- udq )
  >R T0H ! T0L ! T0H @ 0 R@ UM/MOD T0L @ >R T0H ! T0L !
  R> T0L @ R> UM/MOD >R DROP R> T0H @ ;
: LBQ ( ud -- ) T1H ! T1L ! T1L @ T1H @ UD. ." us total, "
  T1L @ T1H @ 1000 UD/ UD. ." ms total, "
  T1L @ T1H @ RUNN @ UD/ UD. ." us/gen" CR ;
: LBRUN ( n -- )
  RUNN ! US@ T0H ! T0L ! RUNN @ RUN US@ T1H ! T1L !
  T1L @ T1H @ T0L @ T0H @ DNEGATE D+ LBQ ;
: FP-RUN ( n -- ) RUNN ! US@ T0H ! T0L ! RUNN @ 0 DO FPSTEP LOOP
  US@ T1H ! T1L ! T1L @ T1H @ T0L @ T0H @ DNEGATE D+ LBQ ;