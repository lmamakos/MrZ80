# Building and deploying MrZ80

How to build every file the MrZ80 needs on a MiSTer, and copy them there. Using
the machine once the files are installed is covered in [`USER.md`](../USER.md).

## Prerequisites

| Artifact | Tools |
|----------|-------|
| FPGA core `MrZ80.rbf` | Quartus Prime Lite 17.0. `tools/build.sh` runs it in the `ghcr.io/raetro/quartus:17.0` Docker image on a build host reached over SSH (`tycho` in `tools/quartus_build.sh`; edit it for yours) |
| CamelFORTH, test programs, MZINFO/RTTTL | the `um80`/`ul80` MACRO-80-compatible assembler and linker (`pip install --user um80`); binutils `objcopy`; Python 3 |
| SSP monitor image and factory ROM | a `riscv64-unknown-elf-` binutils, a Mecrisp-Quintus source tree (`MECRISP=`, default `~/mecrisp-quintus/mecrisp-quintus-source`), `qemu-system-riscv32`, Verilator |
| Front-panel profiles | Python ≥ 3.9 with PyYAML |
| RomWBW ROM and disk images | a RomWBW tree with the MrZ80 platform (`ROMWBW=`, default `~/RomWBW`) and its own build tools |
| Deploying | `rsync` and `ssh` on this machine, `rsync` on the MiSTer |

## Make targets

From the top of the tree:

| Command | What it does |
|---------|--------------|
| `make` | Brings everything up to date: the software below, then the FPGA core if any of its inputs changed |
| `make software` | The software only: `forth`, `testing`, `utils`, `ssp` and `profile` |
| `make forth` | `forth/camel80.bin`, `forth/camelf.bin`, `forth/camel80cpm.com`, `forth/blocks/forth.blk` |
| `make testing` | the test and diagnostic programs in `testing/` |
| `make utils` | `utils/mzinfo.com`, `utils/rtttl.com` |
| `make ssp` | `ssp/fw/build/mrz80-ssp.mrz` and the factory ROM `ssp/fw/forth_rom.mif` |
| `make profile` | `Components/FRONTPANEL/tools/profile.fpp` and `example_profiles.fpp` |
| `make rbf` | `output_files/MrZ80.rbf`, rebuilt only when an input changed |
| `make fpga` | `output_files/MrZ80.rbf`, rebuilt unconditionally |
| `make romwbw` | `MRZ80_std.rom`, `MRZ80_debug.rom`, `hd1k_mrz80.img` and `hd1k_all.img` in the RomWBW tree (not part of `make`) |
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

The SSP factory ROM is part of the bitstream: when `make ssp` changes
`ssp/fw/forth_rom.mif`, the next `make rbf` rebuilds the core.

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
    ├── CPMBOOT.BIN           BASIC/monitor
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
    ├── cpm/                  CP/M programs, to copy onto a disk image:
    │                         camel80cpm.com, mzinfo.com, rtttl.com
    ├── ssp/                  Forth source for the SSP monitor: lifebench.fs
    └── diags/                test and diagnostic programs (testing/)
```

`hd_mrz80.img` is RomWBW's `hd1k_prefix.dat` followed by `hd1k_mrz80.img`, so
it can be mounted on its own. `make dist` warns when `utils/*.com` are newer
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
- `ssp/fw/forth_rom.mif` is committed: recommit it whenever `make ssp`
  changes it.
- `dist/`, `output_files/` and the subdirectories' build outputs are not
  tracked.

## Building your own SSP monitor

The monitor is a ROM image, and making a new one takes one command:

```sh
make -C ssp/fw image               # check, then build  ->  ssp/fw/build/mrz80-ssp.mrz
make -C ssp/fw check               # just the quick compile check (about 2 seconds)
make -C ssp/fw install             # build if needed, then scp it to the MiSTer
make -C ssp/fw                     # the image plus the factory ROM (below)
```

The Makefile rebuilds only when an input changed, so running it again after
an edit is always safe. It drives `tools/ssp_image.py`, which you can also run
directly (`-o FILE` to put the image elsewhere, `--dest user@host:/path` for
`--install`).

Copy the `.mrz` to the MiSTer (`install` puts it at
`/media/fat/games/MrZ80/mrz80-ssp.mrz`; `make -C ssp/fw install
MISTER_DEST=user@host:/path` changes that) and pick it with the OSD's **SSP Monitor
ROM** item. The monitor restarts on the new image by itself. The Z80 keeps running
throughout, and no FPGA rebuild is involved.

**What goes in.**

| Input | What it is |
|-------|-----------|
| `ssp/fw/apps/monitor.fs` | The monitor itself: every command, the banner, the prompt loop. This is the file you edit. Its `\ @include <file>` lines splice in shared source such as the Z-80 disassembler, `forth/disasm/z80dis.fth` |
| `ssp/regs/ssp_regs.csv` | The bridge's register file, the one source for both RTL and firmware. It is generated into `ssp/fw/ssp-regs.fs`; the build picks out the `SSP_*` constants that `monitor.fs` mentions *by name*, so a register you add to the CSV is usable in Forth by its name |
| `ssp/fw/*.s` + Mecrisp-Quintus | The Forth kernel for the RV32 core: our three board-specific assembly files plus the Mecrisp-Quintus source tree, which is referenced in place (`~/mecrisp-quintus/mecrisp-quintus-source`, or set `MECRISP`) |

The tools needed are the `riscv64-unknown-elf-` binutils, `qemu-system-riscv32`,
Verilator and Python 3.

**What the build does.** First comes the **compile check**: the same kernel
built for qemu is fed `compiletoflash` and `monitor.fs`, and any line that
doesn't answer `ok.` (an unknown word, a stack error) stops the run in a couple
of seconds, before the slow step. The check can't exercise the SSP registers, and
its dictionary can't be loaded on the board, because that image is linked at qemu's
addresses. Then the **image build** (3 to 4 minutes) types the monitor into the *actual
SSP RTL* running in a Verilator model, at the board's real addresses. It dumps the
ROM, checks that the kernel bytes are untouched, and boots the result once to
prove the monitor's words are resident from power-on.

**What comes out** (all under `ssp/fw/build/`, which git ignores):

| Output | What it is |
|--------|-----------|
| `mrz80-ssp.mrz` | **The image to mount**: 128 KiB, kernel plus compiled dictionary (`-o` changes the name) |
| `mecrisp-ssp-app.bin` / `.hex` | The same image as the build leaves it: the `.bin` is what `mrz80-ssp.mrz` is copied from, the `.hex` is what the simulator lanes load |
| `dict.bin` / `.hex` | Just the dictionary part, from `0x5000` up, handy for diffing two builds |
| `mecrisp-ssp.hex` / `.bin` / `.elf` | The bare kernel with an empty dictionary |

The image baked into
the FPGA bitstream, `ssp/fw/forth_rom.mif`, is a separate, committed artifact:
`make -C ssp/fw rom` regenerates it from the same image (plain `make -C ssp/fw`
does both), and it only reaches the board with the next FPGA build, so everyday
testing never needs it.
