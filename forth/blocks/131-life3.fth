( 131 L3 - running it.  Any earlier speed setting is put back )
: L3. ( -- ) CR ." Life, " LBN @ . ." generations, ms each" CR
  14 SPACES ."      10 MHz   16.7 MHz     25 MHz"
  ."     16.7      25" CR
  4 0 DO I .CASE  3 0 DO I L3S ! J L3A 2@ .MS LOOP
    I 1 .GAIN  I 2 .GAIN  CR LOOP
  L3= IF ." Final boards: the same at all speeds" ELSE
  ." FINAL BOARDS DIFFER" THEN CR ;
: L3RUN ( -- ) DZSOUP 0 L3DZ  DZRP 1 L3DZ  DZOFF
  FP-INIT  FPSOUP 2 L3FP  FPRP 3 L3FP ;
: LIFE3 ( n -- ) CPU? 0= IF DROP .CPU EXIT THEN
  BASE @ >R DECIMAL  1 MAX LBN !  SPD PC@ >R
  3 0 DO I CPU! I L3S !  CR ." Running at " .CPU L3RUN LOOP
  R> SPD PC!  L3.  R> BASE ! ;
