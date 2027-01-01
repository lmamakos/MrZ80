# MrZ80 MiSTer FPGA

This project implements a Z-80 based system to run CP/M 2.2, CP/M 3.0 and
other operating systems at present.  The intent is to port the RomWBW
system to run on this core in the future.

## Project structure

- **Top-level entity**: `sys_top` (`sys/sys_top.v`). Wraps the MiSTer framework
  (video, audio, SD, HPS I/O) and instantiates CPU/memory components.
- **`MrZ80.sv`**: `module emu` — the MiSTer core shell. Connects to
  `sys_top` via MiSTer's standard interface. Not the top-level entity.
- Project development occurs in a Linux environment.  When editing files,
  use only LF (line feed) characters for end of line; do not insert
  carriage return 0x0D characters.
  
## Quartus revision

`MrZ80.qpf` defines a single revision, `MrZ80`, with its settings
in `MrZ80.qsf` (USB support, Z80, SignalTap off by default, aggressive
optimization settings).

Run Analysis & Synthesis after changing `.qsf` assignments.

## How to add HDL source files

Three mechanisms, pick the right one:

1. **Files under `sys/`**: These files **MUST NEVER BE MODIFIED** and are maintained
   externally.  They are an interface to the "hard wired" ARM CPU running a
   common support application for all MiSTer cores.
2. **Files elsewhere (Components/, new dirs)**: add a direct
   `set_global_assignment -name SYSTEMVERILOG_FILE path/to/your.sv` to
   `MrZ80.qsf`.
3. **IP cores**: create a `.qip` file (same format as `sys.qip`) and add
   `set_global_assignment -name QIP_FILE path/to/core.qip` to
   `MrZ80.qsf`.

## Conditional compilation macros

Five macros are **active** in the current build:

| Macro | Set in | Effect |
|-------|--------|--------|
| `USE_STEREO`, `USE_DUAL_PSG` | `MrZ80.qsf` | configures the vendored `Components/YM2149` cores for two PSGs and a stereo mixer pair, without editing them (`sim/run_psg.sh` passes the same two) |
| `MRZ80_SD_IGNORE_CD` | `MrZ80.qsf` | card-detect no longer gates the secondary SD pins in `sys/sys_top.v` |
| `MRZ80_SD_FORCE` | `MrZ80.qsf` | SD signals always routed to the SDIO pins (boards without an MCP23009); costs the analog video on the shared pins |
| ``` `define SDRAM_CLK_100 ``` | `MrZ80.sv`, at source level | SDRAM controller on the PLL's 100 MHz tap instead of 112 MHz — the timing-closure fallback, and what the machine runs on today |

Because the last one lives in `MrZ80.sv` and not in the `.qsf`, the build settings
are split across two files; `HARDWARE.md` §"Build configuration: conditional
compilation" lists every macro, its state, and what switching it does.

`ARCADE_SYS`, `USE_FB`, `USE_SDRAM`, `USE_DDRAM` and `DEBUG_NOHDMI` appear
commented out in `MrZ80.qsf`. They are stock MiSTer boilerplate: **no source in
this tree tests those names**, so switching them on would change nothing. The
framework names that `sys/` and `MrZ80.sv` actually test are the `MISTER_*` ones
(`MISTER_FB`, `MISTER_DUAL_SDRAM`, `MISTER_DEBUG_NOHDMI`, …), which come from the
MiSTer build system or, for `MISTER_DUAL_SDRAM`, from `sys_dual_sdram.tcl` — a
file `MrZ80.qsf` never sources.

Raising `clk_ram` back to 112 MHz is known but deliberately deferred (see
`HISTORY.md`, "Requirements items 1–7 (closed 2026-12-20)", item 4); do not
"fix" the define as a drive-by.

## Processor limit: 6 cores, shared with Quartus

The development machine has **6 cores** with 12 threads. `nproc` says 12: do not go by it. Quartus runs on
`tycho`, which uses **the same 6 cores**, so every simulation beside a build slows both. Therefore:

- While Quartus builds: at most about **3** simulations at a time. Otherwise: at most about **6**.
- Count everything that runs: each background lane, each part of a lane, and compilers (`verilator --build`).
- Before you start more, look at what is already running (`uptime`, `ps`).
- Lanes that run several simulations at once take `JOBS`: `JOBS=3 sim/run_vt220.sh`, `JOBS=3 sim/run_tek4014.sh`.
  Their default is for a machine that does nothing else. A new lane gets such a setting, too, with a default of
  at most 6.

## Build commands

### Everything at once: the top-level Makefile

`make` brings every artifact up to date (the Z-80 and SSP software, then the
FPGA core only if its inputs' checksum changed); `make dist` assembles `dist/`,
laid out like the MiSTer's `/media/fat`; `make deploy` rsyncs it to the host
`mister` without overwriting `.img` disk images already there. `dist` and
`deploy` never run Quartus: they take the existing `MrZ80.rbf` and warn if it
is stale, so run `make rbf` first after a core change. When a new artifact is meant for the MiSTer, add it to the
`dist` recipe and to the layout in `doc/BUILDING.md`, which lists every target
and prerequisite.

**CP/M programs never go in `dist/games/MrZ80` (owner's rule):** they cannot be used from
there. A new `.COM`, demos and tests included, goes in user area 5 of the MrZ80 utilities
disk, with `MZINFO.COM` and `GFXDEMO.COM`, in the change that adds it:

1. `utils/Makefile`: `install` copies it to `~/RomWBW/Binary/Apps/`.
2. In the RomWBW tree: a line in `Source/Images/hd_mrz80.txt`, and a section in
   `Source/Images/d_mrz80/u5/ReadMe.txt` (both have CRLF line ends).
3. The warning in the `dist` recipe, and `USER.md` §9.2.
4. `make romwbw`, then look for it in `hd1k_mrz80.img`.

`make dist` stops if it finds a `.com` file. Boot images (`.bin`) go in `diags/`.

### Using the build wrapper scripts (recommended)

Two wrapper scripts in `tools/` simplify remote Quartus invocation via SSH+Docker on `tycho`:

```sh
# Full build (analysis, synthesis, place & route):
tools/build.sh

