# North Star BASIC and FPBASIC for CP/M

North Star's own BASIC, release 5.5, as CP/M programs, and the whole source of one of them. The FP versions calculate
with the MrZ80's [floating point unit](../doc/FLOATING_POINT.md), through its ports `$DA` and `$DB`.

North Star Computers made the Horizon and its floating point board, and no longer exists. Its BASIC is here to preserve
it: [`fpbasic.azm`](fpbasic.azm) is all of the 8-digit FPBASIC, disassembled, with names and comments, and it assembles to the
program on North Star's disk byte for byte. The program is North Star's work (COPYRIGHT NORTH STAR COMPUTERS, INC., 1978,
1980, 1981).

| Program | Digits | Arithmetic |
|---------|--------|------------|
| `NSBASIC`, `NSBAS10`, `NSBAS12`, `NSBAS14` | 8, 10, 12, 14 | software; needs no special hardware |
| `FPBASIC`, `FPBAS10`, `FPBAS12`, `FPBAS14` | 8, 10, 12, 14 | the floating point unit |

## Building

```sh
make -C nsbasic
make -C nsbasic check
```

This assembles `FPBASIC` from its source. The seven others are made from the programs on an image of the North Star system
disk "DOS/BASIC 2.1.1", which is not in this repository: `D01B02.NSI` in `bitsavers archive.zip`, from
<https://deramp.com/downloads/north_star/software/>. Copy it to `nsbasic/D01B02.NSI`, which git ignores, or name it:

```sh
make -C nsbasic IMAGE=~/D01B02.NSI
```

The `.COM` files are then in `nsbasic/build/`, which git ignores. `check` runs them in the CP/M
emulator, the FP versions with a model of the unit. `make romwbw` puts all that were built in user area 5 of the
MrZ80 utilities disk.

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
top of CP/M's BDOS. BASIC follows at `1000h`, its original address. `mknsbasic.py` joins the two. BASIC is changed in
two places, `FPBASIC` in its source and the others by `mknsbasic.py`:

- `RND(-1)` waits for the disk controller to get a random number. It now calls `nsdos.azm`.
- In the FP versions, the routine that passes the operands by the addresses of North Star's board uses the ports.
  North Star's routine never reports the board's "division by zero"; this one does.

Release 5.5 was made in four precisions at the address `1000h`. The older ones, for other addresses, will not work
with `nsdos.azm`.

## The source of FPBASIC

[`fpbasic.azm`](fpbasic.azm) is all of the 8-digit FPBASIC: about 6,300 lines for `um80`, with names for the routines and
the variables, comments, and an introduction to how it works at the top. The names and comments come from reading the
code; North Star's own source is not known to us.

Two switches select other code at assembly. Both are 0 if `um80` is not told otherwise, and then the original comes out:

| Switch | With 1 |
|--------|--------|
| `PORTS` | the floating point unit is used through the ports `$DA` and `$DB`, not as North Star's board in memory |
| `CPMDOS` | `RND(-1)` gets its random number from `nsdos.azm`, not from the disk controller |

`FPBASIC.COM` is assembled with both. The source can also be moved: set `ORIGIN` and `DOS` at its top.

```sh
make -C nsbasic verify
```

This assembles the source without the switches, and compares the result with the checksums of North Star's program in
`fpbasic.sha256`. The disk has every BASIC twice, for `1000h` and for `0000h`, and both have to come out.

### Where it comes from

| File | |
|------|---|
| `disasm.py` | follows the code on the disk, and writes the source |
| `fpbasic.ann` | the names, the comments, the kinds of data and the code for the switches, by address; its first lines explain the format |

Nothing about addresses is guessed: the bytes that differ between the two copies on the disk are the addresses. To
correct or add a comment, edit `fpbasic.ann` and run

```sh
make -C nsbasic source                           # needs D01B02.NSI
```

It writes `fpbasic.azm` again, after comparing it with both copies on the disk. Without the disk you can change
`fpbasic.azm` itself, but the next `make source` does not know about it.
