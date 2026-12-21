\ text.fth -- loaded with LOADT by the block-system test.  Lines are
\ longer than 64 columns to check that the loader takes whole lines.
\ Shared source: VAR, not VARIABLE (Mecrisp's takes an initial value).
VAR T-ACC  VAR T-MARK  DEPTH CONSTANT T-D0
: T-ADD ( n -- )  T-ACC @ + T-ACC ! ;    1 T-ADD  2 T-ADD  3 T-ADD  4 T-ADD  5 T-ADD  6 T-ADD  7 T-ADD
: T-SUM ( -- n )  T-ACC @ ;
: T-DEPTH-OK ( -- f )  DEPTH T-D0 = ;