# Synthesis only (skip place & route):
tools/build.sh synth

# Show help:
tools/build.sh help

# Custom quartus_sh arguments:
tools/quartus_build.sh --flow analysis_and_synthesis MrZ80 -c MrZ80
```

**How it works:**
- Both scripts detect the project root automatically (by finding `MrZ80.qpf`/`MrZ80.qsf`).
- `tools/quartus_build.sh`: low-level wrapper that SSH's to `tycho`, runs Docker with Quartus 17.0, and passes all arguments directly to `quartus_sh`.
- `tools/build.sh`: high-level convenience wrapper with common targets (`full`, `synth`, `help`).
- The Docker container mounts the local project directory as `/build`, so output files are written back to the local `output_files/MrZ80.rbf`.

### Manual build via Quartus GUI/CLI (advanced)

If you have Quartus installed locally:

```sh
# GUI: open MrZ80.qpf, Process → Start Compilation
# CLI (headless):
quartus_sh --flow compile MrZ80 -c MrZ80
```

Output: `output_files/MrZ80.rbf`.

**Note:** Building the HDL core typically happens via the wrapper scripts above, which invoke
a containerized Quartus environment on `tycho` to avoid local tool dependencies.

### SSP monitor image

`make ssp` compiles the monitor into `ssp/fw/build/mrz80-ssp.mrz` in seconds
(`tools/ssp_image.py`, in the emulator `tools/ssp_emu.c`); the MiSTer loads that
file at core start. The monitor built into the bitstream,
`ssp/fw/forth_rom.mif`, is separate: no routine target rebuilds it. After an RTL
change that the built-in monitor cannot work with (an SSP register, say), run
`make -C ssp/fw rom`, recommit the `.mif` and rebuild the core. After changing
the RISC-V core, the SSP memories, the kernel or the emulator, run
`make -C sim dict-rtl` (over 20 minutes, in the background): it compiles the monitor on
the RTL and requires the same image. `make -C ssp/fw boot-check` boots the image
on the RTL in seconds.

SSP registers are named by their `SSP_*` constants everywhere (Forth, assembler, docs, tests that
have the monitor), never by address: `tools/ssp_regmap.py` generates them from
`ssp/regs/ssp_regs.csv`, and the monitor defines them all. `make -C sim ssp-map` checks this, and
that the sizes of the SSP's ROM and RAM agree in the RTL, the kernel and the tools. After changing
the RAM size, run it and `make -C sim ssp-ram`, refresh the built-in monitor and rebuild the core.

### Graphics devices

The bitmap page (`Components/BITMAP/`) and the TMS9918A (`Components/VDP18/`) share the block RAM's
second port, and the one turned on last is shown; `gfx_sel` (OSD **Graphics Device**) overrides
that. After changing either, or the arbiter in `MicrocomputerZ80CPM.vhd`, run `make -C sim bitmap` and `make -C sim tms9918` (about a minute each).

### Tektronix 4014

The video terminal's 4014 mode (`Components/TEK4014/`, `Components/DDR3/`; design: `doc/TEK4014_DESIGN.md`) keeps its
picture in the board's DDR3 memory. So does the Z-80's text terminal (`Components/VT220/vt_text.vhd`; design:
`doc/TERMINAL_DDR3_DESIGN.md`), through the same `ddr3_port` in `MrZ80.sv`; the SSP monitor's screen stays on chip (`ON_CHIP`).
After changing the 4014, the port, `vt_text.vhd`, `vt_core.vhd`, `vt_display.vhd` or the wiring in `MrZ80.sv`, run `make -C sim tek4014` (about four minutes; `PARTS=`, `ONLY=` and `JOBS=` of
`sim/run_tek4014.sh` select parts and the number of simulations at a time). `sim/tek4014/tekmodel.py` is a 4014 in Python
that the tests compare with. It has the same values for brightness, speed and flash: change them together.
`sim/tek4014/run_vttest.py` replays the Tektronix tests of `vttest`, if that is installed.

The boot image `textmem` (`testing/textmem.asm`) shows mistakes of the text's memory. After changing it, run
`make -C testing` and `python3 testing/test_textmem.py` (seconds).

`TEKDEMO.COM` and the boot images `tektest`, `tekgin`, `tekthru` and `galactica` get their pictures from `testing/tekpics.py`.
After changing it or `testing/tekdemo.asm`, run `make -C testing` and `python3 testing/test_tekdemo.py` (half a minute; `JOBS=`, `ONLY=`);
after changing how it uses memory or files, also `make romwbw` and `python3 testing/test_tekdemo_cpm.py` (half a minute, six simulations at a time, `JOBS=`; CP/M 2.2, ZSDOS, NZCOM, CP/M 3, ZPM3 and Z3PLUS).
`TEKDEMO` with its work area has to end below `B900h`, or NZCOM has no room for it; the test checks that. New pictures therefore go into `.TEK` files. These are made by `tekpics.py files` and get to the disk through `d_mrz80/u5`.
Use only pictures we may pass on: the plot files in `rricharz/Tek4010` are for personal use only.

### Joysticks and the floating point unit

After changing `Components/JOYSTICK/` or `Components/FPP/fpp_io.vhd`, or their wiring, run `make -C sim joystick`
(seconds; the registers, then both devices in the whole computer, with a stand-in for the floating point unit). After
changing `Components/FPP/`, run `make -C sim fpp` (about a minute): `fpu_port` against its model and against
the host's arithmetic, then a Z-80 program that uses it through its ports.
A new source file that `MicrocomputerZ80CPM.vhd` needs goes into every `sim/run_*.sh` that builds the whole computer.
A new I/O port goes into the table of `sim/sim_unused_io.asm` (`sim/run_perf.sh`), which reads all the others and expects `FF`.

### OSD menu

After changing `CONF_STR` in `MrZ80.sv`, run `make -C sim osd-check` (page and line
lengths, status bits, launchers). File and mount items must stay on the main page:
older MiSTer releases load a launcher's file as the boot ROM if its item is on a
sub-page.

### Build ID stamp (`build_id.v`)

Every Quartus run rewrites `build_id.v` — `sys/build_id.tcl`, registered as
`PRE_FLOW_SCRIPT_FILE` in `MrZ80.qsf`, replaces its single line with
`` `define BUILD_DATE "yymmdd" ``. A modified `build_id.v` in `git status` after a
build is therefore normal, not a stray edit.

