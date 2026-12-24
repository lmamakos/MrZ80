# Performance counter words

Forth words for the counters at port `$D9` ([`HARDWARE.md`](../../HARDWARE.md),
"Performance counters"), from **one source** in two environments:

| Environment | Cells | Loads it as | Port |
|---|---|---|---|
| CamelFORTH (standalone, CP/M, RomWBW) | 16-bit | blocks 132-142, generated; `perf` loads them | `camel-port.fth` |
| Mecrisp-Quintus, the SSP monitor | 32-bit | part of the monitor's dictionary | `ssp/fw/apps/perf-port.fs`, hooks in `perf-hooks.fs` |

The words for users are listed in [`doc/FORTH-GLOSSARY.md`](../../doc/FORTH-GLOSSARY.md),
"Performance counters"; the breakpoint hooks in [`USER.md`](../../USER.md) §12.3.

## How a measurement works

Counters are never cleared for a measurement; two readings are subtracted.

- `PERF-START` reads all counters into `PF-B`. In CamelFORTH it reads them just before
  that into `PF-A` too: `PF-B - PF-A` is what a reading costs.
- `PERF-DELTA` reads them into `PF-C` and replaces that by the result,
  `PF-C - PF-B - (PF-B - PF-A)`, or 0 if that is negative.
- `PERF-STOP` is `PERF-DELTA .PERF`. `PERF-LAP` is `PERF-DELTA` and adds the result to a
  series: sum, least and most of each counter, and the number of runs.

The SSP reads the counters while the Z-80 is parked, when they stand still, so there
`PF-A = PF-B`.

For other processing, write a word like `PERF-LAP`: call `PERF-DELTA`, then use `PERF@`
(`n -- ud`) or the 8-byte numbers themselves, `n PF-C PF-N`. For example, the T-states per
instruction, in hundredths:

```forth
: TPI  PERF-DELTA  4 PERF@ DROP 100 UM*  5 PERF@ DROP UM/MOD NIP U. ;
```

(for measurements short enough for one cell).

## Rules for the shared source, `perf.fth`

- Uppercase; one block of 16 lines by 64 columns per `\ ====` section; no line ends in a
  word that parses the next one. `../disasm/mkblocks.py` checks the sizes.
- Numbers are handled byte by byte, so that the size of a cell does not matter.
- Only words that both Forths have. The port defines, before it: `PERF-READ ( a -- )`,
  `PERF-START`, the buffers `PF-A PF-B PF-C PF-SUM PF-LEAST PF-MOST` (96 bytes),
  `PF-W PF-X PF-Y` (8) and `PF-T` (24), and the variables `PF-CY PF-U PF-RUNS`.
- In the Camel port, hexadecimal bytes that begin with a letter are written with a leading
  0: `EB` and others are words of the line editor.
- `PF-A2` and `PF-B1` nest as deep as they do so that as many words begin and end between
  the first two readings as between `PERF-START` and `PERF-DELTA`.

## Test

```sh
make -C forth/blocks && make -C ssp/fw qemu
python3 forth/perf/check.py          # both Forths, seconds
sim/run_perf_count.sh                # the counters themselves, on the real CPU
PARTS=S sim/ssp/p1a_smoke.sh         # the monitor's port and the hooks
```

`tools/z80sim.py` and `tools/wbwsim.py` model the port, but count only T-states, clocks
and I/O operations; the other counters stay 0 there.
