# Benchmarks

Performance benchmarks for the MrZ80 core.  Each benchmark is a small,
self-contained program that measures one aspect of the machine (CPU,
memory, video, I/O subsystems) in a way that is comparable across
implementations.

## Conway's Game of Life — `life/`

The same task in four languages: step a board and update its display,
timing each generation.

| Directory | Language |
|-----------|----------|
| `life/z80/` | Z-80 assembly (standalone `.bin` and CP/M `.com`) |
| `life/basic/` | Microsoft BASIC under CP/M: MBASIC and BASCOM |
| `life/forth/` | CamelFORTH, blocks 56-63 |
| `life/ssp/` | Mecrisp FORTH on the RISC-V SSP |

Milliseconds per generation, including the display update (emulation and
simulation; not measured on the board):

| Implementation | Dazzler 64×64 soup | Panel 32×8 soup |
|---|---:|---:|
| SSP Mecrisp (RISC-V) | 7.8 | 1.2 |
| Z-80 assembly | 33.8 | 2.9 |
| CamelFORTH, custom instructions | 337 | 50 |
| CamelFORTH, stock Z-80 | 544 | 78 |
| BASCOM | 1 236 | 32 |
| MBASIC | 18 889 | 1 866 |

The shared definition, the R-pentomino cases and the method are in
[`life/README.md`](life/README.md).