**Rule (owner): commit `build_id.v` whenever the FPGA core changes**, so the build
date the OSD reports always identifies a build that corresponds to a commit.

- Core changed (`MrZ80.sv`, `MicrocomputerZ80CPM.vhd`, `rtl/`, `ssp/rtl/`,
  `Components/`, or a `MrZ80.qsf` assignment that alters the netlist):
  commit the new stamp, either as its own commit —
  `build: stamp build_id with YYYY-MM-DD date` (the usual form, see `3149d1d`) —
  or folded into the commit that changes the core.
- Nothing in the core changed (docs-only work, or a rebuild of a bitstream that is
  already committed): discard it instead —
  `git checkout -- build_id.v` — and never leave it dirty for the next session.
- Stage it by name, like everything else here; do not sweep it up with `git add -A`.

### Architecture diagrams

`doc/ARCHITECTURE.md` is a single high-level diagram, `block.svg` — the major
functional blocks on the Z-80 bus, labelled only with their I/O ports and memory
ranges, for people *using* the machine. It comes from `doc/architecture/block.dot`:

```sh
make -C doc/architecture      # -> .svg and .png (needs graphviz/dot)
```

Update the `.dot` source, not the rendered image, whenever a user-visible block or
port changes. There are deliberately no subordinate implementation sheets: port
bits, resets and clock domains belong in `HARDWARE.md` and the RTL. The committed
artifacts are `block.dot` and `block.svg`; PNGs are ignored.
`doc/ARCHITECTURE.md` also holds the port map and the on-screen file-load targets
in text form.

