# Forth storage: blocks, text files and disks

This guide shows how to get Forth programs into the MrZ80, how to write and keep your
own on the machine, and how to get them back out. It starts from the beginning: you need
to know how to start the core and use its on-screen display (OSD), both covered in
[`USER.md`](../USER.md), but you don't need to know any Forth.

**Contents**

- Start here:
  [Which Forth do I have?](#which-forth-do-i-have) ·
  [How to read the examples](#how-to-read-the-examples) ·
  [A first session](#a-first-session)
- How storage works:
  [Blocks](#blocks) ·
  [Units, slices and volumes](#units-slices-and-volumes) ·
  [Two ways to lay out source](#two-ways-to-lay-out-source)
- [Getting files to the right place](#getting-files-to-the-right-place)
- Common jobs:
  [CamelFORTH standalone](#common-jobs-camelforth-standalone) ·
  [CamelFORTH from RomWBW](#common-jobs-camelforth-from-romwbw) ·
  [CamelFORTH under CP/M](#common-jobs-camelforth-under-cpm) ·
  [the SSP monitor](#common-jobs-the-ssp-monitor)
- [A library: many files in one](#a-library-many-files-in-one)
- [Preparing a disk](#preparing-a-disk)
- [One file for both Forths](#one-file-for-both-forths)
- [When something goes wrong](#when-something-goes-wrong)
- Reference:
  [Forth words](#reference-forth-words) ·
  [`forthdisk.py`](#reference-forthdiskpy) ·
  [`mkforthlib.py`](#reference-mkforthlibpy) ·
  [Terms](#terms)

## Which Forth do I have?

There are two Forths on the machine. One of them can be started in three ways, so there
are four cases. Find yours here; the rest of the guide uses the names in the first
column.

| Name in this guide | How you start it | What you see | Before you can use storage |
|---|---|---|---|
| **Standalone** | the `MrZ80-CamelFORTH` launcher in the MiSTer menu; press the space bar when it asks | `MrZ80 bare metal` | type `INIT` |
| **From RomWBW** | press `F` at RomWBW's `Boot [H=Help]:` prompt | `MrZ80 RomWBW` | nothing, it is ready |
| **Under CP/M** | type `CAMEL80` at the CP/M prompt, once you have [put it on a CP/M disk](#common-jobs-camelforth-under-cpm) | `MrZ80 CP/M` | type `INIT` |
| **SSP monitor** | open the monitor (OSD → **Enter SSP Monitor**), then type `F` | `ok.` after each line | nothing, it is ready |

The first three are the same Forth, **CamelFORTH**, running on the Z80. The fourth is
**Mecrisp-Quintus**, running on the SSP, the small separate processor behind the debug
monitor. Both load source files with the same words. The SSP monitor can only read one
file at a time, and has no disks, so if that is the one you use, you can skip everything
here about units, slices and partitions.

## How to read the examples

**Where to type it.** Every example says where it belongs:

| Label | Where that is |
|---|---|
| **On your PC** | a terminal (command line) on your own computer, in the folder that holds the files. The scripts need Python 3 |
| **In Forth** | the keyboard or serial terminal of the MrZ80, when Forth shows `ok` |
| **In the monitor** | the same, inside the SSP monitor |
| **At the CP/M prompt** | the same, when CP/M shows a drive letter such as `A>` |
| **In the OSD** | the MiSTer's on-screen menu |

The PC examples are written for Linux and macOS. On Windows, type `py` instead of
`python3`. The scripts also run on the MiSTer itself, which is a small Linux computer:
log in with `ssh root@mister` (or its IP address) and go to `/media/fat/games/MrZ80`.

**How Forth commands look.** A Forth command is a **word**, and its numbers come
*before* it, separated by spaces:

```forth
5 LIST          \ show block 5
0 1 VOLUME      \ use slice 0 of unit 1
```

In other languages the second line might be `VOLUME(0, 1)`. Everything from `\` to the
end of a line is a comment, and so is everything between `( ` and `)`. You don't have to
type the comments in the examples.

To say what numbers a word needs, and what it leaves behind, this guide uses Forth's own
notation: `( slice unit -- )` means "give it a slice number and then a unit number; it
leaves nothing". `( n -- addr )` means "give it a number, and it leaves an address".
Numbers that are left behind wait on the **stack** for the next word to use.

**Capital letters matter in CamelFORTH.** `LIST` and `list` are different words. Most
words are in capitals; the few that load a tool, such as `screen` and `see`, are in
lowercase. In the SSP monitor, capitals and lowercase are the same.

**Numbers** are decimal unless you change that. After `HEX`, `10` means sixteen, for
block numbers as well. `DECIMAL` changes back.

## A first session

This is for the standalone version. **In Forth:**

```forth
INIT
```

It answers `Loading.. done` after a few seconds. The Forth that starts up is a small
core, and `INIT` loads the rest from the block library: a collection of useful words that
the launcher put in memory for you. You need it once after every start. If you type it
twice, it says that the library is already loaded and does nothing.

Now see which storage the machine has:

```forth
.UNITS
0 RAM DISK     8192 BLOCKS
1 CARD IMAGE   NOT MOUNTED
2 SD CARD      NOT MOUNTED
```

`NOT MOUNTED` only means that Forth hasn't looked at that disk yet. Look at a page of the
library, then load a tool from it:

```forth
3 LIST          \ show block 3, a summary of the storage words
see             \ load the tool that shows how a word is written
SEE DUMP        \ use it
```

## Blocks

A **block** is a piece of storage of 1024 bytes. Forth has no files with names. Instead,
blocks are numbered from 0, and you ask for one by its number. A block can hold source
code or any other data; nothing on the disk says which, so it helps to keep a list.

`5 LIST` shows block 5. When a program wants the bytes themselves, it uses these words:

| Word | What it does |
|------|------|
| `n BLOCK` `( n -- addr )` | reads block `n` into memory, and leaves the address of its 1024 bytes |
| `n BUFFER` `( n -- addr )` | the same without reading, for when you are going to replace all of it |
| `UPDATE` `( -- )` | notes that you changed the block you used last |
| `FLUSH` `( -- )` | writes every changed block to its disk |
| `EMPTY-BUFFERS` `( -- )` | forgets changes that haven't been written |

You always work on a copy in memory. Changing it does nothing to the disk until you say
`UPDATE` and then `FLUSH`. **If you remember only one of these words, remember `FLUSH`:
use it before you switch off, change disks or leave Forth.**

Forth keeps the last four blocks in memory. When it needs room for another, it reuses the
oldest, writing it first if you marked it with `UPDATE`. So an address from `BLOCK` is
only good for as long as that block stays in memory. Ask for the block again rather than
keeping its address.

The SSP monitor has `BLOCK`, but can't write: there is no `UPDATE` or `FLUSH`.

## Units, slices and volumes

The machine has several storage devices, so a block number alone isn't enough. Forth
needs to know *which* device.

### The units

A **unit** is a storage device. Each has a fixed number:

| Unit | Standalone | From RomWBW | Under CP/M |
|:---:|---|---|---|
| **0** | the RAM disk, holding the block library | the library in the ROM (text, read only) | the block file |
| **1** | the disk image you mounted in the OSD | the disk image you mounted in the OSD | – |
| **2** | the SD card in the I/O board's socket | the SD card in the I/O board's socket | – |
| **3** | – | the RAM disk | – |

The SSP monitor has no units. It reads the file you picked in the OSD.

You don't have to remember the table: `.UNITS` prints the one for the Forth you are in.
This is what each device really is:

| Name in `.UNITS` | What it is | Are changes kept? |
|---|---|---|
| `RAM DISK` | 8 MB of the machine's memory. The OSD item **8MB Disk Image** fills it from a file, normally `forth.ram` | only until power-off |
| `CARD IMAGE` | one file on the MiSTer, such as `forth.img`, that acts as a disk. You choose it with the OSD item **SD card image** | yes, in that file |
| `SD CARD` | a real card, in the socket on the I/O board. This is *not* the card the MiSTer itself starts from | yes |
| `ROM LIBRARY` | the tools built into the RomWBW ROM | it can't be changed |
| `BLOCK FILE` | an ordinary CP/M file, which you name when you start Forth | yes, in that file |

> **The OSD names are easy to mix up.** "SD card image" is a *file* that plays the part of
> a card: unit 1. "8MB Disk Image" is what fills the RAM disk: unit 0 standalone, or 3
> from RomWBW.

### Slices

Units 1 and 2 can be very large, so they are divided into **slices** of 8 MB. Each slice
has 8192 blocks, numbered from 0 to 8191, and slices are numbered from 0 as well. The
other units aren't divided; they count as a single slice, number 0.

### The current volume

A **volume** is one slice of one unit, and one volume at a time is the *current* one.
`LIST`, `LOAD`, `BLOCK`, the editor and everything else that takes a block number work on
it. `VOLUME` chooses it, with the **slice first and the unit second**:

```forth
VOL.               \ which one am I on?   prints SLICE 0 UNIT 0
1 1 VOLUME         \ go to slice 1 of unit 1
5 LIST             \ show block 5 there
0 0 VOLUME         \ go back to slice 0 of unit 0
5 LIST             \ also block 5, but a different one
```

The first time you choose a slice of a disk, Forth reads what is on that disk. This is
called **mounting** it. Afterwards `.UNITS` shows how many slices it has, and `.SLICES`
lists the slices of the disk you are on:

```forth
0 1 VOLUME
.SLICES
0 WORK             GEN 0
1 TOOLS            GEN 0
2                  GEN 0
```

The names are **labels**, there for you to read; you always choose a slice by its number.
`GEN` is a counter that you can use as a version number. Nothing else uses it.

Changing volume is safe at any time. A changed block remembers where it belongs, and
`FLUSH` writes it there.

> **RomWBW also has slices of 8 MB, but they are not these.** RomWBW's slices hold CP/M
> drives and Forth's slices hold Forth blocks. They are in different parts of the disk,
> and both count from 0.

## Two ways to lay out source

Source code can be stored in blocks in two ways, and there are two sets of words to match:

| | Text | Classic blocks |
|---|---|---|
| What it is | an ordinary text file, as any editor on a PC writes it | 16 rows of exactly 64 characters, the traditional Forth layout |
| Best for | files from a PC | writing on the MrZ80 itself, with the block editor |
| Show it | `n LISTT` | `n LIST` |
| Compile it | `n LOADT` | `n LOAD`, or `first last THRU` for several |
| What `n` is | the block where the text *starts* | the one block to use |
| Where it ends | by itself, at the end of the text | after row 16 |

To *load* or *compile* source means the same as typing it in at the keyboard: definitions
are added to Forth, and commands are carried out.

### Text

A text file goes in as it is, starting at a block you choose, and takes up as many blocks
as it needs. This one is used in the rest of the guide. Save it on your PC as
`greet.fth`:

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

A line that starts with `:` defines a new word, up to the `;`. `STARS` takes a number and
prints that many stars. `GREET` prints a message, then ten stars. The last line runs
`GREET`, so you can see that loading worked.

If the file starts at block 0 of the current volume:

```forth
0 LISTT         \ show it, with line numbers; any key stops
0 LOADT         \ compile it
HELLO FROM A TEXT FILE
**********
```

Lines can be up to 255 characters long, and can end the way Linux, macOS, Windows or CP/M
ends them.

You don't have to say where the text ends. Loading stops at a zero byte (NUL), at a Ctrl-Z
(which marks the end of a text file in CP/M), or at the end of the volume, whichever comes
first. The tools described below put a NUL there for you.

### Classic blocks

Here one block holds 16 rows of 64 characters, filled up with spaces, with no line
endings. This is block 1 of some disk:

```
row 0   ( my first block ) DECIMAL
row 1   : SQUARED ( n -- n*n )  DUP * ;
row 2   : CUBED ( n -- n*n*n )  DUP SQUARED * ;
row 3   3 CUBED .
row 4   (rows 4 to 15 are blank)
```

```forth
1 LIST          \ show block 1
1 LOAD          \ compile it: prints 27
50 55 THRU      \ compile blocks 50, 51, 52, 53, 54 and 55, in that order
```

A longer program simply continues in the next block. The block library is written this
way, and so is everything you make with the [block editor](#write-code-on-the-machine).

### Rules for both

- A comment in `( )`, and a string in quotes, must end on the line or row where it starts.
- A definition, from `:` to `;`, can span as many lines as you like.
- Source can contain `LOAD`, `LOADT` and `THRU`, to load other source. That can go four
  levels deep.
- The two layouts can share a volume, but you have to remember which blocks hold which.
  Using the wrong word does no harm; you just get an error:

```forth
0 LOAD          \ text, read as rows:   RS?  STOPPED IN BLOCK 0 ROW 1
1 LOADT         \ rows, read as text:   LINE TOO LONG  STOPPED IN BLOCK 1 LINE 1
```

## Getting files to the right place

There may be two SD cards in your machine, and they do different jobs:

- **The MiSTer's own card** is the one the MiSTer starts from. All the files you choose in
  the OSD are on it, in the folder `games/MrZ80`. The MiSTer's Linux calls that folder
  `/media/fat/games/MrZ80`.
- **The card in the I/O board's socket** is optional. It belongs to the MrZ80, as unit 2.
  The OSD and the MiSTer's Linux can't see it. It doesn't hold files either: Forth reads
  its blocks directly.

### Copying a file to the MiSTer's card

You need this whenever you make or change a file on the PC. There are two ways.

**Over the network.** This is the easier way, with the MiSTer running. **On your PC:**

```sh
scp my.img root@mister:/media/fat/games/MrZ80/
```

`scp` copies a file to another computer. Here `my.img` is the file, `root` is the user
name on the MiSTer, `mister` is the MiSTer's name on your network (its IP address works as
well), and the rest is the folder to put it in. To copy a file the other way, from the
MiSTer into the folder you are in, swap the two parts:

```sh
scp root@mister:/media/fat/games/MrZ80/my.img .
```

**With a card reader.** Switch the MiSTer off, move its card to your PC, and copy the file
into the card's `games/MrZ80` folder. Eject the card properly before you take it out.

### Which file goes where

| You want to use | Put on the MiSTer's card | Then, in the OSD |
|---|---|---|
| a Forth disk (unit 1) | a `.img` file made with `forthdisk.py` or `mkforthlib.py` | **SD card image** |
| a different RAM disk | a `.ram` file, up to 8 MB | **8MB Disk Image** |
| a source file for the SSP monitor | the text file itself | **SSP Source File** |

> **Don't change a disk image while the MrZ80 is using it.** First type `FLUSH` in Forth,
> so that everything you wrote is in the file. Copy the image to your PC, change it, and
> copy it back. Then pick it again in the OSD and type `1 MOUNT`, so that Forth reads the
> disk afresh.

### Writing to the card in the I/O board's socket

There are two ways to fill this card. You can copy blocks to it on the machine itself:
[Copy blocks to the SD card](#copy-blocks-to-the-sd-card). Or you can put it in a card
reader on a **Linux** PC, where `forthdisk.py` treats it like an image file:
[Prepare a card on a PC](#prepare-a-card-on-a-pc).

## Common jobs: CamelFORTH standalone

These examples assume you have started the `MrZ80-CamelFORTH` launcher and typed `INIT`.
The launcher mounts `forth.img`, an empty Forth disk with one slice, as unit 1.

### Load a text file from the PC

The file goes into a disk image, and the image goes to the MiSTer.

**1. On your PC**, put `greet.fth` into `forth.img`. Both have to be in the current
folder, together with `forthdisk.py`; you will find `forth.img` and `forthdisk.py` in the
distribution, in `games/MrZ80`. If you have already written something on the machine,
copy `forth.img` from the MiSTer first, because that copy is the one with your work in it.

```sh
python3 forthdisk.py put forth.img 0 0 greet.fth --text
```

| Part | Meaning |
|---|---|
| `put` | copy a file into the disk image |
| `forth.img` | the image to change |
| first `0` | the slice to put it in |
| second `0` | the block where it starts |
| `greet.fth` | the file to copy |
| `--text` | it is a text file: check the line lengths, and mark where the text ends |

It prints the blocks it used, here `blocks 0-0`. A second file can start at the next free
block, 1. **It doesn't warn you when it overwrites blocks**, so check the numbers.

**2. On your PC**, copy the image to the MiSTer:

```sh
scp forth.img root@mister:/media/fat/games/MrZ80/
```

**3. In the OSD**, choose **SD card image** and pick `forth.img`, or start the launcher
again.

**4. In Forth:**

```forth
1 MOUNT            \ read the disk again (only needed if you didn't restart)
0 1 VOLUME         \ go to slice 0 of unit 1, the image
0 LOADT            \ compile the text that starts at block 0
```

### Write code on the machine

The library has a full-screen editor for classic blocks. **In Forth:**

```forth
screen             \ load the editor (it takes a moment)
0 1 VOLUME         \ go to your disk
5 EDIT             \ edit block 5
```

The editor shows the 16 rows of the block. Type to write over what is there. It is an old
design that works with the Ctrl key: **the arrow keys and Backspace don't work in it.**

| Keys | What they do |
|---|---|
| Ctrl-P, Ctrl-N | up, down |
| Ctrl-B, Ctrl-F | left, right |
| Ctrl-A, Enter | start of the row, next row |
| Ctrl-D | delete the character under the cursor |
| Ctrl-G | switch between overwriting (`OVER`) and inserting (`INSERT`) |
| Ctrl-K, Ctrl-I | take a row out, put it back in at the cursor |
| Ctrl-T | clear the rest of the row |
| Ctrl-L, Ctrl-V | previous block, next block |
| Ctrl-R | throw away your changes and show the block as it was |
| Ctrl-E | leave the editor |

If you made changes, it asks whether to save them: press `S` to save or `D` to discard.
Saving on the way out with Ctrl-E writes the block to the disk. Then try it:

```forth
5 LIST             \ see how it looks
5 LOAD             \ compile it
```

Your work is on unit 1, in the file `forth.img`, and will be there after a power-off.
Unit 0, the RAM disk, will let you change its blocks too, but it is filled from
`forth.ram` again at the next start.

### Write a block without the editor

A program can fill a block itself. This writes two rows into block 3:

```forth
0 1 VOLUME
3 BUFFER 1024 BLANK UPDATE
S" : HI 42 . ;" 3 BLOCK SWAP CMOVE UPDATE
S" HI" 3 BLOCK 64 + SWAP CMOVE UPDATE
FLUSH
3 LOAD
```

Line by line:

1. Go to your disk.
2. `3 BUFFER` gives the address of a memory buffer for block 3. `1024 BLANK` fills its
   1024 bytes with spaces, so that unused rows are blank. `UPDATE` marks it as changed.
3. `S" : HI 42 . ;"` leaves two numbers on the stack: where that text is, and how long it
   is. `3 BLOCK` adds the address of the block, and `SWAP` puts the three in the order
   `CMOVE` expects, which is from, to, length. `CMOVE` copies the text to row 0.
4. The same for the text `HI`, but 64 bytes further on, which is row 1.
5. Write the block to the disk.
6. Compile it. Row 0 defines a word `HI` that prints 42, and row 1 runs it.

### Copy a block from the library to your disk

You may want your own copy of a library block, to change it. This defines a word that
copies one block from unit 0 to slice 0 of unit 1, and uses it:

```forth
: COPY-BLOCK ( from to -- )
  SWAP  0 0 VOLUME BLOCK
  SWAP  0 1 VOLUME BUFFER
  1024 CMOVE  UPDATE ;
27 100 COPY-BLOCK
FLUSH
```

- The first line names the new word, and says that it takes two block numbers.
- `SWAP` brings `from` to the top of the stack. `0 0 VOLUME BLOCK` goes to the RAM disk
  and reads that block, leaving its address in place of the number.
- The next `SWAP` brings `to` to the top. `0 1 VOLUME BUFFER` goes to your disk, and
  leaves the address of a buffer for that block.
- Now both addresses are on the stack. `1024 CMOVE` copies the bytes from the one to the
  other, and `UPDATE` marks the copy as changed.
- `27 100 COPY-BLOCK` copies library block 27 to block 100 on your disk, and `FLUSH`
  writes it.

You are now on your own disk, slice 0 of unit 1, because that was the last `VOLUME`.

### Copy blocks to the SD card

This copies blocks from the mounted image (unit 1) to the card in the I/O board's socket
(unit 2), keeping their numbers. The card must have been
[prepared](#preparing-a-disk) first.

```forth
: TO-CARD ( n -- )
  DUP   0 1 VOLUME BLOCK
  SWAP  0 2 VOLUME BUFFER
  1024 CMOVE  UPDATE ;
: COPY-TO-CARD ( first last -- )
  1+ SWAP DO  I TO-CARD  LOOP  FLUSH ;
0 11 COPY-TO-CARD
```

- `TO-CARD` copies one block. It works like `COPY-BLOCK` above, except that there is only
  one number, so `DUP` makes a second copy of it: one for reading, one for writing.
- `COPY-TO-CARD` does this for a range. `DO ... LOOP` repeats what is between them, and
  `I` is the number it has reached. `DO` stops *before* its upper limit, so `1+` adds one
  to include the last block. At the end it writes everything to the card.
- The last line copies blocks 0 to 11.

### Load your whole program with one word

Block 0 is a good place for a block that loads all the others. Suppose your program is in
the classic blocks 1 to 3, with a text file at block 10. Write this in block 0 with the
editor:

```forth
( my project: 0 LOAD )
1 3 THRU
10 LOADT
```

From then on, `0 LOAD` loads everything. The blocks it names are read from the volume it
is on itself, so it keeps working if you copy the whole slice somewhere else.

### Copy your work back to the PC

**1. In Forth**, make sure everything is in the image:

```forth
FLUSH
```

**2. On your PC**, fetch the image from the MiSTer:

```sh
scp root@mister:/media/fat/games/MrZ80/forth.img .
```

That copy is a complete backup. To take blocks out of it as a separate file:

```sh
python3 forthdisk.py get forth.img 0 5 1 block5.blk
```

| Part | Meaning |
|---|---|
| `get` | copy blocks out of a disk image |
| `forth.img` | the image to read |
| `0` | the slice |
| `5` | the first block |
| `1` | how many blocks |
| `block5.blk` | the file to write |

You get the blocks exactly as they are. A classic block is 1024 characters in one long
line, because there are no line endings in it. A text file has its end mark and some
padding after it.

### Where the tools come from

`screen`, `see`, `disasm`, `editor` and `perf` always load from the library on unit 0 and
leave you on the volume you were on. Other parts of the library are loaded by block
number, such as the benchmarks in block 27. To load those while you are on your own disk,
use `LIB-THRU ( first last -- )`, which works like `THRU` but always on the library:

```forth
27 27 LIB-THRU     \ the benchmarks, whichever volume you are on
```

[`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) lists what is in the library.

## Common jobs: CamelFORTH from RomWBW

Everything under [CamelFORTH standalone](#common-jobs-camelforth-standalone) works here
too, on units 1 and 2. These are the differences:

- You don't need `INIT`. The library is in the ROM, and has been loaded when `ok` appears.
- **Unit 0 is that library.** It is text and can't be changed. `0 LISTT` shows what is in
  it.
- **The RAM disk is unit 3**, not 0. In the examples, write `0 3 VOLUME` where they say
  `0 0 VOLUME`.
- Type `help` for a summary, instead of `3 LIST`.

### Use your Forth disk

The `MrZ80` launcher mounts a RomWBW disk, which has CP/M drives on it but no blocks for
Forth. Only one image can be mounted at a time, so you change over to your Forth disk.
You can do that while Forth is running.

**1. In the OSD**, choose **SD card image** and pick `forth.img`.

**2. In Forth:**

```forth
1 MOUNT            \ read the disk that is mounted now
0 1 VOLUME         \ go to slice 0 of it
.SLICES            \ see what it has
```

**3.** When you have finished, type `FLUSH`. Then mount the RomWBW image again in the OSD
before you type `bye` and go back to CP/M.

### Copy a block from the RAM disk to your disk

The word is the same as [before](#copy-a-block-from-the-library-to-your-disk), except that
it reads from unit 3:

```forth
: COPY-BLOCK ( from to -- )
  SWAP  0 3 VOLUME BLOCK
  SWAP  0 1 VOLUME BUFFER
  1024 CMOVE  UPDATE ;
27 100 COPY-BLOCK
FLUSH
```

## Common jobs: CamelFORTH under CP/M

Here Forth is an ordinary CP/M program and its blocks are in an ordinary CP/M file, the
**block file**. There is only unit 0, with one slice, so you never need `VOLUME`.

### Set it up

You need two files on a CP/M disk: the program, and a block file that begins with the
block library. You make the block file on your PC and copy both into the disk image.
`cpmcp` does the copying; it is part of `cpmtools`, and it needs the `diskdefs` file from
RomWBW in the current folder ([`USER.md`](../USER.md) §8.1).

**1. On your PC**, in a folder with `forth.ram`, `mkforthlib.py`, `camel80cpm.com` and
your source file, make the block file:

```sh
python3 mkforthlib.py -o work.blk --after forth.ram greet.fth
```

| Part | Meaning |
|---|---|
| `-o work.blk` | the file to make |
| `--after forth.ram` | start with a copy of the block library |
| `greet.fth` | your source file; you can name several |

It prints where it put everything:

```
\ BLOCK  FILE
\   257  greet.fth  a text file that both Forths accept
work.blk: index at block 256, last block 257
```

**2. On your PC**, make the file longer, to leave room for blocks you will write
yourself. Forth can't do that later. This makes it 1 MB, which is blocks 0 to 1023:

```sh
truncate -s 1M work.blk
```

**3. On your PC**, copy the program and the block file into the disk image. The program
needs a shorter name, because CP/M allows only eight letters before the dot:

```sh
cpmcp -f wbw_hd1k_0 hd_mrz80.img camel80cpm.com 0:camel80.com
cpmcp -f wbw_hd1k_0 hd_mrz80.img work.blk 0:work.blk
```

`-f wbw_hd1k_0` says what kind of disk it is: slice 0 of a RomWBW disk. `hd_mrz80.img` is
the image, and `0:` is CP/M's user area 0, the one you are in when CP/M starts. Use an
image of your own if you prefer; it must have a megabyte free.

**4. On your PC**, copy the image to the MiSTer, while it isn't in use there:

```sh
scp hd_mrz80.img root@mister:/media/fat/games/MrZ80/
```

### Use it

**In the OSD**, choose **SD card image** and pick that image. Start CP/M, and give the
disk a drive letter if it has none ([`USER.md`](../USER.md) §9.2 shows how, with
`ASSIGN`).

**At the CP/M prompt**, go to that drive and start Forth with the name of the block file.
Without a name it opens `FORTH.BLK`:

```
D>CAMEL80 WORK.BLK
```

**In Forth:**

```forth
INIT               \ load the library from the block file
256 LISTT          \ see the index that mkforthlib.py made
257 LOADT          \ compile greet.fth
```

Blocks 0 to 255 are the library, and the rest is yours. The
[block editor](#write-code-on-the-machine) works here as well. When you have finished:

```forth
FLUSH              \ write your changes; bye doesn't do that for you
bye                \ back to CP/M
```

### Good to know

- A block number past the end of the file gives `BLOCK OUTSIDE VOLUME`. CP/M 2.2 allows
  files of up to 8 MB.
- Forth can't open a `.FTH` file from the CP/M disk directly. Pack it into the block file
  on your PC, as above. To get such a file from the CP/M disk to your PC:

  ```sh
  cpmcp -f wbw_hd1k_0 hd_mrz80.img 0:myprog.fth myprog.fth
  ```

  It can go into the block file, or onto any other Forth disk, just as it is.

## Common jobs: the SSP monitor

The monitor reads your text file directly, with nothing to convert and no disk image to
make. The file can be up to 8 MB.

**1. On your PC**, copy it to the MiSTer:

```sh
scp greet.fth root@mister:/media/fat/games/MrZ80/
```

**2. In the OSD**, choose **SSP Source File** and pick it. The Z80 pauses for a moment and
carries on.

**3. In the monitor**, type:

```
F                  \ go from the monitor's commands to Forth
file-info          \ is it there?   SIZE 177 BLOCKS 1 GEN 1
0 listt            \ show it
0 loadt            \ compile it
mon                \ go back to the monitor's commands
```

Block numbers count from the start of the file, so an ordinary file always starts at
block 0.

- **It is read only.** To change something, edit the file on your PC, copy it again and
  pick it again. `GEN` in `file-info` goes up by one each time, so you can tell that the
  new one has arrived.
- **What you load is gone after a monitor reset.** Turn on **SSP Autoload** in the OSD to
  have the monitor load block 0 of the file by itself, each time you pick a file and after
  each reset.
- Classic blocks work too: `0 list`, `0 load`, `1 5 thru`. Autoload recognizes them.
- The monitor can't read Forth disks, and CamelFORTH can't read the monitor's file.

To have several tools at hand, pack them into a library, which is next.

## A library: many files in one

As there are no file names in Forth, a set of source files would leave you with a list of
block numbers to remember. `mkforthlib.py` keeps that list for you. **On your PC**, it
packs any number of text files into one, with an index at the front:

```sh
python3 mkforthlib.py -o tools.fth greet.fth dos.fth
```

`-o tools.fth` names the library to make, and the rest are the files to put in it. In
Forth, look at the index, and load the file you want by its number:

```forth
0 LISTT            \ read the index
 1 | \ BLOCK  FILE
 2 | \     1  greet.fth  a text file that both Forths accept
 3 | \     2  dos.fth
2 LOADT            \ compile dos.fth and nothing else
```

The words after a file's name come from its first line, if that is a comment. So start
each file with one, like `\ greet.fth -- what it does`. After a change, pack the files
again and look at the new index, since block numbers move when a file grows.

### Getting a library to each Forth

**The SSP monitor.** Copy `tools.fth` to the MiSTer and pick it with **SSP Source File**.
Then type `F`, `0 listt`, `2 loadt`.

**CamelFORTH, as a disk of its own.** Add `--image` to make a complete Forth disk instead
of a plain file:

```sh
python3 mkforthlib.py -o tools.img --image greet.fth dos.fth
```

Copy `tools.img` to the MiSTer and pick it with **SD card image**. In Forth, `1 MOUNT`,
`0 1 VOLUME`, `0 LISTT`. It takes the place of `forth.img`, because only one image can be
mounted. If `tools.img` already exists the script stops, as you may have written something
on it; add `--force` to replace it.

**CamelFORTH, on a slice of the disk you work on.** Then the library and your own blocks
are there together. You need a disk with a slice to spare, and the `forth.img` supplied
has only one, so make a new disk first:

```sh
python3 forthdisk.py create my.img --slices 4         # a new, empty disk
python3 forthdisk.py put my.img 1 0 tools.fth         # library to slice 1, block 0
python3 forthdisk.py label my.img 1 TOOLS             # name that slice
```

There is no `--text` this time, because the ends of the texts are already marked in a
library. In Forth, `1 1 VOLUME` and `0 LISTT`. When the library changes, only the `put` line has to
be repeated. Always put it at block 0, because the numbers in the index count from there,
and give it a slice of its own, because it overwrites what is there.

**CamelFORTH under CP/M.** Use `--after forth.ram`, as shown
[above](#set-it-up). The index is then at block 256.

**The RAM disk.** The same with a name that ends in `.ram`, which you then pick with **8MB
Disk Image**:

```sh
python3 mkforthlib.py -o work.ram --after forth.ram greet.fth dos.fth
```

In Forth, `256 LISTT`. From RomWBW, type `0 3 VOLUME` first.

### Load a set at once

With `--load`, the index loads files as well as listing them. Use it once for each file,
in the order you want them loaded:

```sh
python3 mkforthlib.py -o tools.fth --load greet.fth --load dos.fth greet.fth dos.fth
```

Now `0 LOADT` loads both, while `2 LOADT` still loads only the second. In the monitor,
with **SSP Autoload** on, picking the file is enough.

## Preparing a disk

`forth.img`, which comes with the distribution, is ready to use. You need this section to
make a larger disk, or to use an SD card in the I/O board's socket (unit 2).

### What is on a disk

The first sector of a disk holds the **partition table**, also called the MBR. It lists up
to four **partitions**, which are parts of the disk that belong to different systems.
Forth uses one partition and leaves the others alone, so Forth, CP/M and ordinary files
can share a card:

```
 sector 0     the partition table
              ├─ RomWBW partition   type 2E   CP/M drives
              ├─ FAT partition      type 0C   ordinary files
              └─ Forth partition    type 2F ──┐
                                              │
 the Forth partition:                         ▼
   first 1 MB     the number of slices, and their labels
   next 8 MB      slice 0      blocks 0-8191
   next 8 MB      slice 1      blocks 0-8191
   ...
```

So a disk with N slices needs 1 MB plus N times 8 MB.

### Make a new disk image

**On your PC:**

```sh
python3 forthdisk.py create big.img --slices 4
python3 forthdisk.py label big.img 0 WORK
python3 forthdisk.py list big.img
```

The first line makes `big.img` with four slices, the second names slice 0 `WORK`, and the
third shows the result. Copy the image to the MiSTer and pick it with **SD card image**.
`create` always starts with an empty disk, so give it a new name.

### Prepare a card on the machine

**In Forth**, with the card in the I/O board's socket, look at what is on it first:

```forth
2 .PARTS           \ show the partition table of unit 2
```

You get a line for each of the four entries: its number, its type, where it starts and how
long it is, in sectors of 512 bytes. This card has a RomWBW partition, a FAT partition and
two free entries:

```
0 2E 2048 1048576
1 C 1050624 786432
2 0 0 0
3 0 0 0
```

What to do next depends on what you see:

| You see | Do this |
|---|---|
| a table with a free entry, and unused space on the card | go on below |
| `NO MBR` | the card has no partition table. If you are sure there is nothing on it that you want to keep, type `2 NEWMBR` to write an empty one |
| one FAT partition that fills the card | there is no room for Forth yet. This is how new cards are sold. Delete or shrink that partition on a PC, with a program such as GParted or Windows Disk Management. **Deleting it erases what is on the card** |

Then add the Forth partition:

```forth
4 2 MKPART         \ a Forth partition with 4 slices, on unit 2
2 FORMAT           \ write an empty list of slices in it
0 2 VOLUME         \ ready: go to slice 0
```

`MKPART ( slices unit -- )` uses free space only and leaves the other partitions alone. It
says `NO ROOM` if the slices don't fit. To see how big the card is, type `SDSIZE .UD`; for
the mounted image it is `IMGSIZE .UD`. The answer is in sectors, and 2048 sectors are 1 MB.
If it is 0, the size isn't known and `MKPART` can't check it for you.

To name a slice, go to any slice of that disk and give the name and the slice's number:

```forth
0 2 VOLUME
S" MY-GAMES" 2 LABEL!      \ name slice 2; up to 16 characters
FLUSH
.SLICES
```

### Prepare a card on a PC

On **Linux**, `forthdisk.py` can work on a card in a card reader. Find out what the card is
called, for example with `lsblk`, before and after you put it in. **Take care: with the
wrong name you would change a different disk.** Here it is `/dev/sdX`:

```sh
sudo python3 forthdisk.py mkpart /dev/sdX --slices 4
sudo python3 forthdisk.py format /dev/sdX
sudo python3 forthdisk.py put /dev/sdX 0 0 greet.fth --text
```

These do the same as `MKPART` and `FORMAT` above, and then copy a file to slice 0, block
0. If the card has no partition table, start with
`sudo python3 forthdisk.py newmbr /dev/sdX`. Then move the card to the I/O board's socket.

### Add Forth to a RomWBW disk image

This is possible, and then you don't have to change images, but the file gets very large:
Forth's partition goes after the space RomWBW has reserved, so the 49 MB `hd1k_combo.img`
grows to nearly 1 GB. A separate `forth.img` is usually simpler. **On your PC:**

```sh
python3 forthdisk.py mkpart hd1k_combo.img --slices 2 --grow
python3 forthdisk.py format hd1k_combo.img
```

`--grow` allows the file to be made longer.

## One file for both Forths

`greet.fth` loads unchanged in CamelFORTH and in the SSP monitor. To write such a file:

- **Use capitals** for the standard words. CamelFORTH insists; Mecrisp doesn't mind.
- **Start with `DECIMAL` or `HEX`**, so that it doesn't matter which was in use.
- **Mind the size of a number.** It is 16 bits in CamelFORTH and 32 in Mecrisp. Use `CELLS`
  and `CELL+` instead of 2 or 4 when you calculate addresses.
- **`VARIABLE` differs.** Mecrisp wants a starting value (`0 VARIABLE X`), and CamelFORTH
  doesn't.

## When something goes wrong

An error stops the load. The message before `STOPPED IN` says what is wrong, and that line
says where. In text, `BLOCK 10 LINE 3` is line 3 of the text that *starts* at block 10,
and `10 LISTT` shows it. In classic blocks, `BLOCK 1 ROW 2` is what `1 LIST` shows as
row 2.

**Loading**

| Message | Meaning | What to do |
|------|------|------|
| a word and `?`, such as `loadt?` | CamelFORTH doesn't know that word | check the spelling, and capitals: `LOADT` |
| `VOLUME?`, `LOADT?`, `.UNITS?` | the library isn't loaded | `INIT` |
| `No library:` and a hint | `INIT` didn't find the library on unit 0 | standalone: pick `forth.ram` under **8MB Disk Image**. CP/M: name a block file that begins with the library |
| `FORTH.LIB is not on the ROM disk.` | the same, from RomWBW | use the `MRZ80_std.rom` of the distribution |
| `LINE TOO LONG` | a line of more than 255 characters, or a classic block read as text | shorten the line, or use `LOAD` |
| `RS?` or another cut-off word | text read as a classic block | use `LOADT` |
| `BLOCK OUTSIDE FILE`, `BLOCK OUTSIDE VOLUME` | there is no block with that number | check the number, and whether you are in `HEX`; `VOL.` shows where you are |
| `NO FILE` in `file-info` | the monitor has no source file | pick one with **SSP Source File** |

**Disks**

| Message | Meaning | What to do |
|------|------|------|
| `NO SUCH UNIT` | there is no unit with that number | `.UNITS` shows them. The slice comes first, then the unit |
| `NO SUCH VOLUME` | that unit has no slice with that number, or it couldn't be mounted | `.UNITS`; if the disk shows `0 SLICES`, type `1 MOUNT` or `2 MOUNT` to see why |
| `DISK READ FAILED` | no image is mounted, or no card is in the socket | mount the image, or check the card. A card you have just put in needs a moment |
| `BLOCK WRITE FAILED`, `DISK WRITE FAILED` | the disk didn't take the data: nothing mounted, a read-only file, the library in the RomWBW ROM, or a card that is failing | the changed block is still in memory, so solve the problem and `FLUSH` again. To give up the change instead, `EMPTY-BUFFERS` |
| `NO MBR` | the disk has no partition table | [Preparing a disk](#preparing-a-disk) |
| `GPT DISK` | the disk has a newer kind of partition table, which Forth can't use | use a disk with an MBR |
| `NO FORTH PARTITION` | the disk has partitions, but none for Forth. A RomWBW disk is like this | mount your Forth disk, or see [Preparing a disk](#preparing-a-disk) |
| `NOT FORMATTED` | `MKPART` was done, `FORMAT` wasn't | `1 FORMAT` or `2 FORMAT` |
| `NO ROOM` | not enough free space for that many slices | use fewer slices, or make room |
| `ALREADY FORMATTED` | `FORMAT` protects a disk that is in use | leave it, or use `REFORMAT`, which clears the labels |
| `HEADER AND MBR DISAGREE` | the partition's size was changed after it was formatted | copy out what you need, then `REFORMAT` |

## Reference: Forth words

`u` is a unit number, `s` a slice number and `n` a block number. *Disk* means units 1 and 2
of CamelFORTH, standalone or from RomWBW. [`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) lists
every word.

| Word | Takes and leaves | What it does | Where |
|------|---|---|---|
| `INIT` | `( -- )` | loads the block library | standalone, CP/M |
| `LOADT` `LISTT` | `( n -- )` | compiles, or shows, the text that starts at block n | all |
| `LOAD` `LIST` | `( n -- )` | compiles, or shows, classic block n | all |
| `THRU` | `( first last -- )` | compiles a range of classic blocks | all |
| `LIB-THRU` | `( first last -- )` | the same, always from the library | standalone, CP/M |
| `BLOCK` | `( n -- addr )` | reads block n and leaves its address | all |
| `BUFFER` | `( n -- addr )` | the same without reading it | CamelFORTH |
| `UPDATE` `FLUSH` `EMPTY-BUFFERS` | `( -- )` | marks a change, writes all changes, forgets them | CamelFORTH |
| `.UNITS` | `( -- )` | lists the units | CamelFORTH |
| `VOLUME` | `( s u -- )` | goes to slice s of unit u | CamelFORTH |
| `VOL.` | `( -- )` | shows where you are | CamelFORTH |
| `MOUNT` | `( u -- )` | writes any changes, then reads the disk's partition table and slices again | CamelFORTH |
| `.SLICES` | `( -- )` | lists the slices of the disk you are on | disks |
| `LABEL!` | `( addr len s -- )` | names slice s of the disk you are on; then `FLUSH` | disks |
| `GEN!` | `( ud s -- )` | sets slice s's `GEN` number, a double number such as `5 0`; then `FLUSH` | disks |
| `.PARTS` | `( u -- )` | shows the partition table | disks |
| `NEWMBR` | `( u -- )` | writes an empty partition table, if there is none | disks |
| `MKPART` | `( slices u -- )` | adds a Forth partition | disks |
| `FORMAT` `REFORMAT` | `( u -- )` | prepares that partition; `REFORMAT` even if that was done before | disks |
| `file-info` | `( -- )` | shows the size of the source file | SSP monitor |

## Reference: forthdisk.py

It works on Forth disks from your PC. `DISK` is an image file or, on Linux, a card in a
reader. `SLICE`, `BLOCK` and `COUNT` are numbers. It comes with the distribution, in
`games/MrZ80`.

| Command | What it does |
|---|---|
| `create IMG --slices N` | makes a new image, ready to use, with N slices |
| `list DISK` | shows the partition, the slices and their labels |
| `put DISK SLICE BLOCK FILE --text` | copies a text file in, starting at that block |
| `put DISK SLICE BLOCK FILE` | copies any other file in as it is, such as classic blocks or a library |
| `get DISK SLICE BLOCK COUNT OUT` | copies that many blocks out, to the file `OUT` |
| `label DISK SLICE TEXT` | names a slice |
| `gen DISK SLICE N` | sets a slice's `GEN` number |
| `copy SRC DST` | copies the whole Forth partition from one disk to another. `DST` must exist and have at least as many slices |
| `newmbr DISK` | writes an empty partition table, if there is none |
| `mkpart DISK --slices N` | adds a Forth partition; with `--grow`, an image file may get longer |
| `format DISK` | prepares that partition; with `--force`, even if that was done before |

## Reference: mkforthlib.py

It packs text files into a library: `python3 mkforthlib.py -o OUT [options] FILE...`

| Option | What it does |
|---|---|
| `-o OUT` | the file to make |
| `--image` | makes a complete Forth disk image, with the library at block 0 of slice 0 |
| `--force` | with `--image`: replaces `OUT` if it exists |
| `--after FILE` | puts a copy of `FILE`, normally `forth.ram`, before the library |
| `--load NAME` | loads that file when the index itself is loaded; can be repeated |

## Terms

| Term | Meaning |
|---|---|
| **block** | 1024 bytes of storage, known by its number |
| **block file** | the CP/M file that holds the blocks of CamelFORTH under CP/M |
| **block library** | the collection of words and tools that comes with CamelFORTH, in `forth.ram` |
| **disk image** | a file that holds everything a disk would |
| **label** | a name for a slice, for people to read |
| **load** | carry out source code as if it were typed in |
| **MBR**, **partition** | the table at the start of a disk, and the parts that it divides the disk into |
| **mount** | make a disk available. You *mount an image* in the OSD; Forth *mounts a unit* by reading what is on it |
| **OSD** | the MiSTer's on-screen display, its menu |
| **sector** | 512 bytes, half a block; the unit in which disks are measured |
| **slice** | 8 MB of a disk, with blocks 0 to 8191 |
| **unit** | a storage device, known by its number |
| **volume** | one slice of one unit; the current volume is where block numbers count |

## See also

- [`USER.md`](../USER.md) §9.3 (CamelFORTH) and §12.5 (the monitor's source files)
- [`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md): every word, and what is in the block library
- [`forth/storage/README.md`](../forth/storage/README.md): the exact disk layout and the
  source code, for programmers
