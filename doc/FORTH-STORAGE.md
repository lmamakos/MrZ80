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
  [Units, slices and volumes](#units-slices-and-volumes)
  ([all their words](#the-words-at-a-glance)) ·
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
| **Under CP/M** | type `CAMELF` at the CP/M prompt; it is on the MrZ80 utilities disk ([`USER.md`](../USER.md) §9.2), or [on a disk of your own](#common-jobs-camelforth-under-cpm) | `MrZ80 CP/M` | type `INIT` |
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

This section explains the three terms, and then goes through every word that works with
them. It is about CamelFORTH; the SSP monitor has none of this, as it reads one file that
you pick in the OSD.

### How they fit together

A block number alone doesn't say where a block is, because the machine has several storage
devices and each has a block 0. The full address of a block has three parts:

- The **unit** is the device: the RAM disk, the disk image, or the SD card.
- The **slice** is a part of that device, 8 MB long. A large device has many.
- The **block** is 1024 bytes in that slice. Every slice has blocks 0 to 8191.

```
 UNIT                SLICE              BLOCKS

 0  RAM DISK    ───  0            ───   0 to 8191

 1  CARD IMAGE  ─┬─  0  WORK      ───   0 to 8191
                 ├─  1  TOOLS     ───   0 to 8191   ◄─ the current volume here is
                 └─  2            ───   0 to 8191      slice 1 of unit 1

 2  SD CARD     ─┬─  0            ───   0 to 8191
                 └─  ...
```

You don't give all three each time. You choose a unit and a slice once, and from then on
only give block numbers. The slice you have chosen is the **current volume**. So a volume
isn't a fourth part of the address. The word just means "one slice of one unit", and
`VOLUME` is the word that chooses it.

Every word in this section follows from that. What a word acts on depends on the number you
give it:

| The word takes | It acts on | Example |
|---|---|---|
| a **block** number | that block of the current volume | `5 LIST` |
| a **slice** number | that slice of the unit that the current volume is on | `2 LABEL@` |
| a **unit** number | that unit, whatever the current volume is | `1 MOUNT` |
| a **slice** and a **unit** number | that slice of that unit | `1 1 VOLUME` |

Before Forth can use a disk, it has to **mount** it: read from the disk how many slices it
has and where they are. That happens by itself the first time you go to a disk. You only
have to do it yourself after changing the image or the card.

> **RomWBW also has slices of 8 MB, but they are not these.** RomWBW's slices hold CP/M
> drives and Forth's slices hold Forth blocks. They are in different parts of the disk,
> and both count from 0.

### The units

The unit numbers are fixed, but depend on how you started Forth:

| Unit | Standalone | From RomWBW | Under CP/M |
|:---:|---|---|---|
| **0** | `RAM DISK`, holding the block library | `ROM LIBRARY` (text, read only) | `BLOCK FILE` |
| **1** | `CARD IMAGE` | `CARD IMAGE` | `RAM DISK` |
| **2** | `SD CARD` | `SD CARD` | – |
| **3** | – | `RAM DISK` | – |

Those are the names that `.UNITS` prints. This is what each one is:

| Name | What it is | Slices | Are changes kept? |
|---|---|---|---|
| `RAM DISK` | 8 MB of the machine's memory. The OSD item **8MB Disk Image** fills it from a file, normally `forth.ram` | one, slice 0 | only until power-off |
| `CARD IMAGE` | one file on the MiSTer, such as `forth.img`, that acts as a disk. You choose it with the OSD item **SD card image** | as many as it was made with; the `forth.img` supplied has one | yes, in that file |
| `SD CARD` | a real card, in the socket on the I/O board. This is *not* the card the MiSTer itself starts from | as many as it was prepared with | yes |
| `ROM LIBRARY` | the tools built into the RomWBW ROM | one, slice 0 | it can't be changed |
| `BLOCK FILE` | an ordinary CP/M file, which you name when you start Forth. It has as many blocks as the file is long | one, slice 0 | yes, in that file |

This guide calls `CARD IMAGE` and `SD CARD` **disks**. Only they have a partition table,
labels and more than one slice.

> **The OSD names are easy to mix up.** "SD card image" is a *file* that plays the part of
> a card: unit 1. "8MB Disk Image" is what fills the RAM disk: unit 0 standalone, 3
> from RomWBW, or 1 under CP/M.

### The words at a glance

| You want to | Type | Works on |
|---|---|---|
| **[Look around](#looking-around)** | | |
| see all units | `.UNITS` | all |
| see where you are | `VOL.` | all |
| see the slices of the disk you are on | `.SLICES` | disks |
| **[Move](#choosing-the-current-volume)** | | |
| go to a slice of a unit | `slice unit VOLUME` | all |
| read a disk again after changing it | `unit MOUNT` | all |
| **[Use blocks](#using-blocks-on-the-current-volume)** | | |
| show, compile or change a block | `block LIST` and others | the current volume |
| **[Name slices](#naming-slices)** | | |
| set or get a slice's label | `S" NAME" slice LABEL!`, `slice LABEL@` | the disk you are on |
| set or get a slice's version number | `number 0 slice GEN!`, `slice GEN@` | the disk you are on |
| get the number of slices | `SLICES` | the unit you are on |
| **[Prepare a disk](#words-that-prepare-a-disk)** | | |
| see the partition table | `unit .PARTS` | disks |
| see how big a disk is | `IMGSIZE .UD`, `SDSIZE .UD` | unit 1, unit 2 |
| write an empty partition table | `unit NEWMBR` | disks |
| make room for slices | `slices unit MKPART` | disks |
| write an empty list of slices | `unit FORMAT`, `unit REFORMAT` | disks |

The examples below were made standalone, with an image of three slices as unit 1. The
`forth.img` supplied has only slice 0. To follow along, make this one **on your PC**, copy
it to the MiSTer, and pick it with **SD card image**:

```sh
python3 forthdisk.py create my.img --slices 3
python3 forthdisk.py label my.img 0 WORK
python3 forthdisk.py label my.img 1 TOOLS
```

### Looking around

These words only show something. They never change where you are.

#### `.UNITS` `( -- )`

Lists the units of the Forth you are in, with the number, the name and the size of each:

```forth
.UNITS
0 RAM DISK     8192 BLOCKS
1 CARD IMAGE   NOT MOUNTED
2 SD CARD      NOT MOUNTED
```

It reports what Forth knows already, and doesn't look at the disks:

| It says | Meaning |
|---|---|
| `8192 BLOCKS` | not a disk: one slice with that many blocks |
| `NOT MOUNTED` | a disk that Forth hasn't read yet. `VOLUME` or `MOUNT` will read it |
| `3 SLICES` | a mounted disk; you can go to slices 0 to 2 |
| `0 SLICES` | Forth tried to read the disk and found nothing it can use. `MOUNT` tries again, and says what is wrong |

#### `VOL.` `( -- )`

Shows the current volume. After a start it is slice 0 of unit 0:

```forth
VOL.
SLICE 0 UNIT 0
```

#### `.SLICES` `( -- )`

Lists the slices of the disk that the current volume is on, each with its number, its label
and its `GEN` number. It takes no unit number, so go to the disk first. Any slice of it will
do:

```forth
0 1 VOLUME
.SLICES
0 WORK             GEN 0
1 TOOLS            GEN 0
2                  GEN 0
```

On a unit that isn't a disk it says `VOLUME IS NOT ON A DISK: SEE VOLUME`.

### Choosing the current volume

#### `VOLUME` `( slice unit -- )`

Makes that slice of that unit the current volume. **The slice comes first, then the unit:**

```forth
1 1 VOLUME         \ go to slice 1 of unit 1
VOL.
SLICE 1 UNIT 1
0 0 VOLUME         \ go back to slice 0 of unit 0
```

- It mounts the disk if `.UNITS` says `NOT MOUNTED`.
- You can change volume at any time, even with changes that haven't been written. A changed
  block remembers where it belongs, and `FLUSH` writes it there.
- If it can't do what you ask, it prints a message and **you stay where you were**.
  `NO SUCH UNIT` means the second number is wrong. `NO SUCH VOLUME` means the unit has no
  such slice, or the disk couldn't be mounted.

#### `MOUNT` `( unit -- )`

Reads a disk's partition table and its number of slices, again if that was done before.
First it writes all changed blocks, as `FLUSH` does.

```forth
1 MOUNT
```

- You need it after you change the image or the card, and to try again when `.UNITS` says
  `0 SLICES`. Otherwise `VOLUME` does it for you.
- **It doesn't move you.** To use the disk, follow it with `VOLUME`.
- If all is well it prints nothing. Otherwise it says why:
  [When something goes wrong](#when-something-goes-wrong) explains the messages.

#### Changing the image or the card

> **Leave the disk before you change it.** Forth can't tell that you picked another image
> or put in another card. Until you type `MOUNT`, it goes on using the old disk's layout, and
> what you write can **damage the new disk**. That includes changes you made before: `MOUNT`
> itself writes them first, to the disk that is there now. So `FLUSH` *before* you change it.

The safe order, here for unit 1:

```forth
FLUSH              \ write your changes to the old disk
0 0 VOLUME         \ leave it
                   \ now pick the other image in the OSD
1 MOUNT            \ read the new disk
0 1 VOLUME         \ go to it
```

If `1 MOUNT` prints an error, Forth found no slices that it can use on the new disk. It then
refuses to read or write blocks there, with `NO SUCH VOLUME`, until a `MOUNT` succeeds.

### Using blocks on the current volume

These words take a block number, and always mean a block of the current volume. The same
number is a different block after `VOLUME`:

```forth
1 1 VOLUME
5 LIST             \ block 5 of slice 1 of unit 1
0 0 VOLUME
5 LIST             \ block 5 of slice 0 of unit 0
```

| Words | What they do | Explained in |
|---|---|---|
| `LIST` `LOAD` `THRU` | show or compile classic blocks | [Classic blocks](#classic-blocks) |
| `LISTT` `LOADT` | show or compile text | [Text](#text) |
| `EDIT` | edit a classic block | [Write code on the machine](#write-code-on-the-machine) |
| `BLOCK` `BUFFER` | get a block's bytes in memory | [Blocks](#blocks) |

A number that is too high gives `BLOCK OUTSIDE VOLUME`. Two groups of words are different:

- **`FLUSH` and `EMPTY-BUFFERS` act on every volume.** `FLUSH` writes all changed blocks,
  each to the volume it came from. You don't have to go back there first.
- **`screen`, `see` and the other tools, and `LIB-THRU`, always load from the library** on
  unit 0. Afterwards you are on the volume you were on before.

### Naming slices

Every slice of a disk has a label, for you to read, and a number called `GEN`, which you can
use to keep count of versions. Both are optional. Forth itself uses neither, so you can't go
to a slice by its label.

These words take a slice number and act on **the disk that the current volume is on**. It
needn't be the slice you are on. On a unit that isn't a disk, or with a number that is too
high, they say `NO SUCH SLICE`.

#### `LABEL!` `( addr len slice -- )`

Sets a label, of up to 16 characters. `S" ..."` supplies the text, which is the `addr len`
part:

```forth
0 1 VOLUME               \ any slice of unit 1
S" GAMES" 2 LABEL!       \ name slice 2
FLUSH                    \ write it to the disk
```

#### `GEN!` `( number 0 slice -- )`

Sets the `GEN` number. It is stored as a number of double size, so it is given in two parts.
The second part is 0 for any number up to 65535:

```forth
5 0 2 GEN!               \ set slice 2's number to 5
FLUSH
.SLICES
0 WORK             GEN 0
1 TOOLS            GEN 0
2 GAMES            GEN 5
```

#### `LABEL@` `( slice -- addr len )` and `GEN@` `( slice -- number 0 )`

Get them back, for use in a program. `TYPE` prints a text and `.UD` a number of double size:

```forth
2 LABEL@ TYPE
GAMES
2 GEN@ .UD
5
```

#### `SLICES` `( -- n )`

Leaves the number of slices of the unit that the current volume is on:

```forth
SLICES .
3
```

### Words that prepare a disk

You need these once for each new disk, to make a **partition** on it, which is the part of
the disk that Forth's slices are in. [Preparing a disk](#preparing-a-disk) shows the layout
and the whole job step by step. They take a unit number, and none of them moves you.

#### `.PARTS` `( unit -- )`

Shows the partition table, one line for each of its four entries: number, type, first sector
and length in sectors. A sector is 512 bytes, so 2048 sectors are 1 MB. It changes nothing.
This is the image from above:

```forth
1 .PARTS
0 2F 2048 51200
1 0 0 0
2 0 0 0
3 0 0 0
```

The type is `2F` for Forth, `2E` for RomWBW, `C` for a FAT partition and `0` for a free
entry. `NO MBR` means there is no partition table.

#### `IMGSIZE` `( -- ud )` and `SDSIZE` `( -- ud )`

Leave the size of the mounted image (unit 1) and of the SD card (unit 2), in sectors. Print
it with `.UD`; 0 means there is no disk, or that its size isn't known:

```forth
IMGSIZE .UD
53248
```

#### `NEWMBR` `( unit -- )`

Writes an empty partition table on a disk that has none. **If the disk does hold something,
it may no longer be readable afterwards**, so use it only on a disk that you know is empty. If
there is a table already it refuses, with `DISK HAS AN MBR`.

#### `MKPART` `( slices unit -- )`

Adds a Forth partition with room for that many slices. **The number of slices comes first,
then the unit.** `4 2 MKPART` makes four slices on unit 2, which takes 33 MB: 8 MB for each
and 1 MB for the list. It uses only free space, and leaves the other partitions alone.
Afterwards the unit is `NOT MOUNTED`, and needs `FORMAT` before you can use it.

It refuses if there isn't enough space (`NO ROOM`), if there is no partition table
(`NO MBR: SEE NEWMBR`), or if the disk has a Forth partition already
(`FORTH PARTITION EXISTS`). Forth can't make a partition larger.

#### `FORMAT` `( unit -- )` and `REFORMAT` `( unit -- )`

`FORMAT` writes an empty list of slices in the new partition, and mounts it. On a partition
that has a list it refuses, with `ALREADY FORMATTED`. `REFORMAT` replaces the list: the
labels and `GEN` numbers are lost, but the blocks stay as they are.

So a card with free space and a partition table takes three commands, plus one to go there:

```forth
2 .PARTS           \ look first
4 2 MKPART         \ four slices on unit 2
2 FORMAT           \ an empty list of slices
0 2 VOLUME         \ go to slice 0
```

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
> copy it back. Then follow [Changing the image or the card](#changing-the-image-or-the-card),
> so that Forth reads the disk afresh.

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
again. If Forth is running and you are on unit 1, type `0 0 VOLUME` first
([why](#changing-the-image-or-the-card)).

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

**2. In Forth**, from unit 0, where you are after a start:

```forth
1 MOUNT            \ read the disk that is mounted now
0 1 VOLUME         \ go to slice 0 of it
.SLICES            \ see what it has
```

**3.** When you have finished, type `FLUSH` and `0 0 VOLUME`, so that Forth can't write to
the RomWBW disk by mistake. Then mount the RomWBW image again in the OSD, before you type
`bye` and go back to CP/M.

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
block library. The program is on the MrZ80 utilities disk, `hd_mrz80.img`, in user area 5. You make
the block file on your PC and copy it into that image.
`cpmcp` does the copying; it is part of `cpmtools`, and it needs the `diskdefs` file from
RomWBW in the current folder ([`USER.md`](../USER.md) §8.1).

**1. On your PC**, in a folder with `forth.ram`, `mkforthlib.py`, `hd_mrz80.img` and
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

**3. On your PC**, copy the block file into the disk image, beside the program:

```sh
cpmcp -f wbw_hd1k_0 hd_mrz80.img work.blk 5:work.blk
```

`-f wbw_hd1k_0` says what kind of disk it is: slice 0 of a RomWBW disk. `hd_mrz80.img` is
the image, and `5:` is CP/M's user area 5, where `CAMELF.COM` is. The image must have a megabyte
free.

**4. On your PC**, copy the image to the MiSTer, while it isn't in use there:

```sh
scp hd_mrz80.img root@mister:/media/fat/games/MrZ80/
```

### Use it

**In the OSD**, choose **SD card image** and pick that image. Start CP/M, and give the
disk a drive letter if it has none ([`USER.md`](../USER.md) §9.2 shows how, with
`ASSIGN`).

**At the CP/M prompt**, go to that drive and to user area 5, and start Forth with the name of the
block file. Without a name it opens `FORTH.BLK`:

```
D>USER 5
D>CAMELF WORK.BLK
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

- The RAM disk is unit 1: `0 1 VOLUME` uses it, and `0 0 VOLUME` goes back to the block file.
- A block number past the end of the file gives `BLOCK OUTSIDE VOLUME`. CP/M 2.2 allows
  files of up to 8 MB.
- Forth can't open a `.FTH` file from the CP/M disk directly. Pack it into the block file
  on your PC, as above. To get such a file from the CP/M disk to your PC:

  ```sh
  cpmcp -f wbw_hd1k_0 hd_mrz80.img 5:myprog.fth myprog.fth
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

Copy `tools.img` to the MiSTer. In Forth, type `FLUSH` and `0 0 VOLUME`, and pick the image
with **SD card image**. Then type `1 MOUNT`, `0 1 VOLUME`, `0 LISTT`. It takes the place of
`forth.img`, because only one image can be mounted. If `tools.img` already exists the script
stops, as you may have written something on it; add `--force` to replace it.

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

`MKPART` says `NO ROOM` if the slices don't fit. `SDSIZE .UD` shows how big the card is, in
sectors; if it says 0, the size isn't known and `MKPART` can't check it for you. Each of
these words is described under [Words that prepare a disk](#words-that-prepare-a-disk), and
[Naming slices](#naming-slices) shows how to give the slices labels.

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
| `NO SUCH VOLUME` | that unit has no slice with that number, or it couldn't be mounted. A word that takes a block number says it when that is so of the current volume | `.UNITS`; if the disk shows `0 SLICES`, type `1 MOUNT` or `2 MOUNT` to see why |
| `NO SUCH SLICE` | a label or `GEN` word was given a slice that the current disk doesn't have, or you aren't on a disk | `VOL.`, then go to the disk with `VOLUME` |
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

These are the words for blocks and source; `n` is a block number. The words for units, slices
and volumes have a table of their own: [The words at a glance](#the-words-at-a-glance).
[`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) lists every word.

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
