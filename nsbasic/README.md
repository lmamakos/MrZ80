# North Star BASIC and FPBASIC for CP/M

North Star's own BASIC, release 5.5, as CP/M programs, and the whole source. The FP versions calculate with the MrZ80's
[floating point unit](../doc/FLOATING_POINT.md), through its ports `$DA` and `$DB`.

North Star Computers made the Horizon and its floating point board, and no longer exists. Its BASIC is here to preserve
it: [`nsbasic.azm`](nsbasic.azm) is the source of all eight programs on North Star's disk, disassembled, with names and
comments, and it assembles to each of them byte for byte. The programs are North Star's work (COPYRIGHT NORTH STAR
COMPUTERS, INC., 1978, 1980, 1981).

| Program | Digits | Arithmetic |
|---------|--------|------------|
| `NSBASIC`, `NSBAS10`, `NSBAS12`, `NSBAS14` | 8, 10, 12, 14 | software; needs no special hardware |
| `FPBASIC`, `FPBAS10`, `FPBAS12`, `FPBAS14` | 8, 10, 12, 14 | the floating point unit |

## Building

```sh
make -j4 -C nsbasic
make -j4 -C nsbasic check
```

The `.COM` files are then in `nsbasic/build/`, which git ignores. `check` compares the source with North Star's programs
(below), and runs the CP/M programs in the emulator, the FP versions with a model of the unit. `make romwbw` puts all
eight in user area 5 of the MrZ80 utilities disk.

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

## How it works

`nsdos.azm` replaces North Star DOS: the table of entries at `0100h`, and behind it the console and the disk, on
top of CP/M's BDOS. BASIC follows at `1000h`, its original address. `mkcom.py` joins the two. Switches in the source change
BASIC in two places:

- `RND(-1)` waits for the disk controller to get a random number. It now calls `nsdos.azm`.
- In the FP versions, the routine that passes the operands by the addresses of North Star's board uses the ports.
  North Star's routine never reports the board's "division by zero"; this one does.

## The source

[`nsbasic.azm`](nsbasic.azm) is about 7,000 lines for `um80`, with names for the routines and the variables, comments, and
an introduction to how it works at the top. The names and comments come from reading the code; North Star's own source
is not known to us.

Four switches select what is assembled (`um80 ... -D DIGITS=14 -D FPU=1`):

| Switch | |
|--------|--------|
| `DIGITS` | the precision: 8, 10, 12 or 14. 8 if it is not given |
| `FPU` | 0: BASIC calculates itself. 1: North Star's floating point board does it |
| `PORTS` | 1, with `FPU=1`: the floating point unit is used through the ports `$DA` and `$DB`, not as North Star's board in memory |
| `CPMDOS` | 1: `RND(-1)` gets its random number from `nsdos.azm`, not from the disk controller |

The last three are 0 if they are not given. The CP/M programs are assembled with `CPMDOS=1`, and the FP versions with
`FPU=1` and `PORTS=1`. The source can also be moved: set `ORIGIN` and `DOS` at its top.

What differs between the precisions is written with three symbols: `DIGITS`, `LAST` (from the first byte of a number to its
last) and `NUMLEN` (the bytes of a number). The macro `NUM` holds a constant with 14 digits, and takes as many of them as
are needed. The polynomials for `EXP` and `LOG` have one set of constants for 12 and 14 digits, and another for 8 and 10;
`SIN` has one of its own for 8.

### The same bytes as the original

```sh
make -j4 -C nsbasic verify
```

This assembles the source without `PORTS` and `CPMDOS`, and compares the results with the checksums of North Star's programs in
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
where BASIC ends; what is behind it on the disk is not part of the program. An image of that disk is `D01B02.NSI` in
`bitsavers archive.zip`, from <https://deramp.com/downloads/north_star/software/>. Nothing here needs it.
