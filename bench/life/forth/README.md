# LIFE bench — CamelFORTH target

The implementation lives in the block sources `forth/blocks/56-life.fth`
… `63-life.fth` (built into `forth.blk` by `make -C forth/blocks`);
this directory holds the regression checker.  The benchmark reuses the
LIFE! game engine (blocks 50-55): block 53's draw table is parameterized
(`PAIRV`) so the bench swaps the game's green for white without changing
game behaviour.

## On the machine

```
0 LOAD 1 LOAD blocks 50 63 THRU
```

loads the bench on top of the stock kernel.  Commands (numbers precede
the word that consumes them):

| Command | Effect |
|---------|--------|
| `n PATTERN` | plant pattern n (1-7) at the centre of the 64×64 board |
| `n LBRUN` | run n timed generations on the Dazzler board, report timing |
| `FP-INIT` | set up the 32×8 front-panel board, LEDs and framebuffer |
| `n FP-PATTERN` | plant pattern n on the panel (6 = pulsar: does not fit) |
| `n FP-RUN` | run n timed generations on the panel board |
| `1234 SEED 64 FP-SOUP` | random soup on the panel board |
| `LBN` | generations per timed run (default 10) |
| `LB-SUITE` | the full Dazzler suite: patterns 1-7 + 1200-cell soup |
| `FP-SUITE` | the full panel suite: patterns 1-5,7 + 64-cell soup |
| `LB-ALL` | both suites |

Example session:

```
50 63 THRU
1 PATTERN 2 LBRUN        ok   1475319 us total, 1475 ms total, 737659 us/gen
LB-SUITE                 ...  eight timed runs, patterns then soup
```

## Timing

`LBRUN`/`FP-RUN` latch the BenchTimer microsecond channel (ch2,
`$C8`-`$CB`) around the generation loop and print
`us total, ms total, us/gen`.  Block 61's `UD/` is a 32/16→32 divide
(the kernel's `UM/MOD` quotient is only 16 bits).

## Measured (10 MHz; T-state-exact simulation = real time)

- Dazzler 64×64 generation, bit-plane, interpreted: ≈ 0.74 s
  (1200-cell soup: ≈ 1.08 s — drawing dominates)
- Front panel 32×8 generation, byte-per-cell, interpreted: ≈ 0.32 s

The hand-written assembly target is expected to be roughly 45× faster
on the Dazzler board (same algorithm, no interpreter overhead).

## Regression check

```
make -C forth/blocks
python3 bench/life/forth/lifebench_check.py        (~4 s)
```

Checks the patterns against a Python reference, the monochrome window
bytes, the timing reports, `FPSTEP` vs the reference (six
pattern/generation combinations, including the front-panel framebuffer
mirror), soup planting and stepping, both suites end-to-end, and data
stack hygiene after every command.  All RAM inspection goes through
Forth `C@`, so the same checks apply on hardware.

The LIFE! game regression (`forth/life/life_check.py`) must keep
passing: blocks 50-55 stay byte-identical.

## Kernel quirks (verified against `forth/*.azm`)

- `W@` is the board-INDEX word `( i -- w )` from block 51, not a
  standard word fetch; read RAM with `C@`.
- `."` with an all-space string wedges the parser (the collected string
  is empty and the closing quote is never consumed) — the suites print
  separators with `SPACE`.
- `BEGIN ... WHILE ... REPEAT` leaves the pre-loop stack value on exit;
  `PLANTL`/`FPPLANTL` `DROP` it, like `SPARK`/`RUN` in the game blocks.
- `DO ... LOOP`'s limit is exclusive (`8 1 DO` runs I = 1..7).
- In the simulator `50 63 THRU` needs ~700M T-states, so the checker
  gives `settle()` a high limit.