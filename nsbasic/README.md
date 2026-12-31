# North Star BASIC and FPBASIC for CP/M

North Star's own BASIC, release 5.5, as CP/M programs. The FP versions calculate with the MrZ80's
[floating point unit](../doc/FLOATING_POINT.md), through its ports `$DA` and `$DB`.

| Program | Digits | Arithmetic |
|---------|--------|------------|
| `NSBASIC`, `NSBAS10`, `NSBAS12`, `NSBAS14` | 8, 10, 12, 14 | software; needs no special hardware |
| `FPBASIC`, `FPBAS10`, `FPBAS12`, `FPBAS14` | 8, 10, 12, 14 | the floating point unit |

## Building

The programs belong to North Star and are not in this repository. You need an image of the North Star
system disk "DOS/BASIC 2.1.1": `D01B02.NSI` in `bitsavers archive.zip`, from
<https://deramp.com/downloads/north_star/software/>.

Copy it to `nsbasic/D01B02.NSI`, which git ignores, or name it with `IMAGE=`.

```sh
make -C nsbasic                      # or: make -C nsbasic IMAGE=~/D01B02.NSI
make -C nsbasic check
```

The `.COM` files are then in `nsbasic/build/`, which git ignores. `check` runs all eight in the CP/M
emulator, the FP versions with a model of the unit.

If `nsbasic/D01B02.NSI` is there, `make romwbw` puts the programs in user area 5 of the MrZ80 utilities disk; without
it the disk is built without them. **Before you give a disk image or `dist/` to others,** take away `nsbasic/D01B02.NSI` and
the copies in RomWBW's `Source/Images/d_mrz80/u5` (`nsbas*.com`, `fpbas*.com`), and run `make romwbw` again.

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
top of CP/M's BDOS. BASIC follows at `1000h`, its original address. `mknsbasic.py` joins the two and changes BASIC in
two places:

- `RND(-1)` waits for the disk controller to get a random number. It now calls `nsdos.azm`.
- In the FP versions, the routine that passes the operands by the addresses of North Star's board uses the ports.
  North Star's routine never reports the board's "division by zero"; this one does.

Release 5.5 was made in four precisions at the address `1000h`. The older ones, for other addresses, will not work
with `nsdos.azm`.

## The source of FPBASIC

```sh
make -C nsbasic source                           # nsbasic/build/fpbasic.azm
```

This disassembles all of the 8-digit FPBASIC: about 6,300 lines for `um80`, with names for the routines and the
variables, comments, and an introduction to how it works at the top. The source is North Star's program, so
it stays in `build/`. What is here is the program that makes it:

| File | |
|------|---|
| `disasm.py` | follows the code, and writes the source |
| `fpbasic.ann` | the names, the comments and the kinds of data, by address; its first lines explain the format |

Nothing about addresses is guessed. The disk has every BASIC twice, for `1000h` and for `0000h`, and
the bytes that differ are the addresses. `make source` assembles the result for both, and compares it with
both copies. So the source can be changed and moved: set `ORIGIN` and `DOS` at its top.

Two switches select other code at assembly. Both are 0 if `um80` is not told otherwise, and then the original comes out:

| Switch | With 1 |
|--------|--------|
| `PORTS` | the floating point unit is used through the ports `$DA` and `$DB`, not as North Star's board in memory |
| `CPMDOS` | `RND(-1)` gets its random number from `nsdos.azm`, not from the disk controller |

```sh
make -C nsbasic ports                            # nsbasic/build/FPPORT.COM
```

This assembles the source with both, and joins it with `nsdos.azm`. The result does the same as `FPBASIC.COM`, for which
`mknsbasic.py` patches the original program, but it is made from source, so it can be changed. `make check` tests it, too.

The code for the switches is in `fpbasic.ann` (`switch` and `alt`). To correct or add a comment, edit `fpbasic.ann` and run `make source` again. The names and comments come from reading
the code; North Star's own source is not known to us.
