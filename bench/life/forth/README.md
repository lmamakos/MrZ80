# LIFE bench — CamelFORTH

The implementation is in blocks `forth/blocks/56-life.fth` … `63-life.fth`
(built into `forth.blk` by `make -C forth/blocks`).  It uses `FA`,
`SEED`/`RNDX`/`SPARK` and `PLANTAT` from the LIFE! game in blocks 50-55.
All of it is high-level Forth.

## On the machine

```
0 LOAD 1 LOAD blocks 50 63 THRU
LB-ALL
```

| Word | Effect |
|------|--------|
| `LB-ALL` | all four cases |
| `LB-DZ` | the two Dazzler cases |
| `LB-FP` | the two front panel cases |
| `n LBN !` | generations per case (default 10) |
| `DZOFF` | Dazzler display off (`LB-DZ` and `LB-ALL` do this themselves) |

Each case prints `us total` and `ms/gen`.  The blocks run unchanged on both
kernels; `camelf.bin`, which uses the core's custom instructions, takes
44-47 % less time per generation than `camel80.bin`.

### At all three CPU speeds

```
128 131 THRU
100 LIFE3
```

`n LIFE3` runs the four cases, `n` generations each, at 10, 16.7 and 25 MHz, puts the
speed back and prints milliseconds per generation, how many times as fast the higher speeds
are, and whether the final boards are the same. `L3.` prints the table again. 100
generations take about two minutes with `camelf.bin`.

`100 LIFE3` on the board, `camelf.bin`, milliseconds per generation:

| Case | 10 MHz | 16.7 MHz | 25 MHz |
|---|---:|---:|---:|
| Dazzler soup | 259.7 | 155.0 (1.68x) | 105.4 (2.46x) |
| Dazzler R-pent | 225.6 | 134.7 (1.68x) | 91.6 (2.46x) |
| Panel soup | 39.0 | 23.3 (1.67x) | 15.9 (2.46x) |
| Panel R-pent | 26.9 | 16.1 (1.67x) | 11.0 (2.45x) |

## Results

Milliseconds per generation on the 10 MHz emulator; on the board `camelf.bin`
measures 289.6 / 222.2 / 43.4 / 28.8.  All implementations are compared in
[`../README.md`](../README.md).

| | Dazzler soup | Dazzler R-pent | Panel soup | Panel R-pent |
|---|---:|---:|---:|---:|
| `camelf.bin` | 293 | 224 | 44 | 29 |
| `camel80.bin` | 544 | 425 | 78 | 54 |

## Layout

| Blocks | Contents |
|--------|----------|
| 56-57 | arrays; row sums |
| 58-59 | the rule; 64×64 generation and Dazzler output |
| 60-61 | 32×8 board: one byte per column; changed LEDs |
| 62-63 | starting boards; timing and the cases |
| 128 | CPU speed words |
| 129-131 | the benchmark at every CPU speed |

## Regression check

```
make -C forth/blocks
python3 bench/life/forth/lifebench_check.py
```

It runs both kernels.  The emulator carries out the custom instructions
itself (`tools/z80sim.py --custom`).

`forth/life/life_check.py` tests the LIFE! game and must keep passing.

## Kernel quirks

- `."` typed at the prompt prints nothing; use it inside a definition.
- `BEGIN ... WHILE ... REPEAT` leaves the tested value on exit; `DROP` it.
- `DO ... LOOP`'s limit is exclusive.
