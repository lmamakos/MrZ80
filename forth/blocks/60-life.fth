( 60 LB - FPSTEP: one 32 x 8 generation on the torus, writing  )
( only the cells that changed to the LED framebuffer.          )
: FPSTEP ( -- )
  8 0 DO I 7 + 7 AND 5 LSHIFT FBC @ + RU !
    I 5 LSHIFT FBC @ + RM ! I 1+ 7 AND 5 LSHIFT FBC @ + RD !
    32 0 DO 0 FS !
      I 31 + 31 AND RU @ FPC I RU @ FPC I 1+ 31 AND RU @ FPC
      I 31 + 31 AND RM @ FPC I 1+ 31 AND RM @ FPC
      I 31 + 31 AND RD @ FPC I RD @ FPC I 1+ 31 AND RD @ FPC
      FS @ 3 = IF 1 ELSE FS @ 2 = I RM @ + C@ AND THEN FN !
      FN @ J 5 LSHIFT I + FNB @ + C!
      J 5 LSHIFT I + FBC @ + C@ FN @ = 0= IF
        J 5 LSHIFT I + FPTR PC! FN @ FPBIT PC! THEN
    LOOP LOOP
  FBC @ >R FNB @ FBC ! R> FNB ! ;
