# Building and deploying MrZ80

How to build every file the MrZ80 needs on a MiSTer, and copy them there. Using
the machine once the files are installed is covered in [`USER.md`](../USER.md).

## Prerequisites

| Artifact | Tools |
|----------|-------|
| FPGA core `MrZ80.rbf` | Quartus Prime Lite 17.0. `tools/build.sh` runs it in the `ghcr.io/raetro/quartus:17.0` Docker image on a build host reached over SSH (`tycho` in `tools/quartus_build.sh`; edit it for yours) |
| CamelFORTH, test programs, MZINFO/RTTTL/MZSHOW | the `um80`/`ul80` MACRO-80-compatible assembler and linker (`pip install --user um80`); binutils `objcopy`; Python 3 |
| SSP monitor | a `riscv64-unknown-elf-` binutils, a Mecrisp-Quintus source tree (`MECRISP=`, default `~/mecrisp-quintus/mecrisp-quintus-source`), a C compiler, Python 3 |
| Front-panel profiles | Python ≥ 3.9 with PyYAML |
| RomWBW ROM and disk images | a RomWBW tree with the MrZ80 platform (`ROMWBW=`, default `~/RomWBW`) and its own build tools |
| Deploying | `rsync` and `ssh` on this machine, `rsync` on the MiSTer |

## Make targets

From the top of the tree:

| Command | What it does |
|---------|--------------|
| `make` | Brings everything up to date: the software below, then the FPGA core if any of its inputs changed |
| `make software` | The software only: `forth`, `testing`, `utils`, `ssp` and `profile` |
| `make forth` | `forth/camel80.bin`, `forth/camelf.bin`, `forth/camelf.com`, `forth/camel80cpm.com` (the same without the custom instructions), `forth/camel80wbw.bin`, `forth/blocks/forth.blk`, `forth/romwbw/FORTH.LIB` |
| `make -C forth portable` | CamelFORTH for other machines, without the words for the MrZ80's hardware and without its custom instructions: `forth/camelgen.com` for CP/M; `forth/camelgenwbw.bin` and `forth/romwbw/FORTHGEN.LIB` for a RomWBW ROM ([`forth/README.md`](../forth/README.md), "Other machines"). Not part of `make` |
| `make testing` | the test and diagnostic programs in `testing/` |
| `make utils` | the CP/M programs `utils/mzinfo.com`, `utils/rtttl.com`, `utils/mzshow.com` |
| `make -C nsbasic` | North Star BASIC for CP/M, from your copy of a North Star disk, `nsbasic/D01B02.NSI` ([`nsbasic/README.md`](../nsbasic/README.md)). Not part of `make`, but `make romwbw` runs it and puts the programs on the utilities disk if the copy is there. They belong to North Star: see the README before you build something for others |
| `make ssp` | the SSP monitor, `ssp/fw/build/mrz80-ssp.mrz`, and the profiler that it can load, `ssp/fw/build/profile.fs` |
| `make profile` | `Components/FRONTPANEL/tools/profile.fpp` and `example_profiles.fpp` |
| `make rbf` | `output_files/MrZ80.rbf`, rebuilt only when an input changed |
| `make fpga` | `output_files/MrZ80.rbf`, rebuilt unconditionally |
| `make romwbw` | copies `camel80wbw.bin` and `FORTH.LIB` to the RomWBW tree and builds `MRZ80_std.rom`, `MRZ80_debug.rom`, `hd1k_mrz80.img`, `hd1k_all.img` and `hd1k_combo.img` in the RomWBW tree (not part of `make`). The rest of that tree has to be built once first: [`ROMWBW_PORT.md`](ROMWBW_PORT.md) |
| `make dist` | `make software`, then assembles `dist/` (below) with the core as it is |
| `make deploy` | `make dist`, then copies `dist/` to the MiSTer with `rsync`; unchanged files are not sent |
| `make deploy-images` | also replaces the `.img` disk images on the MiSTer |
| `make install` | copies only the core image to the MiSTer |

`make rbf` decides whether the core is current by a checksum of its inputs
(every tracked HDL, constraint, IP and ROM-initialisation file, and the SSP
factory ROM), recorded in `output_files/.MrZ80.inputs` after each build, so a
`git checkout` that only touches timestamps does not trigger a rebuild. After
running `tools/build.sh` by hand, `make rbf-mark` records the result as
current. `make dist` and `make deploy` never start Quartus: they take the
existing `MrZ80.rbf`, and warn when it is not built from the current inputs.
Rebuild it with `make rbf` (or plain `make`) first when the core has changed.

