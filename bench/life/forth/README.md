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
