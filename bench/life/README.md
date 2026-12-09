# Conway's Game of Life — benchmark series

One Life benchmark, four implementations (Z80 assembly, BASMON BASIC,
CamelFORTH, SSP FORTH), so the same algorithm runs from the bare metal
to the interpreter and the numbers are comparable.  Every target drives
the same two displays and reports per-generation timing the same way.

## Results

Wall-clock time for a single B3/S23 generation, as each target reports it.
The three Z80 targets are 10 MHz, T-state-exact simulation (= real time);
the SSP is native RV32 Mecrisp on the cycle-accurate p1a Verilator lane --
a different, native CPU, shown for contrast.

| Target                      | Dazzler 64×64   | Front panel 32×8 |
|-----------------------------|----------------:|-----------------:|
| Z80 assembly                |      93 ms/gen  |      19 ms/gen   |
| CamelFORTH (interpreted)    |     740 ms/gen  |     320 ms/gen   |
| BASMON BASIC (interpreted)  | ~440,000 ms/gen | ~27,600 ms/gen   |
| SSP Mecrisp (native RV32)   |    12.6 ms/gen  |     5.6 ms/gen   |

BASIC's interpreted byte-per-cell engine is the slow end of the range
(~7 min for a Dazzler generation); the native-code SSP is the quickest of
the four on both boards.  The Dazzler engine is bit-plane for assembly,
CamelFORTH and SSP but byte-per-cell for BASIC, while the panel is
byte-per-cell in every target.  The dense 1200-cell Dazzler soup
(drawing-dominated) runs ~124 ms/gen in assembly, ~1.08 s in CamelFORTH,
~481 s in BASIC and ~23 ms in the SSP.

## Boards and displays

- **Dazzler, 64×64 torus** — monochrome mode (format byte `$28`: 2 KB
  picture buffer, black & white, intensity on); a live cell is the white
  nybble `$F`.  The assembly, FORTH and SSP targets use the bit-plane
  engine (16 cells per 16-bit word — the same algorithm as the LIFE!
  game in `forth/blocks` 50-55); the BASIC target uses byte-per-cell.
- **Front panel, 32×8 torus** — the 32×8 LED framebuffer mode
  (`$A0`-`$A7`); byte-per-cell engine in *every* target so the panel
  numbers compare 1:1.  The pulsar does not fit 32×8 and is skipped
  there.

Both boards wrap (torus): a cell at the edge has neighbours on the
opposite side.

## Pattern set

Planted at the board centre — (32,32) on the Dazzler, (16,4) on the
panel.  Coordinates are (dx,dy) from the pattern origin:

| # | Pattern | Cells |
|---|---------|-------|
| 1 | blinker | (0,0) (1,0) (2,0) |
| 2 | toad | (1,0) (2,0) (3,0) (0,1) (1,1) (2,1) |
| 3 | beacon | (0,0) (1,0) (0,1) (1,1) (2,2) (3,2) (2,3) (3,3) |
| 4 | glider | (1,0) (2,1) (0,2) (1,2) (2,2) |
| 5 | LWSS | (1,0) (2,0) (3,0) (4,0) (0,1) (4,1) (4,2) (0,3) (3,3) |
| 6 | pulsar | 48 cells, 13×13, period 3 |
| 7 | R-pentomino | (1,0) (2,0) (0,1) (1,1) (1,2) |

Adding a pattern: append its (dx,dy) pair list (terminated by 99 in the
FORTH/asm targets) and extend the pattern table; the check scripts carry
the same list as a Python reference.

## Random soup

Seedable 16-bit xorshift — the SEED/RNDX/SPARK algorithm of block 54 —
shared by the assembly, FORTH and SSP targets, so the same seed produces
the identical soup everywhere.  Default soup seed: 1234.  The BASIC
target uses RND (basmon offers no way to set the seed) — a documented
difference.

## Timing

The assembly and CamelFORTH targets latch the BenchTimer microsecond
channel (ch2, ports `$C8`-`$CB`, 1 µs/tick; see HARDWARE.md) around the
N-generation loop and report `us total, ms total, us/gen`.  The BASIC
target's generations run for seconds to minutes -- the microsecond counter
overflows too rapidly for those -- so it latches the millisecond channel
(ch0, ports `$C0`-`$C3`, 1 ms/tick) and reports `ms total, ms/gen`.  The
SSP target uses its 1 MHz `TICK_US` register instead.  `LBN` (FORTH) and
`G<n>` (BASIC) set the generations per timed run; the Results table above
lists the per-generation figures in milliseconds.

## Regression checks

Each target directory has a check script that runs the target under an
emulator (z80sim for the Z80-side targets, QEMU for the SSP) and
compares the boards against a Python reference Life, the timing reports
for sanity, and the data stack for hygiene.  Run them after
`make -C forth/blocks` (and the target's own build, where applicable).