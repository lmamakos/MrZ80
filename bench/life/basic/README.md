# LIFE bench — BASIC under CP/M

One program, `lifebench.bas`, run two ways: interpreted by Microsoft BASIC-80
(`MBASIC.COM`, on the RomWBW ROM disk) and compiled by Microsoft BASCOM.  It needs CP/M memory free up to `$C1FF`: the Dazzler window is at
`$C000`, above BASIC (`CLEAR ,49151`).

## On the machine

The file here has Unix line ends.  Make a CP/M copy, transfer it to a CP/M
disk, and run it:

```sh
python3 bench/life/basic/mkdata.py /tmp/LIFE.BAS
```

```
A>MBASIC LIFE
```

It runs the four cases and prints `ms total` and `ms/gen` for each.  A full
run takes about 7 minutes; the Dazzler cases are about 3 minutes each.
`NG` on line 60 sets the generations per case.

## Compiled

BASCOM takes the same program without the `CLEAR` statement:

```sh
python3 bench/life/basic/mkdata.py /tmp/LIFEC.BAS --compiled
```

```
A>BASCOM LIFEC,LIFEC=LIFEC/O
A>L80 LIFEC,LIFEC/N/E
A>LIFEC
```

## Results

Milliseconds per generation on the 10 MHz emulator, not measured on the
board; all implementations are compared in [`../README.md`](../README.md).

| | Dazzler soup | Dazzler R-pent | Panel soup | Panel R-pent |
|---|---:|---:|---:|---:|
| BASCOM (compiled) | 1 236 | 849 | 32 | 16 |
| MBASIC (interpreted) | 18 889 | 17 023 | 1 866 | 1 032 |

## Notes on speed

- `DEFINT A-Z`: integer arithmetic, and `AND`/`OR`/`XOR` act on 8 cells.
- The most used variables are created first (line 46), because MBASIC
  searches its variable table in creation order.
- The board is updated in place; the row sums are taken before any change.

## Starting boards

The `DATA` lines from 9000 are generated: after editing `lifecommon.py`,
run `mkdata.py`.

## Regression check

```
python3 bench/life/basic/lifebench_check.py
```

It checks both ways of running.  The Microsoft tools are not part of this
repository; the script's header says where it looks for them.
