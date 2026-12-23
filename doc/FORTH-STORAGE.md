# Forth storage: blocks, text files, volumes and disks

This guide explains how the MrZ80's Forths read and keep source code and data.
There are two Forths on the machine:

- **CamelFORTH** runs on the Z80, either on its own (*standalone*: `camel80.bin`
  or `camelf.bin`), as a CP/M program (`camel80cpm.com`), or from RomWBW's boot menu.
- **Mecrisp-Quintus** runs on the SSP, the small RISC-V processor behind the
  debug monitor. You reach it by typing `F` in the monitor.

They load source with the same words, and one source file can work in both. What
differs is where the source comes from, and whether you can write it back.

**Contents:** [In a hurry](#in-a-hurry) ·
[Which Forth has what](#which-forth-has-what) ·
[Blocks](#blocks) ·
[Two ways to lay out source](#two-ways-to-lay-out-source) ·
[Units, slices and volumes](#units-slices-and-volumes) ·
[The partition table (MBR) and labels](#the-partition-table-mbr-and-labels) ·
[Common jobs: CamelFORTH standalone](#common-jobs-camelforth-standalone) ·
[Common jobs: CamelFORTH from RomWBW](#common-jobs-camelforth-from-romwbw) ·
[Common jobs: CamelFORTH under CP/M](#common-jobs-camelforth-under-cpm) ·
[Common jobs: the SSP monitor](#common-jobs-the-ssp-monitor) ·
[A library: many files in one](#a-library-many-files-in-one) ·
[One file for both Forths](#one-file-for-both-forths) ·
[When something goes wrong](#when-something-goes-wrong)

## In a hurry

**A text file into standalone CamelFORTH.** Copy it into the Forth disk image, on
a PC or on the MiSTer itself, while the image is not mounted:

```sh
python3 forthdisk.py put forth.img 0 0 greet.fth --text
```

Start the `MrZ80-CamelFORTH` launcher and type:

```forth
0 LOAD 1 LOAD blocks     \ once per start: the block system
0 1 VOLUME               \ slice 0 of unit 1, the mounted image
0 LOADT                  \ compile the text that starts at block 0
```

**A text file into the SSP monitor.** Pick it with OSD → **SSP Source File**, enter
the monitor and type:

```
F
0 loadt
```

No conversion is needed: it is the plain file from your PC.

**A whole set of files, into either Forth.** Pack them with `mkforthlib.py`, and pick
what to load from the index: [A library: many files in one](#a-library-many-files-in-one).

## Which Forth has what

| | CamelFORTH standalone | CamelFORTH from RomWBW | CamelFORTH under CP/M | SSP monitor (Mecrisp) |
|---|---|---|---|---|
| Source comes from | RAM disk, disk image, SD card | library in the ROM, disk image, SD card, RAM disk | one CP/M file | one file picked in the OSD |
| Block numbers | yes | yes | yes | yes |
| Classic 64 × 16 blocks: `LOAD` `THRU` `LIST` | yes | yes | yes | yes |
| Text lines: `LOADT` `LISTT` | yes | yes | yes | yes |
| Units | 0, 1 and 2 | 0, 1, 2 and 3 | only 0 | none |
| Slices and labels | on units 1 and 2 | on units 1 and 2 | no | no |
| Partition table (MBR) | on units 1 and 2 | on units 1 and 2 | no | no |
| Writing: `UPDATE` `FLUSH` | yes | yes, but not on unit 0 | yes | no, read only |
| Ready to use | after `0 LOAD 1 LOAD blocks` | always | after `0 LOAD 1 LOAD blocks` | always |

*From RomWBW* means the CamelFORTH in RomWBW's ROM: `F` in its boot menu. A disk written
by one version can be read by the other.

If you only use the monitor, you can skip everything below about units, slices and
partition tables: it has one file, and block numbers count from the start of it.

## Blocks

A **block** is 1024 bytes. Everything here is addressed by block number, counted
from 0 at the start of whatever you are using: a slice of a disk, the RAM disk, a
CP/M file or an SSP source file. Block `n` starts at byte `n` × 1024. A block has no
name and no type; what is in it is up to you.

| Word | What it does |
|------|------|
| `n BLOCK` | leaves the address of block `n`'s 1024 bytes in memory, reading it if need be |
| `UPDATE` | marks the block you used last as changed |
| `FLUSH` | writes every changed block back |
| `EMPTY-BUFFERS` | forgets changes that have not been written |

`UPDATE` and `FLUSH` are CamelFORTH only. It keeps four blocks in memory, and a
changed block may be written earlier than your `FLUSH` when its buffer is needed for
another. For the same reason, a `BLOCK` address is only good until you have used a
few more blocks.

Block numbers follow the current number base, like any number: `HEX 10 LOADT` starts
at block 16.

## Two ways to lay out source

A block holds bytes. The word you load it with decides how they are read as source.

### Classic blocks: 16 rows of 64 characters

This is the traditional Forth screen. Every row is exactly 64 characters, padded with
spaces, and there are **no line endings**. The first row starts at byte 0, the second
at byte 64, and so on, so 16 rows fill the block exactly.

```
byte    0  ( my first block ) DECIMAL                                    row 0
byte   64  : SQUARED ( n -- n*n )  DUP * ;                               row 1
byte  128  : CUBED ( n -- n*n*n )  DUP SQUARED * ;                       row 2
byte  192  3 CUBED .                                                     row 3
  ...      (spaces)                                                      rows 4-15
```

```forth
1 LIST          \ show block 1
1 LOAD          \ compile it: prints 27
50 55 THRU      \ compile blocks 50 to 55, in order
```

A longer program continues in the next block, and you load them all with `THRU`. The
block editor (`screen`, then `n EDIT`) edits this layout, and the block library in
`forth.ram` is written in it.

### Text: lines of any length

This is an ordinary text file. A line ends with **LF** (Linux, macOS) or **CR LF**
(Windows, CP/M), and may be up to 255 characters long. The text runs on through as
many blocks as it needs, and a line may cross from one block into the next.

```forth
\ greet.fth -- a text file that both Forths accept
DECIMAL
: STARS ( n -- )
  0 DO
    [CHAR] * EMIT
  LOOP CR ;
: GREET ( -- )  ." HELLO FROM A TEXT FILE" CR  10 STARS ;
GREET
```

You give only the block where the text **starts**:

```forth
0 LISTT         \ show the text from block 0, with line numbers
0 LOADT         \ compile it
```

The text stops at the first **NUL** byte (a zero), or at the end of the volume or
file. Everything after the NUL in that block is ignored. A CP/M text file ends with
`^Z` (character 26) instead, so tell the loader:

```forth
20 26 LOAD-UNTIL        \ start at block 20, stop at character 26
20 26 LIST-UNTIL        \ the same, only showing it
```

### Which one to use

| | Classic blocks | Text |
|---|---|---|
| Compile | `n LOAD`, `a b THRU` | `n LOADT`, `n c LOAD-UNTIL` |
| Show | `n LIST` | `n LISTT`, `n c LIST-UNTIL` |
| Lines | exactly 64 characters, no line ending | up to 255 characters, LF or CR LF |
| `n` is | the one block to load | the block where the text starts |
| Ends | after row 16 | at a NUL, at the character you name, or at the end |
| Errors name | block and row, counting from 0 | starting block and line, counting from 1 |
| Good for | editing on the machine itself | files from a PC editor, version control |

**Both can live side by side** on one volume. Just keep a note of which blocks hold
what:

```
block 0        greet.fth, text                   0 LOADT
block 1        a classic block                   1 LOAD
blocks 10-..   dos.fth, text with CR LF          10 LOADT
```

Nothing on the disk marks a block as one or the other, so it is up to you to use the
matching word. Using the wrong one does no harm to the disk, but it won't compile:

```forth
0 LOAD          \ text read as rows:   RS?  STOPPED IN BLOCK 0 ROW 1
1 LOADT         \ rows read as text:   LINE TOO LONG  STOPPED IN BLOCK 1 LINE 1
```

The one place that looks at the contents and decides for itself is the monitor's
**SSP Autoload**: block 0 with neither a line feed nor a NUL is taken as a classic
block, and anything else as text.

In both layouts a `( comment )` or a `." string"` has to finish on the row or line
where it starts. A `:` definition may span as many as you like. Source may load
other source, up to four levels deep.

## Units, slices and volumes

*CamelFORTH, standalone or from RomWBW. Under CP/M there is only unit 0, and the monitor
has none of this.*

A disk can be very large, while a block number only goes so far. So storage is divided
in steps:

- A **unit** is a device. Units have fixed numbers:

  | Unit | Device | How it is divided |
  |------|--------|-------------------|
  | 0 | the RAM disk, filled from `forth.ram` | not divided: one volume of 8192 blocks |
  | 1 | the image mounted with **SD card image** (`forth.img`) | a disk with slices |
  | 2 | the SD card in the I/O board's socket | a disk with slices |

  In the CamelFORTH from RomWBW, units 1 and 2 are the same, but the RAM disk is
  **unit 3**, and unit 0 is the library in the ROM: text, and read only.

- A **slice** is an 8 MB piece of a disk: 8192 blocks, numbered 0 to 8191. Slices are
  numbered from 0 too.
- A **volume** is the thing you are working on right now: one slice of one unit.
  `BLOCK`, `LOAD`, `LOADT`, `LIST` and the editor all use the current volume.

So "block 5" is not enough to find something on a disk; "block 5 of slice 1 on unit 1"
is. You choose the slice and unit once, and then use plain block numbers:

```forth
VOL.               \ SLICE 0 UNIT 0     where am I? the RAM disk, at start
1 1 VOLUME         \ slice 1 of unit 1
5 LIST             \ block 5 of that slice
0 0 VOLUME         \ back to the RAM disk
5 LIST             \ block 5 of the RAM disk: a different block
```

`VOLUME` takes the **slice first, then the unit**. The first time you use a disk it
also *mounts* it, which means reading what is on it. Three words show you around:

```forth
.UNITS             \ every unit, and what it holds
0 FIXED SECTORS 16384 SLICES 1
1 DISK SECTORS 51200 SLICES 3
2 DISK NOT MOUNTED
```

`NOT MOUNTED` only means that nobody has looked yet, or that the unit has no Forth
partition ready to use. After `0 1 VOLUME`, `.SLICES` lists the slices of that disk:

```
0 WORK             GEN 0
1 TEXT             GEN 0
2                  GEN 0
```

A changed block remembers which volume it belongs to. You can change volume with
unsaved changes, and `FLUSH` still puts each block where it came from.

> **RomWBW has slices as well.** They are also 8 MB, but they are separate: RomWBW's
> hold CP/M drives and Forth's hold Forth blocks. Slice 0 in one has nothing to do
> with slice 0 in the other, and the unit numbers differ too.

## The partition table (MBR) and labels

*Only disks: units 1 and 2 of CamelFORTH, standalone or from RomWBW.*

The first sector of a disk, the **MBR** (master boot record), holds a table of up to
four **partitions**: which part of the disk belongs to whom. Forth keeps to one
partition of its own, which is why the same card can also carry RomWBW and CP/M:

```
 sector 0     MBR: the partition table
              ├─ RomWBW partition   type 2E   CP/M drives
              ├─ FAT partition      type 0C   ordinary files
              └─ Forth partition    type 2F ──┐
                                              │
 the Forth partition:                         ▼
   first 1 MB     header, and the slice table with the labels
   next 8 MB      slice 0      blocks 0-8191
   next 8 MB      slice 1      blocks 0-8191
   ...
```

`u .PARTS` shows the table of unit `u`: entry, type in hex, first sector, length in
sectors. This one is a RomWBW image with a Forth partition added:

```forth
1 .PARTS
0 2E 2048 1048576
1 6 1050624 786432
2 2F 1837056 34816
3 0 0 0
```

**Labels belong to slices, not to the MBR.** An MBR has no names in it, only types and
positions. The names you see in `.SLICES` are kept in the Forth partition's own slice
table. A label is up to 16 characters and is only there for you to read: you always
select a slice by number.

```forth
0 1 VOLUME                      \ any slice of the disk will do
S" MY-GAMES" 2 LABEL! FLUSH     \ name slice 2 of that disk
.SLICES
```

The `GEN` number next to a label is a counter for your own use, such as a version
number. Nothing changes it for you; `forthdisk.py gen` or `GEN!` sets it.

### Where each idea applies

| | RAM disk (unit 0; from RomWBW, unit 3) | Image or SD card (units 1, 2) | CP/M block file | SSP source file |
|---|---|---|---|---|
| Block number | 0-8191 | 0-8191 in each slice | 0 to the end of the file | 0 to the end of the file |
| Slice | always 0 | yes | always 0 | - |
| `VOLUME` | `0 0 VOLUME`, or `0 3 VOLUME` | `slice unit VOLUME` | not needed | - |
| Label | - | one per slice | - (the file has a name) | - (the file has a name) |
| Partition table | - | yes | - | - |

### Preparing a disk

The `forth.img` in the distribution is ready, with one slice. To make a bigger one, use
`forthdisk.py`. It comes with the distribution and needs Python 3:

```sh
python3 forthdisk.py create big.img --slices 4
python3 forthdisk.py label big.img 0 WORK
python3 forthdisk.py list big.img
```

You can also prepare a disk from Forth. For an SD card that has no partition table yet:

```forth
2 .PARTS           \ look first: NO MBR
2 NEWMBR           \ an empty partition table
4 2 MKPART         \ add a Forth partition with 4 slices
2 FORMAT           \ header and empty slice table
0 2 VOLUME         \ ready to use
```

If the card already has a partition table, leave out `NEWMBR`; `MKPART` uses free space
and leaves the other partitions alone. The partition takes 1 MB plus 8 MB per slice.

Three things to watch:

- `MKPART` says `NO ROOM` if the partition doesn't fit on the disk. To see how big the
  card or image is, type `SDSIZE .UD` or `IMGSIZE .UD`: the answer is in 512-byte
  sectors, so 2048 of them make 1 MB. An older FPGA core can't report a size and gives
  0; `MKPART` then can't check, so make sure yourself.
- `NO MBR` can also mean a card in some other format. `NEWMBR` writes its first sector,
  so use it only on a card with nothing you want to keep.
- Adding a Forth partition to a **RomWBW image file** needs
  `forthdisk.py mkpart IMG --slices N --grow`, and can make the file very large. The
  partition goes after the space RomWBW has reserved, so a 49 MB `hd1k_combo.img` grows
  to nearly 1 GB. A separate `forth.img` is usually simpler, though only one image can
  be mounted at a time.

## Common jobs: CamelFORTH standalone

These assume you have typed `0 LOAD 1 LOAD blocks`. Take care with upper and lower
case: CamelFORTH treats `loadt` and `LOADT` as different words.

### Bring in a file from the PC

```sh
python3 forthdisk.py put forth.img 0 0 greet.fth --text
python3 forthdisk.py put forth.img 0 10 dos.fth --text
```

The numbers are the slice and the first block. `--text` checks the line lengths and
adds the NUL that ends the text. Without it the file is copied as it is, which is right
for classic blocks. The tool prints the blocks it used (`blocks 30-32`), so you know
where the next free one is. It does not warn before overwriting blocks.

On the machine: `0 1 VOLUME 0 LOADT`, or `10 LOADT` for the second file.

> **Do this with the image unmounted**, or `FLUSH` first and mount it again in the OSD
> afterwards. Then type `1 MOUNT`, so that Forth forgets what it remembers of the old
> contents. Always `FLUSH` *before* you change images: `MOUNT` writes any unsaved blocks
> first, and by then they would go to the new image.

### Write and keep your own code

```forth
screen                  \ load the full-screen editor, from the RAM disk
0 1 VOLUME              \ now switch to your disk
5 EDIT                  \ write a classic block
FLUSH                   \ save it
5 LOAD                  \ try it
```

> **Load the library's tools before you change volume.** `screen`, `see`, `disasm` and
> the rest are blocks in `forth.ram`, and they load from the current volume like
> anything else. If you are already on your own disk, type `0 0 VOLUME` first.

The RAM disk accepts changes too, but they are gone at power-off. Anything you want to
keep belongs on unit 1 or 2.

You can also build a block without the editor. Fill it with spaces first, so that the
unused rows are blank:

```forth
3 BLOCK 1024 BLANK UPDATE
S" : HI 42 . ;" 3 BLOCK SWAP CMOVE UPDATE           \ row 0
S" HI" 3 BLOCK 64 + SWAP CMOVE UPDATE               \ row 1
FLUSH  3 LOAD                                       \ prints 42
```

### Copy blocks from the RAM disk to your disk

```forth
: SAVE-BLOCK ( from to -- ) SWAP 0 0 VOLUME BLOCK
  SWAP 0 1 VOLUME BUFFER  1024 CMOVE UPDATE ;
27 100 SAVE-BLOCK  FLUSH      \ RAM disk block 27 -> block 100, slice 0, unit 1
```

### Load your code with one word

Classic block 0 is a good place for an index that loads the rest. Block 0 of a slice
might read:

```forth
( my project: 0 LOAD )
1 3 THRU
10 LOADT
```

Nested loads stay on the volume where the first one started, so an index works from
whichever slice you copy it to.

### Copy your work back to the PC

```sh
python3 forthdisk.py get forth.img 0 5 1 block5.blk     # slice 0, from block 5, 1 block
python3 forthdisk.py copy forth.img backup.img          # the whole Forth partition
```

`get` writes whole blocks: a classic block has no line endings, and a text file has its
NUL and padding at the end. For `copy`, the destination must already exist and have a
partition table; `create` makes one, with at least as many slices as the original.

## Common jobs: CamelFORTH from RomWBW

Press `F` in RomWBW's boot menu. The block system is ready when `ok` appears, so leave
out `0 LOAD 1 LOAD blocks`. Everything under
[CamelFORTH standalone](#common-jobs-camelforth-standalone) works in the same way on
units 1 and 2; this is what differs.

### Use your Forth disk

The image mounted for RomWBW, such as `hd1k_all.img`, normally has no Forth partition.
Pick `forth.img` with **SD card image** instead; you can do that while Forth is running.
Then:

```forth
1 MOUNT                 \ look at the image that is mounted now
0 1 VOLUME .SLICES
```

Before you go back to CP/M from that disk, `FLUSH` and mount the RomWBW image again.

### Load the tools

```forth
0 LISTT                 \ what is in the ROM's library
screen                  \ the full-screen editor
```

`see`, `disasm`, `editor`, `screen`, `timing`, `mmu` and `help` find the library
themselves, so they work whichever volume you are on, and leave you there.

You can't change unit 0. If you `UPDATE` one of its blocks by mistake, `FLUSH` says
`BLOCK WRITE FAILED`; `EMPTY-BUFFERS` throws away the change, and any others that have
not been written yet.

### Use the RAM disk

Load a file such as `forth.ram` with **8MB Disk Image**, and select unit 3:

```forth
0 3 VOLUME
27 LIST
```

The quick reference in blocks 3 and 4 of `forth.ram` is for the standalone version, whose
unit numbers differ. Here, type `help` instead.

To copy from it to your disk, the word is as before, but for the unit:

```forth
: SAVE-BLOCK ( from to -- ) SWAP 0 3 VOLUME BLOCK
  SWAP 0 1 VOLUME BUFFER  1024 CMOVE UPDATE ;
27 100 SAVE-BLOCK  FLUSH      \ RAM disk block 27 -> block 100, slice 0, unit 1
```

## Common jobs: CamelFORTH under CP/M

Here the blocks are one ordinary CP/M file. There are no slices, labels or partition
table to think about, because CP/M's own disk looks after all that. Name the file when
you start:

```
A>CAMEL80CPM WORK.BLK
```

With no name it opens `FORTH.BLK` on the current drive. The file must begin with the
block library, because `0 LOAD 1 LOAD blocks` reads it from there. Make your work file
on a PC from `forth.ram`, with room for your own blocks after the library, and your text
file already in place:

```sh
cp forth.ram work.blk
truncate -s 1M work.blk                                     # room up to block 1023
dd if=greet.fth of=work.blk bs=1024 seek=256 conv=notrunc   # text at block 256
```

Copy `work.blk` to a CP/M disk with `cpmcp` ([`USER.md`](../USER.md) §8.1), start it as
above, and:

```forth
0 LOAD 1 LOAD blocks
256 LOADT
```

`truncate` fills the new space with NULs, which end the text for you. The library uses
the first 256 blocks, so 256 and up are yours.

- **The file does not grow.** A block past its end gives `BLOCK OUTSIDE VOLUME`, so make
  it big enough to begin with. CP/M 2.2 allows files up to 8 MB.
- **It cannot open a second file.** A `.FTH` text file on the CP/M disk has to be copied
  into the block file first, as above.
- `FLUSH` before `bye`. `bye` does not save changed blocks.

## Common jobs: the SSP monitor

The monitor reads one file, up to 8 MB, that you pick with OSD → **SSP Source File**.
Picking it doesn't disturb the Z80 beyond a short pause. Block numbers count from the
start of the file:

```
F
file-info          \ SIZE 177 BLOCKS 1 GEN 1
0 listt            \ have a look
0 loadt            \ compile it
mon                \ back to the monitor
```

- **It is read only.** To change something, edit the file on the PC, copy it to the
  MiSTer and pick it again. `GEN` goes up each time, so you can tell that the new one
  has arrived.
- **What you load lives in the monitor's RAM.** Load it again after a monitor reset, or
  turn on **SSP Autoload**, which loads block 0 of the file for you.
- Upper and lower case are the same here: `loadt` and `LOADT` both work.
- Classic blocks work as well: `0 list`, `0 load`, `1 5 thru`.
- The file is separate from the Forth disks. The monitor cannot read `forth.img`'s
  slices, and CamelFORTH cannot read the SSP source file.

To keep several tools in the one file, pack them into a
[library](#a-library-many-files-in-one).

## A library: many files in one

None of these Forths has a file system with names in it. `mkforthlib.py` is the
stand-in: on the PC, it packs any number of text files into one **library** and puts an
index at the front. In Forth you read the index, find the block number, and load the
file you want. It comes with the distribution and needs Python 3.

```sh
python3 mkforthlib.py -o tools.fth greet.fth dos.fth
```

```forth
0 LISTT            \ read the index
 1 | \ BLOCK  FILE
 2 | \     1  greet.fth  a text file that both Forths accept
 3 | \     2  dos.fth
2 LOADT            \ compile dos.fth, and nothing else
```

- Each file starts on a block boundary and ends with a NUL, which the script adds. That
  NUL is the delimiter: `LOADT` stops there and never runs on into the next file.
- The text after a name is the file's first line, if that is a comment. Start your files
  with one, like `\ greet.fth -- what it does`, and the index explains itself.
- Your source files stay as they are. Keep them on the PC and pack again after a change;
  read the index again too, because block numbers move when a file grows.

### Getting a library to each Forth

| Forth | Make it with | Then |
|---|---|---|
| SSP monitor | `-o tools.fth` | OSD → **SSP Source File**; `F`, then `0 loadt` or `2 loadt` |
| CamelFORTH, its own disk | `-o tools.img --image` | OSD → **SD card image**; `0 1 VOLUME`, `0 LISTT` |
| CamelFORTH, a slice of your disk | `-o tools.fth`, then `forthdisk.py put` | `1 1 VOLUME`, `0 LISTT` |
| CamelFORTH under CP/M | `-o work.blk --after forth.ram` | `CAMEL80CPM WORK.BLK`; `256 LISTT` |
| CamelFORTH, the RAM disk | `-o work.ram --after forth.ram` | OSD → **8MB Disk Image**; `256 LISTT`. From RomWBW, `0 3 VOLUME` first |

**As its own disk.** `--image` makes a complete Forth disk with one slice, labelled with
the file's name. Only one image can be mounted at a time, so it takes the place of
`forth.img`. If the image already exists the script stops, because it may hold your
work; `--force` replaces it.

**On a slice of the disk you already use.** This is the handiest way if you also write
code on the machine: the library and your work are mounted together. It needs a disk
with a slice to spare (the `forth.img` supplied has only one):

```sh
python3 forthdisk.py create forth.img --slices 4      # a new, empty disk
python3 forthdisk.py put forth.img 1 0 tools.fth      # library to slice 1, block 0
python3 forthdisk.py label forth.img 1 TOOLS
```

`create` starts the image from nothing, so don't use it on one that holds your work. To
update the library later, only the `put` line is needed. Always put a library at block 0
of a slice: the numbers in its index count from there. It overwrites the start of that
slice, so give the library a slice of its own.

**After the block library.** `--after forth.ram` makes one file with the standard blocks
first and your library behind them, which is what CamelFORTH under CP/M needs, and it
saves changing volume on the standalone kernel (from RomWBW, select unit 3). The index is
then at block 256, and its numbers already allow for that (`257 LOADT`). The script prints where it put the index.

### Loading a set at once

`--load` makes the index load files too. Repeat it for each file, in the order you want:

```sh
python3 mkforthlib.py -o tools.fth --load greet.fth --load dos.fth greet.fth dos.fth
```

Now `0 LOADT` loads both, while `2 LOADT` still loads just the one. In the monitor, with
**SSP Autoload** on, that happens by itself as soon as you pick the file.

The files are loaded in the number base you are in, so put `DECIMAL` or `HEX` at the top
of each.

## One file for both Forths

`greet.fth` above loads unchanged in both. To write such a file:

- **Use capitals** for the standard words. CamelFORTH insists; Mecrisp doesn't mind.
- **Set the number base** at the top, with `DECIMAL` or `HEX`.
- **Mind the cell size:** 16 bits in CamelFORTH, 32 bits in Mecrisp. Use `CELLS` and
  `CELL+` rather than 2 or 4.
- **`VARIABLE` differs.** Mecrisp expects a starting value (`0 VARIABLE X`), and
  CamelFORTH doesn't.
- Keep each comment and string on one line.

## When something goes wrong

| Message | Meaning | What to do |
|------|------|------|
| `STOPPED IN BLOCK 10 LINE 3` | an error in text; the message before it says what | the block is where the text starts; `10 LISTT` shows the line |
| `STOPPED IN BLOCK 1 ROW 2` | the same, in a classic block | `1 LIST` |
| `dup?`, `loadt?` | CamelFORTH doesn't know the word | check the case: `DUP`, `LOADT` |
| `RS?` or another cut-off word, after `screen` or `see` | the library's block numbers were read from your own disk | `0 0 VOLUME`, then try again |
| `VOLUME?`, `LOADT?` | the block system isn't loaded | `0 LOAD 1 LOAD blocks` |
| `FORTH.LIB is not on the ROM disk.` | CamelFORTH from RomWBW started without its library, so it has only the kernel's words | use the `MRZ80_std.rom` of the distribution |
| `LINE TOO LONG` | a line over 255 characters, or a classic block read as text | shorten it, or use `LOAD` |
| `BLOCK OUTSIDE FILE` | the load starts past the end of the volume or file | check the number, the base and `VOL.` or `file-info` |
| `BLOCK OUTSIDE VOLUME` | `BLOCK` or `BUFFER` past the end | the same |
| `NO FILE` in `file-info` | no SSP source file is loaded | pick one in the OSD |
| `DISK READ FAILED` | no image is mounted, no card is in the socket, or the read went past the card's end | mount the image or check the card. A card you have just put in takes a moment to be ready, so try again |
| `BLOCK WRITE FAILED`, `DISK WRITE FAILED` | the card or image did not take the block: nothing mounted, a read-only image, unit 0 of the CamelFORTH from RomWBW, or a card that is failing or write protected | a changed block stays in its buffer, so fix the cause and `FLUSH` again. If a card keeps doing it, copy off what you need and replace the card |
| `NO MBR` | the disk has no partition table | see [Preparing a disk](#preparing-a-disk) |
| `NO FORTH PARTITION` | there is a table, but nothing in it for Forth | `n u MKPART`, then `u FORMAT` |
| `NOT FORMATTED` | the Forth partition is new | `u FORMAT` |
| `HEADER AND MBR DISAGREE` | the partition's size changed after it was formatted | copy out what you need; `u REFORMAT` clears the labels |
| `NO SUCH VOLUME` | no slice with that number, or the disk isn't ready | `.UNITS`; remember it is slice, then unit |
| `NO SUCH UNIT` | there is no such device; under CP/M only 0 exists | `.UNITS` |

## See also

- [`USER.md`](../USER.md) §9.3 (CamelFORTH) and §12.5 (the monitor's source files)
- [`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md): every word, with its stack effect
- [`forth/storage/README.md`](../forth/storage/README.md): the exact disk layout and the
  source code, for programmers
