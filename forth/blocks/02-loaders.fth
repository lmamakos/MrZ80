( 02 loaders for the optional blocks )  DECIMAL
: editor ." basic block editor.." HERE 5 7 THRU
    HERE SWAP - ." done. " . ." bytes" CR ;
: screen ." Screen editor.. "  HERE 9 20 THRU
    HERE SWAP - ." done. " . ." bytes" CR ;
: see ." SEE word.." HERE 21 24 THRU HERE SWAP - ." done "
  . ." bytes" CR ;
: perf ." perf.." HERE 132 142 THRU HERE SWAP - ." done "
  . ." bytes" CR ;
: disasm ." DISASM.." HERE 30 49 THRU HERE SWAP - ." done "
  . ." bytes" CR ;
