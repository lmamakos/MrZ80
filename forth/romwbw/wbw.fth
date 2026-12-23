\ wbw.fth -- words of the Forth that RomWBW is supplied with, which
\ the MrZ80 kernel does not have.  API is in the kernel.
\ P@ and P! are port input and output, as PC@ and PC! .
: P@ ( port -- c )  PC@ ;
: P! ( c port -- )  PC! ;
: 2>R ( x1 x2 -- )  R> ROT ROT SWAP >R >R >R ;
: 2R> ( -- x1 x2 )  R> R> R> SWAP ROT >R ;
: D. ( d -- )  DUP >R DABS <# #S R> SIGN #> TYPE SPACE ;
: UD. ( ud -- )  <# #S #> TYPE SPACE ;
\ M*/ multiplies a double by n and divides by u with a triple-cell
\ product in between.  UT* and UT/ are its unsigned halves.
: UT* ( ud u -- lo mid hi )
  DUP >R SWAP >R UM*  R> R> UM*  >R 0 SWAP 0 D+  R> + ;
: UT/ ( lo mid hi u -- ud )
  DUP >R UM/MOD SWAP  ROT SWAP R> UM/MOD NIP SWAP ;
: M*/ ( d1 n u -- d2 )           \ rounds towards zero
  >R  2DUP XOR >R  ABS >R DABS R> UT*  R> R> SWAP >R UT/
  R> 0< IF DNEGATE THEN ;
