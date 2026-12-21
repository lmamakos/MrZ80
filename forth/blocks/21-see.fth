( 21-see  SEE decompiler )  HEX
: CFA>NFA ( cfa -- nfa|0 ) LATEST @ BEGIN DUP WHILE
 2DUP NFA>CFA = IF NIP EXIT THEN NFA>LFA @ REPEAT NIP ;
: .WORD ( cfa -- ) CFA>NFA ?DUP IF COUNT 7F AND TYPE
 ELSE ." ???" THEN SPACE ;
: .Q 22 EMIT ;    \ emit a " (22 hex) character
\ code field: CALL act (0CD), or custom ED op 00 (act = op)
: CF? ( xt -- f ) DUP C@ 0ED = SWAP 2 + C@ 0= AND ;
: >ACT ( xt -- act ) DUP CF? IF 1+ C@ ELSE 1+ @ THEN ;
: CALL? ( xt -- f ) DUP C@ 0CD = SWAP CF? OR ;
: DOCOL   ['] CFA>NFA >ACT ; \ docolon action address 
: DOCON   ['] BL >ACT ;      \ docon action address
: DOCREA  ['] UINIT >ACT ;   \ docreate/dovar action address
: ACT? ( xt act -- f ) SWAP DUP
     CALL? IF >ACT = ELSE 2DROP 0 THEN ;
DECIMAL