## Z-80 assembler toolchain (`forth/`, and any future Z-80 `.azm`/`.mac` work)

The `forth/` directory (CamelFORTH port) is assembled with **um80/ul80**,
a MACRO-80/LINK-80-compatible toolchain (Python package `um80`, source:
<https://github.com/avwohl/um80_and_friends>). It is *not* preinstalled on a
fresh environment (install with `pip install --user um80` or from the source
tree); on the development machine the tools are on `$PATH` and work directly,
as used by `forth/Makefile` and `testing/Makefile`. The wrapper scripts below
are convenience helpers (plus a portable tool-search) around the same tools.

```sh
# Locate + run any tool from the toolchain (um80, ul80, ud80, ux80, ...):
tools/z80tool.sh um80 forth/camel80.azm -D CPM -g -o /tmp/out.rel -l /tmp/out.prn
tools/z80tool.sh ul80 -p 0 --sym -x -o /tmp/out.hex /tmp/out.rel

# Thin wrappers for the two most commonly used tools:
tools/um80.sh <args...>
tools/ul80.sh <args...>

# One-shot assemble + link + flatten-to-binary (the same recipe
# forth/Makefile uses for camel80.bin), for one-off/exploratory builds:
tools/z80asm.sh forth/camel80.azm                       # -> forth/camel80.{prn,sym,bin}
tools/z80asm.sh -D CPM -o /tmp/camel80cpm forth/camel80.azm
tools/z80asm.sh --help
```

**How the wrappers find a working toolchain:** `tools/z80tool.sh` checks
`$Z80TOOLS_BIN/<tool>` (if set), then `~/um80_and_friends/bin/<tool>`, then
`$PATH` — and actually **runs `<tool> --version`** on each candidate to
confirm it works before using it, rather than trusting whichever comes first
on `$PATH`. If none work, it prints install instructions. Set `Z80TOOLS_BIN`
to override the search if the toolchain lives somewhere else on a given
machine.

For real, repeatable builds (not one-off exploration), prefer `forth/Makefile`
(`cd forth && make`) over `z80asm.sh` — the Makefile is the source of truth
for how `camel80.bin`/`forth.blk` are actually built and installed.

Despite `pasmo` being available, DO NOT use `pasmo` to assemble any Z80
assembly code programs.  Use the `um80`, `ul80` tools instead.

**Version numbers of the CP/M utilities (owner's rule):** when a change adds, removes or
alters what `MZINFO`, `MZSHOW` or `RTTTL` does, raise the version in the text it prints
(`MZINFO 1.1`) in the same change, and in its test. Copies of these programs stay on disk
images that `make deploy` does not replace; the version tells which one is running.

Two more things um80 gets wrong without an error: `-D NAME=0A80h` defines another number (write `0x0A80`), and `NAME equ LABEL`
is 0 if `LABEL` comes later in the source (put a label there, or move the `equ`).

um80 accepts `.PHASE`/`.DEPHASE` but silently IGNORES them (no address
shift). For code copied to and run at another address, write its absolute
self-references as `label+OFFSET` (see `IM` in `testing/sdramstress.asm`).

Z80 ALU ops (`ADD`/`ADC`/`SUB`/`SBC`/`AND`/`OR`/`XOR`/`CP`) take only
registers, `(HL)`, `(IX/IY+d)` or an immediate — **no direct memory operand**;
direct addressing is a `LD` privilege. So `or (VAR+2)` is not a memory
instruction: to um80 the parentheses are just a grouping of a constant
expression, which is then truncated to its low 8 bits and used as the OR
*immediate* (`F6 xx`) — legitimate assembler behavior, no diagnostic, because
it is a valid immediate instruction with the wrong expression. Memory compares
must be written as `LD A,(VAR)` plus register/`(HL)` ops; check the `.prn`
bytes when adding them to a test program. See `t_tick` in
`testing/timertest.asm`.

## Running bare-metal code without hardware

Two quick emulator wrappers live in `tools/`. Use them for fast edit/run
cycles on Forth code; the GHDL/Verilator lanes (`sim/`, commands in
`doc/SSP_STATUS.md` §7) remain the authority for anything cycle- or
RTL-dependent. Both are scriptable from the shell or importable as a library
(`sys.path.insert(0, 'tools')`). `z80sim.py` exits 2 if the target hangs
(no prompt); `qforth.py --check` exits 1 if any line errors. Neither parses
Camel's `word?` error text, so grep the transcript for it when that matters.

### CamelFORTH (Z-80): `tools/z80sim.py`

Runs the bootable kernel in the Python `z80` emulator (`pip install --user
z80`; not preinstalled) with both consoles (serial 82h/83h, video 80h/81h) and the
RAM-disk MMU ports (B8h..BCh) modelled, so the kernel's own `LOAD`/`BLOCK` read the
real `forth/blocks/forth.blk`. A whole session takes seconds.

```sh
# build the stock bootable kernel, load the blocks, run commands:
tools/z80sim.py --build --blk forth/blocks/forth.blk \
    -e INIT -e disasm -e 'HEX 0 4 DISASM'
tools/z80sim.py --bin forth/camel80.bin -f myscript.fth   # prebuilt kernel
```

```python
from z80sim import Z80Forth, build_kernel     # library use
f = Z80Forth(build_kernel(), blk='forth/blocks/forth.blk')
text, ok = f.send('1 2 + .')      # ok=False: no prompt (hung/crashed)
f.poke(0x9000, b'\xf3\xc3'); f.peek(0x9000, 2)    # 64 KB flat RAM
```

The kernel asks at start-up which console to use; `z80sim.py` answers for the
serial port, or for the video terminal with `--console video` (library:
`console='video'`; `console=None` leaves it at the question). On hardware a script
must send a space, or wait ten seconds. After changing the console code in
`forth/plat-boot.azm`, run `forth/console_check.py` (seconds).

`--img FILE` and `--sd FILE` back the image block device (90h) and the SD
card (88h) with host files (written through). Kernels built with
`-D CUSTOM=1` (`camelf.bin`) need `--custom`
(library: `custom=True`), which carries out the core's custom `ED` opcodes
with the core's T-state counts; `sim/run_forth.sh` (real T80 under GHDL, slow)
remains the reference for them, and `sim/run_fcode.sh` tests the code-field
opcodes (`F_ENTER`, `F_DOVAR`) on their own. The `F_ENTER`/`F_DOVAR` code
fields of words compiled at run time are caught only where a `F_NEXT` or a
`JP (HL)` lands on them (see `CustomOps`). Limits: No SSP, MMU frame remapping or SPI timing. It
reproduced real crashes (e.g. the RST 38 on a block that spans a `THRU`), so
trust it for logic bugs; it cannot show hardware timing.

The bitmap graphics page is modelled (`f.pic`, ports DCh-DFh). `GLIFE` (blocks 144-151; all in Forth: 152-156) has its
inner loops in `forth/life/glife.azm`; `forth/life/mkcode.py` makes blocks 145-146 from it at every
`make -C forth/blocks`, so never edit `*-lifecode.fth`. After changing any of them, run
`forth/life/glife_check.py` (seconds; it compares every generation with a reference).

The floating point words (`fp`, blocks 160-167) come from `forth/fpp/`, and LUNAR LANDER (`lander`, blocks 168-215)
from `forth/lander/`; both have a README. Never edit `*-fp.fth`, `*-lander.fth`, `fpcode.fth` or `lcode.fth`. After changing
them, `forth/life/mkcode.py` or `tools/gamedev.py`, run `forth/lander/lander_check.py` (about a minute; all three
CamelFORTH environments). `tools/gamedev.py` adds the TMS9918A, the joysticks, the floating point unit
and the first PSG to any of the emulators; with `skip=True` a wait for the next picture takes no real time.

North Star BASIC for CP/M (`nsbasic/`, README there) is part of the project to preserve it (owner). All programs are
assembled from `nsbasic/nsbasic.azm`, with the switches `DIGITS`, `FPU` and `CPMFIL` (1: files of CP/M, through `cpmfiles.azm`; 0: North
Star disks, through `nsdos.azm`). North Star's system disk, `nsbasic/D01B02.NSI`, is in the repository (owner): never change it, work on a copy. Do not commit other disk images or the `.COM`
files. After changing anything there, run `make -j4 -C nsbasic check` (seconds), and after changing `cpmfiles.azm` or what `CPMFIL` selects
also `make -C nsbasic check-cpm` (half a minute; real CP/M 2.2, ZSDOS and CP/M 3 in `wbwsim`). The first also requires that the source without the
changes for CP/M still gives North Star's eight programs, byte for byte. Only 8 and 14 digits are built for CP/M (owner); 10 and 12 stay in the source for
that check. Anything that depends on the precision is written with
`DIGITS`, `LAST` or `NUMLEN`, never as a number.
`make romwbw` puts the programs on the utilities disk through `d_mrz80/u5`; they are not in `hd_mrz80.txt`.

### RomWBW ROMs: `tools/wbwsim.py`

Boots `~/RomWBW/Binary/MRZ80_std.rom` (or `--rom`) with the MMU, the three ACIAs and
their interrupts, the HBIOS timer interrupt, clock, disk devices and RAM disk
modelled; each `-e LINE` is typed at the machine, first at the boot loader's prompt:
`tools/wbwsim.py -e f -e '.UNITS'`. After changing `forth/plat-hbios.azm`,
`forth/mrz80.azm`, `forth/romwbw.azm`, the block sources or `forth/romwbw/`, run `make romwbw` and
`python3 forth/romwbw/wbw_check.py` (seconds). It tests the ROM, not the
files here, and fails if the two differ. Then `make -C forth portable` and
`python3 forth/romwbw/portable_check.py` (seconds) test the versions for other machines, built
with `-D MRZ80=0`.

### Mecrisp-Quintus (RISC-V SSP): `tools/qforth.py`

Drives the Mecrisp REPL of the SSP firmware under `qemu-system-riscv32`
(`make -C ssp/fw qemu`, or `--build`). Same kernel and Forth sources as the
silicon image, ns16550 console, everything in DRAM.

```sh
tools/qforth.py --build -e ': sq dup * ;' -e '7 sq .'
tools/qforth.py -f ssp/fw/apps/mycode.fs --strip --check   # exit 1 on any error
# preload a test image into guest RAM (free from 0x80100000):
tools/qforth.py --load /tmp/img.bin@0x80100000 -e '$80100000 c@ .'
```

Limits: no SSP bridge registers (`SSP_*`), no Z-80, no real UART timing.
Code that touches `SSP_*` or the monitor is tested on the Verilator lane:
`make -C sim smoke-p1a`. Input is paced byte-by-byte on the echo
(unpaced bursts silently lose characters); an error line has no `ok.`, which
is how `--check` detects it.

### Shared Forth source: the Z-80 disassembler

`forth/disasm/z80dis.fth` is loaded unchanged by both CamelFORTH (generated
blocks 30-49) and the SSP monitor (spliced in by `tools/ssp_appsrc.py` at
the `\ @include` line of `ssp/fw/apps/monitor.fs`). Edit only the shared core
and the small per-environment ports; never the generated `3x-`/`4x-disasm.fth`.
`make -C forth/disasm check` (~6 s) assembles every disassembled line back to
bytes and requires byte-identical output from both environments. Rules, port
contract and workflow: `forth/disasm/README.md`. The monitor's own port is
tested by `PARTS=H sim/ssp/p1a_smoke.sh`. After changing the core, rebuild the
Camel blocks (`make -C forth/blocks`) and the monitor (`make ssp`).

### Shared Forth source: the block system and the loader

`forth/storage/` (`loader.fth`, `blocks.fth`, `disk.fth`) is the block system
of every CamelFORTH platform and, for `loader.fth`, the SSP monitor's source
loader. Camel gets it as generated blocks 64-98 (`forth/storage/camel-port.fth`
through `mkblocks.py`; never edit `forth/blocks/*-storage.fth`); the monitor
splices it in through `ssp/fw/apps/loader-port.fs`. Rules, port contract and
disk layout: `forth/storage/README.md`. `python3 forth/storage/test/check.py`
runs the same scenario in both Forths (z80sim with `--img`/`--sd` disk files,
qforth with RAM disks) and requires identical transcripts. After changing
`INIT`, the tool loaders in block 2 or a platform file, also run
`python3 forth/storage/test/init_check.py` (seconds). CamelFORTH's
platform code is one file per platform (`forth/plat-boot.azm`,
`forth/plat-cpm.azm`, `forth/plat-hbios.azm`); the contract is in `forth/camel80.azm`.
Words for the MrZ80's hardware go in `forth/mrz80.azm`, HBIOS calls in `forth/romwbw.azm`; every
version for the MrZ80 has them, and the switches `MRZ80` and `ROMWBW` leave them out
(`forth/README.md`).
`bench/life/cpmsim.py` runs `camel80cpm.com`, or `camelf.com` with `custom=True`, with a host directory as its
drive (`drive=`, `block=True`).

### Porting facts that bit us

- Mecrisp is **case-insensitive**; CamelFORTH is **case-sensitive** (kernel
  names are uppercase). Shared Forth source is therefore written UPPERCASE.
- Mecrisp has no `.R`, `WITHIN` or `?OF`-style helpers; its `CASE`/`OF` is
  standard (`OF` drops the selector). It needs `0 variable x` in
  `compiletoflash`; Camel's `VARIABLE` takes no initial value.
- Camel blocks are 16 lines x 64 columns, evaluated one line at a time: a
  parsing word and its argument (`."`, `(`, `POSTPONE x`) must share a line.
  A definition may span blocks only if loaded by `THRU` (a typed `n LOAD` in
  compile state just compiles the `LOAD`).

## Target device

Cyclone V `5CSEBA6U23I7` (DE10-Nano / MiSTer).

## Important gotchas
- None of the files in the  `sys/` directory shall be modified or changed in any way.
  They are maintained externally and define an interface to the ARM processor running
  a support application for the FPGA core.
- **PLLs are generated IP** — `rtl/pll/`, `sys/pll_hdmi/`, `sys/pll_audio/`.
  Regenerate via MegaWizard; do not hand-edit `.v` files in these dirs.
- **No single command runs every test.** The simulation lanes are the
  `sim/run_*.sh` scripts and the `sim/Makefile` targets; run the ones that cover
  what changed, then verify on hardware. After any change to `Components/Z80/`,
  run at least `sim/run_z80sweep.sh` and `sim/run_z80ref.sh` (T80 against a
  reference emulator, under a minute each), `sim/run_fcode.sh`,
  `sim/run_ixstack.sh`, `sim/run_custint.sh` (the custom instructions with interrupts, about a minute)
  and `sim/run_cycle_golden.sh`.
- **The `*.qsf~` file** and other files with a `~` suffix are a stale editor
  backup files; ignore them.
- When adding pins, add both the `set_location_assignment` and
  `set_instance_assignment` IO standard, matching the pattern of existing
  entries in the `.qsf`.

## Documentation audiences

`USER.md` (the user guide) and the reference documents it links to
(`README.md`, `HARDWARE.md`, `doc/SSP_MANUAL.md`, `doc/OVERVIEW.md`, `doc/ARCHITECTURE.md`,
`doc/DAZZLER.md`, `Components/FRONTPANEL/README.md`, …) are written for people
who use the machine. Keep project bookkeeping out of them: no round numbers
(`R44`), decision or question IDs (`D-27`, `OQ-27`), milestone, owner or
hand-off notes, and no build-process detail beyond a link to
`doc/BUILDING.md`. State what the machine does now, not when or why it
changed. That history belongs in `doc/SSP_STATUS.md`, `doc/SSP_DESIGN.md` §17,
`HISTORY.md` and commit messages. The same goes for new code comments: explain
the code; leave its project history to those files and to `git log`. When a
user-visible behaviour changes, update `USER.md` along with the reference
document.

## SSP documentation

For users: `doc/SSP_MANUAL.md` (its ```` ```forth ```` blocks are tested by `make -C sim ssp-live`; run it
after changing them, or the monitor). The development work is documented in two files in `doc/`:

- `doc/SSP_STATUS.md` — current state, the active and next milestone plans
  with checklists, backlog, owner questions, hazards, commands and
  environment. Read it first; update its §1–§5 at the end of every session.
- `doc/SSP_DESIGN.md` — spec and decisions (what and why). Change spec
  sections only when a design decision changes; append one §17 entry per
  round. Never rewrite earlier history (mark errors `[Rn erratum: …]`).

Keep milestone plans in `SSP_STATUS.md`, not in separate plan files.

Serial ports: two UARTs that are always there, each fixed to its pins (user port, HPS port); the OSD's
**Serial at $82** exchanges their chip selects (`$82`, `$84`). After changing them, `rtl/serial_route.v` or their
wiring in `MrZ80.sv`, run `make -C sim serial-ports` and `make -C sim terminal`.

Console surfaces (R44): the serial ports and the video terminal
+ keyboard (`$80`/`$81`) both follow the 6850 master-reset semantics RomWBW's
ACIA driver detects; the SSP monitor can sit on its own video terminal
(`ssp/rtl/ssp_vdu.vhd`), entered by OSD **Enter SSP Monitor** with **SSP
Console** picking Serial/Video. Regression lanes: `make -C sim terminal`
(real terminal registers and keys + `ssp_vdu` + ACIA master reset, GHDL),
`make -C sim vt220` (screen contents and pictures, about 20 minutes with 6 at a time; specification:
`doc/TERMINAL_DESIGN.md`), `make -C sim indicators` (the title line's indicators, set
by a Z-80 program) and
`make -C sim vdu` (console routing on the p1a lane).

## What not to commit

Do **not** track intermediate files that are ephemeral or can easily be
regenerated from sources in the repo. Examples:

- Simulator build/work dirs: Verilator `sim/ssp/obj*/`, GHDL
  `work-obj*.cf`, `/tmp/<name>` work dirs.
- Waveform/debug dumps: `*.vcd`, `*.fst`, `*.ghw`, `*.lxt`, `*.wlf`, etc.
- Compiler/tool outputs: object files, executables, Quartus `db/`,
  `incremental_db/`, `output_files/`, scratch logs and captured traces.

Before committing, check `git status` for new build or debug output, and
stage files explicitly rather than with `git add -A` or `git add .`. When a
new tool produces a new kind of intermediate file, add it to the relevant
`.gitignore` in the same change. Exceptions are deliberate deliverables
built by a documented recipe, such as committed firmware `.hex` goldens or
release `.rbf` files. Large generated files committed by mistake bloat the
history permanently unless it is rewritten, which happened once already
(see `doc/SSP_STATUS.md` §1.5).
