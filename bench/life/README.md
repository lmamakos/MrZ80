# Conway's Game of Life — benchmark series

Four implementations of one task.  They share the starting boards, the
rule and what must appear on the display; each computes it in the way
that suits its language.

## Results

Milliseconds per generation, including the display update, averaged over
10 generations.  The Z-80 figures are 10 MHz T-state-exact emulation; the
SSP figures are from the cycle-accurate Verilator model.  `camelf` is the
CamelFORTH kernel that uses the core's custom `NEXT`, return-stack and
code-field (`F_ENTER`/`F_DOVAR`) instructions; `camel80` is the stock Z-80
kernel.  The table is from
simulation; the figures measured on the FPGA board follow it.

| Implementation        | Dazzler soup | Dazzler R-pent | Panel soup | Panel R-pent |
|-----------------------|-------------:|---------------:|-----------:|-------------:|
| Z-80 assembly         |         33.8 |           30.3 |        2.9 |          1.9 |
| CamelFORTH `camelf`   |          293 |            224 |         44 |           29 |
| CamelFORTH `camel80`  |          544 |            425 |         78 |           54 |
| BASCOM (compiled)     |        1 236 |            849 |         32 |           16 |
| MBASIC (interpreted)  |       18 889 |         17 023 |      1 866 |        1 032 |
| SSP Mecrisp (RISC-V)  |          7.8 |            3.8 |        1.2 |         0.49 |

Measured on the FPGA board (the others have not been):

| Implementation        | Dazzler soup | Dazzler R-pent | Panel soup | Panel R-pent |
|-----------------------|-------------:|---------------:|-----------:|-------------:|
| CamelFORTH `camelf`   |        289.6 |          222.2 |       43.4 |         28.8 |
| SSP Mecrisp (RISC-V)  |          7.8 |            3.8 |        1.2 |         0.49 |

## The task

| Case | Board | Start |
|------|-------|-------|
| DZ SOUP | 64×64 torus on the Dazzler | 1200 random cells, seed 1234 |
| DZ RPENT | 64×64 torus on the Dazzler | R-pentomino at the centre |
| FP SOUP | 32×8 torus on the panel LEDs | 64 random cells, seed 1234 |
| FP RPENT | 32×8 torus on the panel LEDs | R-pentomino at the centre |

- Rule B3/S23, both boards wrap at the edges, 10 generations per case.
- **Dazzler:** ×4 resolution with the 512-byte buffer (`$0F` = `$4F`):
  64×64, white on black, 4×2 cells per byte.  When a patch of 8×2 cells
  changes, its two window bytes are written.
- **Panel:** 32×8 LED framebuffer mode (`$A0`-`$A7`); only LEDs that
  changed are written.
- The soup is a 16-bit xorshift (`x ^= x<<7; x ^= x>>9; x ^= x<<8`),
  drawing x then y and rejecting occupied cells.

`lifecommon.py` is the reference for all of this: every checker compares
the display (or board) after the run against it.

## Method

All four work on many cells at once with bit-wise logic.  For each row
the 2-bit sum `(s,k)` of every cell with its left and right neighbours is
computed once; three of those give the 3×3 sum, and

    s1,c2 = full add of the three s      p,q = full add of the three k
    x     = c2 XOR p
    next  = (s1 & x & ~q) | (self & ~(s1|x) & (c2 ^ q))

| Implementation | Cells per operation | 64×64 board | 32×8 board |
|---|---|---|---|
| Z-80 assembly | 8 | a 256-byte page per byte column | one byte per column; `RLCA`/`RRCA` wrap |
| CamelFORTH | 16 | four columns of 16-bit words | one byte per column |
| BASIC (both) | 8 | `DEFINT` array of bytes | one integer per column |
| SSP Mecrisp | 32 | two words per row | one word per row |

## Timing

The Z-80 programs read the BenchTimer: assembly and CamelFORTH the 1 µs
channel (`$C8`-`$CB`), BASIC the 1 ms channel (`$C0`-`$C3`, 24 bits are
read, so a run must stay under 4.6 hours).  The SSP reads its 1 MHz
`TICK_US` register.  Setting up and first drawing the board is not timed.

## Regression checks

Each directory has a `lifebench_check.py` that runs the implementation
under emulation and checks all four cases against `lifecommon.py`.
The SSP one loads `lifebench.fs` through the monitor's source loader, as the
OSD's **SSP Source File** does; how to run it on the board is at the top of that
file.
`cpmsim.py` is the small CP/M machine the assembly and MBASIC checks use.
