# CamelFORTH Z-80 

## Background

This FORTH implementation has been modified from its original target
of running on a Z-80 CP/M system to also run on the "bare metal" of a
Z-80 system, with direct I/O to the console and no other operating
system.  The intention is to use it as a standalone capability to
explore the hardware of the system and act as a sort of monitor
program.


## Platforms

Everything that depends on where the kernel runs is in one platform
file, which `camel80.azm` includes twice (once for the origin and end
of RAM, once for the console, storage and start-up words).  The
contract a platform file meets is in the comment above the include.

| Build | Platform file | Runs as |
|-------|---------------|---------|
| `camel80.bin`, `camelf.bin` | `plat-boot.azm` | bare metal at 0000h: serial or video console, chosen at start-up; RAM disk, image device (90h) and SD card (88h) |
| `camelf.com`, `camel80cpm.com` (`-D CPM`) | `plat-cpm.azm` | a CP/M 2.2 or 3 program: BIOS console; one block file, named on the command line or `FORTH.BLK` |
| `camel80wbw.bin` (`-D HBIOS`) | `plat-hbios.azm` | a RomWBW ROM application at 0200h: HBIOS console and disks; its library is text on the ROM disk |

`make` builds them all.  `camelf.bin`, `camelf.com` and `camel80wbw.bin` use the core's custom
instructions; `camel80.bin` and `camel80cpm.com` use stock Z-80 instructions only.  Each platform's `DEVICES` table lists its
storage units, unit 0 being the one blocks 0 and 1 are loaded from.

Start-up is the same on bare metal and CP/M: `INIT` loads the bootstrap words in blocks
0 and 1, then runs `blocks`, which loads the block system (`forth/storage`)
and a simple line editor.  It refuses a boot unit that does not hold the library, and
does nothing if it has run already.  The larger tools load when you ask for them:
`screen` (full-screen editor), `see` (decompiler) and `disasm`
(disassembler).  The user guide, `../USER.md` section 9.3, has the details.

The bare-metal kernel prints its start-up messages on both consoles and uses
the one that sends a space or a carriage return first, or the serial port
after ten seconds.  A script that boots it must answer, or wait.
`console_check.py` tests this in the emulator.


## Switches: the CPU, the hardware and RomWBW

`-D CUSTOM=1` builds a kernel for the CPU's custom instructions, all of them; without it, or with
`CUSTOM=0`, it uses stock Z-80 instructions only.  The macros `next`, `rpush..`, `rpop..` and
`codefld` hide the difference.

Two files hold words that several platforms share, but not every machine can use:

| File | Switch | Words |
|---|---|---|
| `mrz80.azm` | `MRZ80`, on unless `-D MRZ80=0` | the MrZ80's hardware: `MS@` `US@` `PHYS>MEM` `MEM>PHYS` `>PHYS` `RDSEC@` `RDSEC!` `RDSIZE` `PERF-READ` |
| `romwbw.azm` | `ROMWBW`, on for CP/M and RomWBW unless `-D ROMWBW=0` | HBIOS calls: `SVC` `API` `HBIOS?` |

A word that needs the MrZ80's ports or memory map belongs in `mrz80.azm`, and must not depend on
the platform.  Test the switches with `IF MRZ80`, not `IFDEF`: they are always defined.  The
constant `PLATFORM` tells a Forth program what it has: 1 bare metal, 2 CP/M, 3 RomWBW or 4 the SSP monitor (`ssp/fw/apps/monitor.fs`), plus 64
with the custom instructions and 128 with `mrz80.azm`.  The sign-on text is made from the same
switches.


## Other machines

`make portable` builds two versions without `mrz80.azm` and without the custom instructions:

- `camelgen.com`, a program for any Z-80 with CP/M 2.2 or 3.  `SVC` works if RomWBW is there.
  Its block library is the same `forth.blk`; the blocks for the MrZ80's hardware do not work.
- `camelgenwbw.bin` and `romwbw/FORTHGEN.LIB`, a RomWBW ROM application and its library.
  `timing` has an `MS@` that counts RomWBW's timer ticks, there is no `US@`, and the packages
  `perf` and `mmu` are left out.  In `romwbw/*.fth`, lines between `\ @mrz80` or `\ @portable`
  and `\ @end` are for one of the two libraries.

