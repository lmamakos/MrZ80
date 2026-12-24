\ perf-hooks.fs -- the performance counters from breakpoint hooks:
\   B 0 aaaa BP-PERF-START     where the measured code begins
\   B 1 bbbb BP-PERF-STOP      ends; print on the SSP's own screen, seen when it is
\                              shown again.  The serial pin is the Z80's now, so
\                              there only .PERF shows the result, later
\            BP-PERF-LAP       ends; add to the series that .PERF-LAPS prints
\            BP-PERF-BREAK     ends; stop, and print after the BREAK line
: perf@ ( n -- ud )  pf-c pf-n dup @ swap 4 + @ ;
: bp-perf-start ( n type paddr pc by -- )  2drop 2drop drop perf-start ;
: bp-perf-stop ( n type paddr pc by -- )
  2drop 2drop drop perf-delta
  SSP_CONN_ROUTE @ SSP_CONN_ROUTE_OUT_HDMI and if .perf then ;
: bp-perf-lap ( n type paddr pc by -- )  2drop 2drop drop perf-lap ;
: bp-perf-break ( n type paddr pc by -- )
  2drop 2drop drop perf-delta  ['] .perf m-hafter !  bp-stop ;
