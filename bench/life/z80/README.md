# LIFE bench — Z-80 assembly target

The benchmark is a single source file, `lifebench.azm`, that builds **two**
images through one set of `IFDEF CPM` conditionals:

| File | Build | Runs |
|------|-------|------|
| `lifebench.bin` | bare metal, ORG 0, reset vector at 0000h | standalone (OSD boot, or `tools/z80sim.py`) |
| `lifebench.com` | `-D CPM`, code at ORG 100h | CP/M (RomWBW) — an ordinary `.COM` |

Everything else is shared: the bit-plane 64×64 Dazzler engine, the
byte-per-cell 32×8 front-panel engine, the pattern set, the seed-1234 soup,
the Dazzler/front-panel rendering and the BenchTimer timing.  Only the
console (ACIA ports vs BDOS), the entry (reset vector vs CP/M's 0100h load)
and the exit (none vs `Q`) differ between the two builds.

## Build

um80/ul80 toolchain (see `AGENTS.md`; never pasmo).  From this directory:

```sh
# standalone .bin  (ORG 0)
tools/z80tool.sh um80 lifebench.azm      -g -o lifebench.rel  -l lifebench.prn
tools/z80tool.sh ul80 -p 0 -x -o lifebench.hex lifebench.rel
objcopy -I ihex -O binary lifebench.hex lifebench.bin

# CP/M .com  (same source, -D CPM;  ORG 100h)
tools/z80tool.sh um80 lifebench.azm -D CPM -g -o lifebenchc.rel -l lifebenchc.prn
tools/z80tool.sh ul80 -p 0 -x -o lifebenchc.hex lifebenchc.rel
objcopy -I ihex -O binary lifebenchc.hex lifebenchc.img
tail -c +257 lifebenchc.img > lifebench.com     # drop the 0000h pad
```

`-p 0` is used for **both**: the source's `org` directives are absolute
addresses (the boards, window and variables live at fixed spots the code
references by `equ`), and ul80's `-p` would *relocate* the whole image on
top of them.  The `.com` is therefore the flat image minus its first 256
bytes — the 0000h pad CP/M never sees — so the code starts at offset 0 and
CP/M loading it at 0100h puts it exactly where the `equ`s expect.  The
zero-filled gap between code and variables is kept, so loading the image
also clears the boards and window.

## On the machine

The standalone `.bin` is booted from the OSD (or run with
`tools/z80sim.py --bin lifebench.bin`); the `.com` is copied onto a CP/M
disk and run like any other program.  Both give the same interactive
console:

```
LIFE BENCH - Conway Game of Life, MrZ80
Dazzler 64x64 + front panel 32x8, BenchTimer us timing
H or ? for help.  An empty line runs the default suite.

>
```

| Command | Effect |
|---------|--------|
| *(empty line)* | default suite: Dazzler patterns 1-7 + 1200-cell soup |
| `G<n>` | generations per timed run (default 100) |
| `P<n>` | plant pattern n (1-7) on the Dazzler board at the current origin |
| `R` | run `G` timed generations on the Dazzler board |
| `S` | 1200-cell soup (seed 1234) + timed run |
| `F` | front-panel suite (32×8) |
| `V` | print board checksums |
| `H` / `?` | help |
| `Q` | return to CP/M — **CP/M build only** |

The standalone build writes to both the video terminal and the serial
console and reads input from the serial console (both ACIAs get the 6850
master reset at startup).  The CP/M build uses the CP/M console — output via
BDOS function 2, input via function 6 — leaves CP/M's interrupts and its
page zero alone, and adds `Q`, which restores the entry stack pointer and
`ret`s into CCP.  `Q` is meaningless standalone (there is no OS to return
to), so the `.bin` does not accept it.

The Dazzler, front-panel and BenchTimer registers are direct port I/O in
both builds; CP/M does not own them, so the `.com` reaches the hardware the
same way the bare-metal image does.

## Timing

Both builds latch the BenchTimer microsecond channel (ch2, `$C8`-`$CB`,
1 µs/tick; see `HARDWARE.md`) around the generation loop and print
`us total, ms total, us/gen`.  The standalone build runs with interrupts
disabled — it owns the machine.  The CP/M build keeps CP/M's interrupts
enabled for the console and disables them only inside the measured window
(`di` … `ei` around the T0→T1 snapshots), so the two report comparable
numbers.

## Measured (10 MHz; T-state-exact simulation = real time)

- Dazzler 64×64 generation, bit-plane: ≈ 93 ms (blinker); ≈ 124 ms for the
  1200-cell soup — drawing the dense board dominates.
- Front panel 32×8 generation, byte-per-cell: ≈ 19 ms.

This is the hand-written fast path for the same algorithm the CamelFORTH
target interprets (see `../forth/README.md`); the gap between the two is
the interpreter overhead this bench exists to measure.

## Regression check

```
python3 bench/life/z80/lifebench_check.py        # both images, ~1-2 min
```

Runs `lifebench.bin` under `tools/z80sim.py` (ACIA console), and
`lifebench.com` under a minimal BDOS model built into the checker: it serves
BDOS functions 2 and 6 from Python queues at a breakpoint on address 5,
keeps the Dazzler/front-panel/BenchTimer ports modelled (z80sim's
`TickTracker` + `Peripherals`), and fakes CCP so the `.com`'s `Q` →
`ld sp,(OLDSP); ret` lands on a marker — a clean exit.  Both images are
checked for pattern planting against a Python reference Life, the soup's
plant count and board, and a plausible timing report; the `.com` additionally
checks the BDOS banner and the `Q` exit.

## Memory map

Standalone is ORG 0; the CP/M image starts at 0100h and leaves page zero to
CP/M.  The RAM layout below is identical for both.

```
0000  reset vector (standalone only)    4000  BOARD0  64x64 board A   (512 B)
0100  code                              4200  BOARD1  64x64 board B   (512 B)
3F00  stack top (grows down)            4400  WIN     Dazzler window   (2048 B)
                                        4C00  FPB     panel board      (256 B)
                                        4D00  FPB2    panel board 2
                                        5000  variables / scratch
```