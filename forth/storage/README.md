# Forth storage: blocks, the source loader and the Forth partition

One Forth source serves CamelFORTH (every platform) and the SSP's
Mecrisp-Quintus monitor:

| File | What |
|------|------|
| `loader.fth` | `LOAD`, `THRU`, `LIST`, and the text loaders `LOADT` and `LISTT`, which end at a NUL or a Ctrl-Z on every platform |
| `blocks.fth` | units, volumes, block buffers: `BLOCK`, `BUFFER`, `UPDATE`, `SAVE-BUFFERS`, `FLUSH`, `EMPTY-BUFFERS` |
| `disk.fth` | the Forth partition on an MBR disk: `MOUNT`, `VOLUME`, `MKPART`, `NEWMBR`, `FORMAT`, `REFORMAT`, slice labels, `.UNITS`, `.PARTS`, `.SLICES`, `VOL.` |
| `camel-port.fth` | CamelFORTH's port: the words the shared source needs, and `BLK-INIT` |
| `test/` | the test that runs the shared source in both Forths (below) |

This file is for people working on that source; the user's guide is
[`doc/FORTH-STORAGE.md`](../../doc/FORTH-STORAGE.md).

The SSP monitor takes only `loader.fth`, through its own port
`ssp/fw/apps/loader-port.fs`.

## Rules for the shared source

- **Uppercase.** CamelFORTH is case-sensitive, Mecrisp is not.
- **No words outside the port contract**: in particular no `VARIABLE`
  (Mecrisp's takes an initial value; use `VAR`), no `.R`, `WITHIN`,
  `PICK`, `?DO`, `[IF]`.
- **Doubles for sector numbers** on both Forths: a sector number is an
  unsigned double (`ud`), so 32-bit LBAs work on the 16-bit Z-80.
- **Blocks of the Camel build**: `../disasm/mkblocks.py` makes one
  block per `\ ====` section, so a section is at most 15 lines (the
  first line of the block is its title) of at most 64 columns. A
  parsing word and its argument (`."`, `(`, `S"`) stay on one line.
  `make -C forth/blocks` refuses a section that breaks these.
- Text before a file's first `\ ====` line is its header comment and
  is not copied into blocks.

## Port contract

A port defines, before the shared files:

| Word | Stack | Meaning |
|------|-------|---------|
| `VAR` | `( "name" -- )` | a variable that starts at zero |
| `BUFFER:` | `( u "name" -- )` | u bytes of RAM |
| `L@` `L!` | `( a -- ud )` `( ud a -- )` | 32-bit little-endian fetch and store |
| `D+` `D-` `DU<` `D=` `D0=` | standard | double-cell arithmetic (`D+` and `D-` are in the Camel kernel) |
| `DEVNAME` | `( unit -- addr u )` | the unit's name, for `.UNITS`; empty if it has none |
| `LD-ERROR` | `( -- )` | give up after a message (Camel: `ABORT`; Mecrisp: `quit`) |
| `LD-RUN` | `( i*x body stop outer -- j*x )` | run `body`; if it fails, run `stop` (it says where), then let the error go on |

and, between `blocks.fth` and `loader.fth`, the loader's source words:

| Word | Stack | Meaning |
|------|-------|---------|
| `LD-SOURCE` | `( -- x )` | the current source; a nested load keeps the one it started in |
| `LD-BLOCK` | `( n x -- addr )` | block n of source x |
| `LD-LIMIT` | `( x -- u )` | blocks in source x |

The port then registers its units with
`UNIT! ( read write size kind unit -- )`. `read` and `write` move one
512-byte sector, `( ud addr -- ior )`, with ior 0 for success. `size`
returns the device's size in sectors as a ud, or `0 0` if the device
cannot tell. `kind` is 1 for a fixed unit, which is one whole volume
(slice 0), or 2 for an MBR disk. On CamelFORTH the kernel's
`DEVICES ( -- addr n )` lists the platform's units, `DEVNAME` gives their
names, and `BLK-INIT` registers them.

## Units, volumes and blocks

A **volume** is what `BLOCK` reads: block n is sectors 2n and 2n+1 of
it. `s u VOLUME` selects slice s of unit u; slice `META` (-1) is the
metadata area of a disk unit. A fixed unit is a single volume, slice 0.
A disk unit must be `MOUNT`ed before its slices can be used. A block
buffer remembers its volume, so changing volume never returns another
volume's data, and `FLUSH` writes every updated buffer wherever it
belongs.

`MOUNT` does not change the current volume, which may be gone afterwards:
another disk without a Forth partition, or with fewer slices.
`VOL-BLOCKS` is then 0, and `BLOCK`, `BUFFER` and the loader (through
`LD-SOURCE`) give up with `NO SUCH VOLUME` rather than address a sector.
A disk that is exchanged without a `MOUNT` goes unnoticed.

`LOAD` and the other loaders read from the current volume; a nested
load stays in the volume it started in.

## Disk layout

One MBR partition of type 2Fh (47) holds the Forth data. RomWBW's own
partitions are 2Eh, so the two sit side by side on one card:

| Sectors from the partition start | What |
|------|------|
| 0 | header: `MRZFORTH`, version 1, flags, 2048 (reserved sectors), 16384 (sectors per slice), slice count, 1 (table start), 32 (entry size), CRC-16/CCITT of bytes 0-29 |
| 1 onward | slice table: per slice 32 bytes: 16-byte label, 32-bit generation number, 16-bit flags, spare |
| 0-2047 | the metadata area, volume `META` (1024 blocks) |
| 2048 + 16384 s | slice s: 8 MB, 8192 blocks |

All numbers are little-endian. The slice count is what the partition
holds, `(size - 2048) / 16384`, and `MOUNT` refuses a header that
disagrees with the MBR.

`n u MKPART` adds an n-slice partition, starting on a 1 MB boundary
after the existing partitions. A disk with no MBR at all must first be
given one with `u NEWMBR`; the two steps are separate so that a disk
in an unknown format is never overwritten by mistake. `u FORMAT`
writes the header and an empty slice table (`REFORMAT` does it over
an existing header). Between `MKPART` and `FORMAT` the unit is left
unmounted. `u .PARTS` shows the partition table.

`tools/forthdisk.py` does all of this from the host, on an image file
or a card in a reader, and copies files and blocks in and out.

## Testing

```sh
python3 forth/storage/test/check.py        # -v prints both transcripts
```

It builds a disk image with `tools/forthdisk.py` and runs
`test/scenario.fth` in CamelFORTH (`tools/z80sim.py`, with the image
on the 90h device and a blank file as the SD card) and in Mecrisp
(`tools/qforth.py`, through the test port `test/mecrisp-port.fs`, with
RAM disks in guest memory). The two transcripts must agree line for
line, and `forthdisk.py` must read back what the Z-80 wrote. CamelFORTH then
gets failing sectors, and an image without a Forth partition in place of the
one in use, which must stay unchanged. It needs
`make -C forth/blocks` and `make -C ssp/fw qemu`.

```sh
python3 forth/storage/test/init_check.py
```

tests the start in both standalone kernels and under CP/M: `INIT` with and without a
library, the tool loaders on another volume, `.UNITS`, and text that ends with a Ctrl-Z.
It needs `make -C forth`.

```sh
python3 forth/storage/test/lib_check.py
```

packs text files with `tools/mkforthlib.py` and loads them by the numbers in the
index in CamelFORTH (mounted image, RAM disk, CP/M block file) and through the
SSP's loader. It also needs `make -C forth`.
