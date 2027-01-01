# North Star BASIC and FPBASIC for CP/M

North Star's own BASIC, Version 5.5.0, as CP/M programs, and the whole source. The FP versions calculate with the MrZ80's
[floating point unit](../doc/FLOATING_POINT.md), through its ports `$DA` and `$DB`.

North Star Computers made the Horizon and its floating point board, and no longer exists. Its BASIC is here to preserve
it: [`nsbasic.azm`](nsbasic.azm) is the source of all eight programs on North Star's disk, disassembled, with names and
comments, and it assembles to each of them byte for byte. The programs are North Star's work (COPYRIGHT NORTH STAR
COMPUTERS, INC., 1978, 1980, 1981).

| Program | Digits | Arithmetic |
|---------|--------|------------|
| `NSBASIC`, `NSBAS14` | 8, 14 | software; needs no special hardware |
| `FPBASIC`, `FPBAS14` | 8, 14 | the floating point unit |

These keep their files on North Star disks, as the originals did: a disk is one CP/M file, and original disks can be used.
Each has a second version, with a `C` before the name (`CNSBASIC`, `CNSBAS14`, `CFPBASIC`, `CFPBAS14`), whose
[files are files of CP/M](#the-versions-with-cpm-files). `NSCOPY` copies files from a North Star disk for it.

## Building

```sh
make -j4 -C nsbasic
make -j4 -C nsbasic check
```

The `.COM` files are then in `nsbasic/build/`, which git ignores. `check` compares the source with North Star's programs
(below), and runs the CP/M programs in the emulator, the FP versions with a model of the unit. `make romwbw` puts all
of them in user area 5 of the MrZ80 utilities disk. `make -C nsbasic check-cpm` tests the files of `CNSBASIC` under real
versions of CP/M (2.2, ZSDOS, 3), which RomWBW boots in the emulator; it needs cpmtools.

## Using it

```
FPBASIC                    the North Star disk is NSBASIC.NSI
FPBASIC GAMES WORK         GAMES.NSI is drive 1, WORK.NSI is drive 2 (four at most)
```

A North Star disk is one CP/M file, a plain image of its sectors. If the file does not exist, the program
offers to make an empty disk of 350 KB. Original disks work, too: single density (87.5 KB) and double density
(175 and 350 KB). Copy the image to a CP/M disk and name it on the command line.

Inside, everything is as North Star's manual says. Some commands to begin with:

| Command | |
|---------|---|
| `CAT`, `CAT 2` | the files on drive 1, on drive 2 |
| `NSAVE NAME`, `SAVE NAME`, `LOAD NAME,2` | a new program file, an existing one, from drive 2 |
| `CREATE "DATA",20` | a data file of 20 blocks of 256 bytes |
| `SCR` | clear the program |
| `BYE` | back to CP/M |

If a condition is false, `IF` skips the rest of the line, also after `\`.

Output to device 1 goes to CP/M's printer; devices 2 and up are its auxiliary device.

## The versions with CP/M files

```
CFPBASIC                   start BASIC
CFPBASIC DEMO              load DEMO.NSB and run it
```

Every program and every data file is a file of CP/M. Names are CP/M's, with a drive if you like: `SAVE B:DEMO`. North Star's way
to name one, `DEMO,2`, works, too: 1 is `A:`. There are 3 KB more free memory than in the other versions. What is different:

| | |
|---|---|
| Programs | have the type `.NSB`, which you do not have to type. `SAVE` keeps the old file until the new one is complete |
| Types | `.NSB` is North Star's type 2, a program; every other file is type 3, data. Other numbers in `CREATE` and `OPEN` mean data, too |
| Data files | grow when a program writes behind their end. `CREATE "DATA",20` makes them 20 blocks long, as before |
| What was never written | reads as the end mark, so `TYP` is 0 |
| `CAT` | takes a drive or a name: `CAT 2`, `CAT B:`, `CAT *.NSB`. It shows the length in blocks of 256 bytes |
| `NSAVE NAME 50` | the number has no effect |
| `DESTROY` | does not delete a file that is open |
| `FILE ERROR` | also: the file or the disk is write protected |

The first disk error that CP/M itself reports, for a drive that is not there, for example, ends BASIC, and the program in memory is lost.

`NSCOPY` brings files from a North Star disk. Programs become `.NSB` files, and need no change:

```
NSCOPY GAMES               what is on GAMES.NSI
NSCOPY GAMES CHESS         copy one file
NSCOPY GAMES * B:          copy all files, to drive B
```

A data file with numbers fits only the precision that wrote it, as on North Star's disks.

## How it works

`nsdos.azm` replaces North Star DOS: the table of entries at `0100h`, and behind it the console and the disk, on
top of CP/M's BDOS. BASIC follows at `1000h`, its original address. `mkcom.py` joins the two. Switches in the source change
BASIC in two places:

- `RND(-1)` waits for the disk controller to get a random number. It now calls `nsdos.azm`.
- In the FP versions, the routine that passes the operands by the addresses of North Star's board uses the ports.
  North Star's routine never reports the board's "division by zero"; this one does.

For the versions with CP/M files, `cpmfiles.azm` takes the place of `nsdos.azm`. BASIC asks it for whole files and blocks of
256 bytes, not for sectors, and follows at `0A00h`. Both have the console from `cpmcon.azm`.

## The source

[`nsbasic.azm`](nsbasic.azm) is about 7,000 lines for `um80`, with names for the routines and the variables, comments, and
an introduction to how it works at the top. The names and comments come from reading the code; North Star's own source
is not known to us.

Five switches select what is assembled (`um80 ... -D DIGITS=14 -D FPU=1`):

| Switch | |
|--------|--------|
| `DIGITS` | the precision: 8, 10, 12 or 14. 8 if it is not given. North Star's 10 and 12 can be assembled and are checked below, but are not built for CP/M |
| `FPU` | 0: BASIC calculates itself. 1: North Star's floating point board does it |
| `PORTS` | 1, with `FPU=1`: the floating point unit is used through the ports `FPD` and `FPS`, not as North Star's board in memory |
| `CPMDOS` | 1: `RND(-1)` gets its random number from `nsdos.azm`, not from the disk controller |
| `CPMFIL` | 1, with `CPMDOS=1`: every file is a file of CP/M, through `cpmfiles.azm` |

The last four are 0 if they are not given. The CP/M programs are assembled with `CPMDOS=1`, and the FP versions with
`FPU=1` and `PORTS=1`. The source can also be moved, with `ORIGIN` and `DOS`.

`FPD` and `FPS` are the ports of the floating point unit: one for the numbers and commands, one for the status. They are `$DA` and
`$DB` if they are not given. For a unit at other ports, this builds all programs, with the check for the unit when they start:

```sh
make -C nsbasic FPD=0x50 FPS=0x51
```

Write numbers behind `-D` like this, `0x0A00`: `um80` takes `0A00h` there for another number, without an error.

What differs between the precisions is written with three symbols: `DIGITS`, `LAST` (from the first byte of a number to its
last) and `NUMLEN` (the bytes of a number). The macro `NUM` holds a constant with 14 digits, and takes as many of them as
are needed. The polynomials for `EXP` and `LOG` have one set of constants for 12 and 14 digits, and another for 8 and 10;
`SIN` has one of its own for 8.

### The same bytes as the original

```sh
make -j4 -C nsbasic verify
```

This assembles the source without `PORTS`, `CPMDOS` and `CPMFIL`, and compares the results with the checksums of North Star's programs in
[`nsbasic.sha256`](nsbasic.sha256). The disk has every program twice, for `1000h` and for `0000h`, and all 16 have to come out. So
names and comments can be changed freely, and a mistake in the code is noticed at once.

The commands for the programs with 8 and with 14 digits are at the top of `nsbasic.azm`, to run by hand. `make -C nsbasic
originals` runs these four, always from the beginning, and compares their checksums:

| Program | On North Star's disk | Switches |
|---------|----------------------|----------|
| `NSBASIC.1000.bin` | `BASIC` | `-D DIGITS=8 -D FPU=0` |
| `NSBAS14.1000.bin` | `BASIC14` | `-D DIGITS=14 -D FPU=0` |
| `FPBASIC.1000.bin` | `FPBASIC` | `-D DIGITS=8 -D FPU=1` |
| `FPBAS14.1000.bin` | `FPBAS14` | `-D DIGITS=14 -D FPU=1` |

The checksums are those of the files on the system disk "DOS/BASIC 2.1.1", from their beginning to the address in their bytes 6 and 7,
where BASIC ends; what is behind it on the disk is not part of the program. An image of that disk is here, too:
[`D01B02.NSI`](D01B02.NSI), from `bitsavers archive.zip` at <https://deramp.com/downloads/north_star/software/>. The build does not
need it. `NSCOPY D01B02` shows what is on it, and it can be a disk of `NSBASIC` or `FPBASIC`.
