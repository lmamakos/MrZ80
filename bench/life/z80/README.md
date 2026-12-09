# LIFE bench — Z-80 assembly

One source, `lifebench.azm`, builds two programs:

| File | Runs |
|------|------|
| `lifebench.bin` | standalone (OSD boot, or `tools/z80sim.py --bin`) |
| `lifebench.com` | under CP/M (`-D CPM`) |

```sh
make            # um80/ul80, see AGENTS.md
```

## On the machine

```
> (empty line)   run the four cases
> G100           generations per case (default 10)
> H              help
> Q              return to CP/M (CP/M build only)
```

Each case prints `us total` and `ms/gen`.  The standalone build uses the
video terminal and serial console for output and the serial console for
input; the CP/M build uses the CP/M console.

## Results

Milliseconds per generation on the 10 MHz emulator, not measured on the
board; all implementations are compared in [`../README.md`](../README.md).

| | Dazzler soup | Dazzler R-pent | Panel soup | Panel R-pent |
|---|---:|---:|---:|---:|
| `lifebench.bin` / `.com` | 33.8 | 30.3 | 2.9 | 1.9 |

## Method

8 cells per byte (see `../README.md` for the rule).

- 64×64: byte column *j* is a 256-byte page, so the rows above and below
  are `INC L` away.  One pass takes every row sum into two more sets of
  pages; a second applies the rule two rows at a time, which is one row of
  Dazzler window bytes.
- 32×8: one byte per column, so the vertical wrap is a rotate.

## Memory

Code from `$0100`, stack below `$3F00`, boards and sums `$4000`-`$5FFF`,
Dazzler window `$6000`, tables and the panel board `$6200`-`$66FF`,
variables `$6700`.  The buffers are not part of the image.

## Regression check

```
make && python3 bench/life/z80/lifebench_check.py
```
