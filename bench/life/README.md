# Conway's Game of Life — benchmark series

One Life benchmark, four implementations (Z80 assembly, BASMON BASIC,
CamelFORTH, SSP FORTH), so the same algorithm runs from the bare metal
to the interpreter and the numbers are comparable.  Every target drives
the same two displays and reports per-generation timing the same way.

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

Each target latches the BenchTimer microsecond channel (ports `$C8`-`$CB`,
1 µs/tick; see HARDWARE.md) around the N-generation loop and reports
`us total, ms total, us/gen`.  The SSP target uses its 1 MHz `TICK_US`
register instead.  `LBN` (FORTH) sets the generations per timed run.  The
per-generation figure reads most naturally in milliseconds: the native-code
SSP target runs ~12.6 ms/gen on the Dazzler board and ~5.6 ms/gen on the panel.

## Regression checks

Each target directory has a check script that runs the target under an
emulator (z80sim for the Z80-side targets, QEMU for the SSP) and
compares the boards against a Python reference Life, the timing reports
for sanity, and the data stack for hygiene.  Run them after
`make -C forth/blocks` (and the target's own build, where applicable).