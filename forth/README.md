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
| `camel80.bin`, `camelf.bin` | `plat-boot.azm` | bare metal at 0000h: serial console; RAM disk, image device (90h) and SD card (88h) |
| `camel80cpm.com` (`-D CPM`) | `plat-cpm.azm` | a CP/M 2.2 or 3 program: BIOS console; one block file, named on the command line or `FORTH.BLK` |

`make` builds all three.  Each platform's `DEVICES` table lists its
storage units, unit 0 being the one blocks 0 and 1 are loaded from.

Start-up is the same everywhere: `0 LOAD 1 LOAD` loads the bootstrap
words, then `blocks` loads the rest, including the block system
(`forth/storage`).


## Storage

The block system, the source loader and the disk words are shared with
the SSP's Mecrisp monitor; see `storage/README.md`.  They become blocks
64-98 of `forth.blk` (generated; do not edit `blocks/*-storage.fth`).


## Shared Z-80 disassembler

`DISASM` (blocks 30-49) is generated from `disasm/z80dis.fth`, the same source
the SSP monitor's `U` command uses. Do not edit the generated block files; see
`disasm/README.md`.


## Some notes, tools and snippets used for standalone environment

The FPGA core that implements the Z-80 system has an MMU (as
implemented in the `../Components/alancox/MMU.vhd` HDL) that allows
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

Previous bootstrap loading words
```

( *************** Bootstrapping ***************)
DECIMAL
: load-block ( blockaddr -- ) 
    16 0 DO DUP I 64 * +  64 2DUP
      CR I . 62 EMIT TYPE 
      EVALUATE LOOP DROP ;

HEX 
: LOAD open-file 8000 read-file 
  10 0 DO 8000 I 40 * + 40 2DUP CR BASE @ DECIMAL I . BASE ! 3E EMIT
  SPACE TYPE EVALUATE LOOP ;

: init-block-file 
  S" block number)"
   40 1 DO
    2DUP
     [CHAR] ( dmabuf C!
     BL    dmabuf 1+ C!
     I 0 <# # # #> 
   LOOP
;
```