`romwbw/portable_check.py` runs both in the emulators and checks that they use no I/O port of
their own.  They have not run on another machine.  What a port of the ROM application still needs:
the library on that machine's ROM disk, as `FORTH.LIB` in one piece; room for the kernel
(8 KB; RomWBW reserves 5.75 KB for its own Forth outside the MrZ80's ROMs); and, for disks as
units 1 and 2, a search for that machine's disk type in `platinit`, which knows only the MrZ80's.


## The RomWBW version

The kernel and its library `FORTH.LIB` are part of the MrZ80's RomWBW ROM.

- `plat-hbios.azm` has no bootstrap `LOAD` of blocks.  At start-up it finds
  `FORTH.LIB` in the directory of the ROM disk (a CP/M disk, read only) and
  `INIT` compiles the text at its block 1.  The file must be in one piece.
- `romwbw/mklib.py` makes `FORTH.LIB` from the same block sources as
  `forth.blk`, without comments, plus the files in `romwbw/`.  To add a
  package, add it to `packages` there; the loader word of that name is made
  for you.  About 12 KB is free on the ROM disk.
- Everything goes through HBIOS except the words of `mrz80.azm`: the RAM disk is
  outside the memory HBIOS can address, and HBIOS does not know the timers.
- Interrupts stay on, and page 0 and everything from FE00h up belong to HBIOS.
- `make wbw-install` copies both files to the RomWBW tree, and `make romwbw` in
  the project's top directory does that and builds the ROMs.
- `romwbw/wbw_check.py` boots the finished standard ROM in `../tools/wbwsim.py`
  and tests all of this in a few seconds.


## Storage

The block system, the source loader and the disk words are shared with
the SSP's Mecrisp monitor.  How to use them: `../doc/FORTH-STORAGE.md`;
the disk layout and the source: `storage/README.md`.  They become blocks
64-98 of `forth.blk` (generated; do not edit `blocks/*-storage.fth`).


## Performance counters

`perf` loads words that measure a program with the core's performance counters (blocks
132-142). They are generated from `perf/perf.fth`, which the SSP monitor uses too. Do not
edit the generated block files; see `perf/README.md`.


## Floating point, and LUNAR LANDER

`fp` loads words for single precision numbers, which the core's floating point unit calculates
(blocks 160-167, [`fpp/README.md`](fpp/README.md)). `lander` loads them and the game that uses them, the
TMS9918A and the joystick (blocks 168-215, [`lander/README.md`](lander/README.md)). Do not edit the
generated block files.


## Shared Z-80 disassembler

`DISASM` (blocks 30-49) is generated from `disasm/z80dis.fth`, the same source
the SSP monitor's `U` command uses. Do not edit the generated block files; see
`disasm/README.md`.


## Some notes, tools and snippets used for standalone environment

The FPGA core that implements the Z-80 system has an MMU (as
implemented in the `../Components/MMU/MMU.vhd` HDL) that allows
access to a 256MB sized address space, using 4 pages, each 16KB in
size.  Additionally, direct I/O anywhere in that space can be done
using I/O ports to specify the physical address and to read or write
bytes (with auto incrementation of the address pointer).

There is provision to preload an up to 8MB "RAM disk" at the top of
the first 128MB of SDRAM.  The intention is that this RAM disk will be
preloaded by the FPGA core with FORTH blocks containing useful FORTH
words that can be used in the standalone environment.  FORTH block I/O
would use this RAM disk to do I/O on 1KB sized blocks using the common
FORTH block I/O words.


## Some tools and snippets used for the CP/M environment

### listing and copying files in/out disk image

```
cpmls -f z80pack-hd  forthdev.dsk
cpmcp -f z80pack-hd  forthdev.dsk cam* 4:
```

Copying files in and out of CP/M disk, running inside
of SIMH and z80pack environment:

```
cpmcp  -t -f z80pack-hd ../z80pack/cpmsim/disks/drivei.dsk  *.azm *.sub forthmon.blk 4:
```
Use `BUILD.SUB` inside of CP/M to build new binary.  Then copy out the listings file for reference:

```
cpmcp  -t -f z80pack-hd ../z80pack/cpmsim/disks/drivei.dsk    4:camel80.prn .
```

Make blocks file:

```
cat start.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f blank.f|sh mkblk.sh> forthmon.blk
```
