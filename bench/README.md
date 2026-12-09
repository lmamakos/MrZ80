# Benchmarks

Performance benchmarks for the MrZ80 core.  Each benchmark is a small,
self-contained program that measures one aspect of the machine (CPU,
memory, video, I/O subsystems) in a way that is comparable across
implementations.

## Conway's Game of Life — `life/`

The Life series runs the same benchmark — a generation loop over a
cellular-automaton board — in four implementations, so one algorithm can
be compared across the whole stack:

| Directory | Language | Engine |
|-----------|----------|--------|
| `life/z80/` | Z80 assembly | bit-plane 64×64 + byte-per-cell 32×8 |
| `life/basic/` | BASMON BASIC | byte-per-cell |
| `life/forth/` | CamelFORTH blocks 56-63 | bit-plane 64×64 + byte-per-cell 32×8 |
| `life/ssp/` | SSP FORTH (RISC-V) | bit-plane 64×64 + byte-per-cell 32×8 |

The shared design — pattern set, boards, displays, timing method, RNG —
is documented in [`life/README.md`](life/README.md).  Each target
directory carries its own usage notes and a regression check script that
runs the target under an emulator and compares against a Python
reference Life.  The Z80 target builds two images from one source: a
standalone bootable `.bin` and a CP/M `.COM` (selected with `-D CPM`).