The core has an SSP monitor built in, from the committed file
`ssp/fw/forth_rom.mif`. `make rbf` takes that file as it is, so changing the
monitor doesn't mean rebuilding the core: the MiSTer loads the current monitor
from `mrz80-ssp.mrz` ([below](#building-your-own-ssp-monitor)).

## The distribution tree

`make dist` rebuilds `dist/` from scratch. It mirrors the MiSTer's `/media/fat`:

```
dist/
├── MrZ80.mgl                 menu launcher: RomWBW, with hd1k_all.img mounted
├── MrZ80-CamelFORTH.mgl      menu launcher: bare-metal CamelFORTH, with forth.img mounted
├── _Computer/
│   └── MrZ80_YYYYMMDD.rbf    the core, dated by its build
└── games/MrZ80/
    ├── MRZ80_std.rom         RomWBW            ┐ from the RomWBW tree, when
    ├── MRZ80_debug.rom       RomWBW, verbose   │ present (a warning names any
    ├── hd1k_combo.img        RomWBW disk image │ that is missing)
    ├── hd1k_all.img          RomWBW disk image │
    ├── hd_mrz80.img          utilities slice   ┘
    ├── CPMBOOT.BIN           old BASIC/monitor (deprecated)
    ├── camel80.bin           CamelFORTH, stock Z-80
    ├── camelf.bin            CamelFORTH, custom instructions
    ├── forth.ram             Forth block library for the RAM disk (forth/blocks/forth.blk)
    ├── forth.img             empty disk image: a 1-slice Forth partition
    ├── forthdisk.py          Forth partition tool (tools/forthdisk.py; runs
    │                         on the MiSTer or a PC, Python 3)
    ├── mkforthlib.py         packs Forth text files into a library (tools/mkforthlib.py)
    ├── mrz80-ssp.mrz         SSP monitor ROM
    ├── profile.fpp           front-panel profiles
    ├── example_profiles.fpp
    ├── ssp/                  Forth source for the SSP monitor: lifebench.fs,
    │                         profile.fs
    └── diags/                test and diagnostic boot images (testing/*.bin)
```

There are no CP/M programs in it: CP/M cannot read the MiSTer's folders. They are in user area 5 of
the utilities slice, where `make romwbw` puts them. `make dist` stops if it finds a `.com` file.

`hd_mrz80.img` is RomWBW's `hd1k_prefix.dat` followed by `hd1k_mrz80.img`, so
it can be mounted on its own. `make dist` warns when one of the CP/M programs is newer
than the RomWBW disk images; `make romwbw` refreshes them.

## Copying to the MiSTer

`make deploy` and `make install` reach the MiSTer as the SSH host **`mister`**
(override with `MISTER=`). An entry in `~/.ssh/config` names it:

```
Host mister
    HostName 192.168.1.50     # your MiSTer's address
    User root
```

`ssh-copy-id mister` installs a key so that no password is asked for.

`make deploy` runs `rsync` twice. The first pass copies every file except the
`.img` disk images, replacing older copies. The second copies an `.img` only if
the MiSTer does not have it yet: the core writes to a mounted image, and a
deploy must not overwrite a disk you have been using. `make deploy-images`
replaces them on purpose. Neither pass deletes anything on the MiSTer.
`MISTER_ROOT=` changes the destination root (default `/media/fat`).

Each subdirectory also keeps its own `install` target (`make -C forth install`,
`make -C ssp/fw install`, `make -C testing install`,
`make -C Components/FRONTPANEL/tools install`) that copies just its own files
with `scp` to the same places.

## Repository rules for builds

- Every Quartus run rewrites `build_id.v` with the build date. Commit it when
  the core changed; otherwise `git checkout -- build_id.v`.
- `ssp/fw/forth_rom.mif`, the monitor built into the core, is committed. Only
  `make -C ssp/fw rom` changes it: run it, rebuild the core and commit both
  when the built-in monitor should catch up. That is needed when the RTL
  changes in a way the old monitor can't work with, such as an SSP register.
- The size of the SSP's RAM is `RAM_BYTES` in `ssp_top.v` and `MrZ80.sv`, and
  `RamEnde` in the kernel; `make -C sim ssp-map` finds every place that has to
  agree. A monitor made for more RAM than the core has does not run (it says
  so), so install the core and the monitor together after such a change.
- `dist/`, `output_files/` and the subdirectories' build outputs are not
  tracked.

## Building your own SSP monitor

The monitor is a file of its own, `mrz80-ssp.mrz`. Making a new one takes a few
seconds and one command:

```sh
make -C ssp/fw                     # build  ->  ssp/fw/build/mrz80-ssp.mrz  (or: make ssp)
make -C ssp/fw check               # only see whether the source compiles
make -C ssp/fw install             # build if needed, then scp it to the MiSTer
make -C ssp/fw boot-check          # boot it on a simulation of the SSP (needs Verilator)
```

The Makefile rebuilds only when an input changed, so running it again after
an edit is always safe. It drives `tools/ssp_image.py`, which you can also run
directly (`-o FILE` to put the image elsewhere, `--dest user@host:/path` for
`--install`).

Copy the `.mrz` to the MiSTer (`install` puts it at
`/media/fat/games/MrZ80/mrz80-ssp.mrz`; `make -C ssp/fw install
MISTER_DEST=user@host:/path` changes that) and pick it with the OSD's **SSP Monitor
ROM** item. The monitor restarts on the new image by itself. The Z80 keeps running
throughout, and no FPGA rebuild is involved. The MiSTer remembers the choice and
loads the file each time the core starts, and both launchers name it too. Without
it, the core runs its built-in monitor.

**What goes in.**

| Input | What it is |
|-------|-----------|
| `ssp/fw/apps/monitor.fs` | The monitor itself: every command, the banner, the prompt loop. This is the file you edit. Its `\ @include <file>` lines splice in shared source such as the Z-80 disassembler, `forth/disasm/z80dis.fth` |
| `ssp/regs/ssp_regs.csv` | The bridge's register file, the one source for both RTL and firmware. It is generated into `ssp/fw/ssp-regs.fs` for Forth and `ssp/fw/ssp-regs.inc` for the kernel. Every register's address becomes a constant of the monitor, so a register you add to the CSV is usable by its name (`SSP_TICK_US`); of the masks of their fields, those that `monitor.fs` mentions. Sources never contain an address: `make -C sim ssp-map` checks that |
| `ssp/fw/*.s` + Mecrisp-Quintus | The Forth kernel for the RV32 core: our three board-specific assembly files plus the Mecrisp-Quintus source tree, which is referenced in place (`~/mecrisp-quintus/mecrisp-quintus-source`, or set `MECRISP`) |

The tools needed are the `riscv64-unknown-elf-` binutils, a C compiler and
Python 3.

**What the build does.** The monitor is Forth source, compiled by the Forth kernel
it runs on. The build starts that kernel in a small RISC-V emulator,
`tools/ssp_emu.c`, which has the SSP's memory at the board's own addresses, types
`compiletoflash` and `monitor.fs` into it, and saves the ROM. A line that doesn't
answer `ok.` (an unknown word, a stack error) stops the build and is shown. So does
source that reads or writes the SSP's registers *while it is being compiled*: the
emulator has only the console. Inside a definition that is fine.

The emulator is checked against the real thing: `make -C sim dict-rtl` types the same
source into a Verilator simulation of the SSP hardware and requires the same image,
byte for byte. That takes more than 20 minutes, so it isn't part of the build. Run it
after changing the RISC-V core, the SSP's memory, the kernel or the emulator.

**What comes out** (all under `ssp/fw/build/`, which git ignores):

| Output | What it is |
|--------|-----------|
| `mrz80-ssp.mrz` | **The image to mount**: 128 KiB, kernel plus compiled dictionary (`-o` changes the name) |
| `mecrisp-ssp-app.bin` / `.hex` | The same image as the build leaves it: the `.bin` is what `mrz80-ssp.mrz` is copied from, the `.hex` is what the simulator lanes load |
| `dict.bin` / `.hex` | Just the dictionary part, from `0x5000` up, handy for diffing two builds |
| `mecrisp-ssp.hex` / `.bin` / `.elf` | The bare kernel with an empty dictionary |

The monitor built into the core is the same image in another format,
`ssp/fw/forth_rom.mif`. `make -C ssp/fw rom` regenerates it, and `make -C ssp/fw
rom-check` tells whether it is behind. It reaches the board only with the next FPGA
build, so everyday work never needs it.
