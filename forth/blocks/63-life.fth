( 63 LB - the suites. LBN = generations per timed run, default )
( 10. LB-SUITE Dazzler 64x64, FP-SUITE panel 32x8, LB-ALL both )
( Soup uses seed 1234 for reproducibility.                     )
VARIABLE LBN  10 LBN !
: LB-SUITE ( -- )
  CR ." === LIFE BENCH: DAZZLER 64x64, MONOCHROME ===" CR
  8 1 DO CR ." pattern " I . SPACE I PATTERN LBN @ LBRUN LOOP
  CR ." soup 1200 " DZM-INIT 1234 SEED 1200 SPARK LBN @ LBRUN ;
: FP-SUITE ( -- )
  CR ." === LIFE BENCH: FRONT PANEL 32x8 ===" CR FP-INIT
  6 1 DO CR ." pattern " I . SPACE
    I FP-PATTERN LBN @ FP-RUN LOOP
  CR ." pattern 7 " 7 FP-PATTERN LBN @ FP-RUN
  CR ." soup 64 " 1234 SEED 64 FP-SOUP LBN @ FP-RUN ;
: LB-ALL ( -- ) LB-SUITE FP-SUITE ;