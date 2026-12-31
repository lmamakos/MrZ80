( 02 loaders for the optional blocks )  DECIMAL
\ a b LIB-THRU loads library blocks a to b, on any volume
: LIB-THRU ( a b -- )  HERE >R  VOL-S @ >R  VOL-U @ >R
  0 0 VOLUME  ['] THRU CATCH  R> R> SWAP VOLUME  THROW
  ." done, " HERE R> - U. ." bytes" CR ;
: editor ( -- )  ." line editor.. " 5 7 LIB-THRU ;
: screen ( -- )  ." screen editor.. " 9 20 LIB-THRU ;
: see ( -- )     ." SEE.. " 21 24 LIB-THRU ;
: disasm ( -- )  ." DISASM.. " 30 49 LIB-THRU ;
: perf ( -- )    ." perf.. " 132 142 LIB-THRU ;
: fp ( -- )      ." floating point.. " 160 167 LIB-THRU ;
: lander ( -- )  ." lander.. " 160 215 LIB-THRU ;
