# Feature and Capability Requirements

This is the compact, actively-maintained requirements document. Detailed
historical debugging narrative (SDRAM bring-up soak tests, FSM deadlock
diagnosis, MMU widening steps, etc.) has been moved to `HISTORY.md` and is
not repeated here — consult it for *why* the current design looks the way
it does. This document describes *where things stand* and *what to do
next*.

See also:
- `HARDWARE.md` — the living I/O port map and memory-map reference. Keep it
  in sync with the code; don't duplicate its tables here.
- `HISTORY.md` — full narrative history through the 128 MB SDRAM bring-up,
  MMU widening to 256 MB, and the FORTH/front-panel work that followed.

## Background

The repository started as a port of Grant Searle's "MultiComp" project
(multiple 8-bit CPUs — Z-80, 6800, 6502, 6809 — on the MiSTer FPGA
platform). The goal of this project is to host the RomWBW Z-80/Z-180
software platform (CP/M 2.2, CP/M 3.0, and related 8-bit OSes) on MiSTer
hardware (Cyclone V + XSDS 128 MB SDRAM module). RomWBW now runs on the
machine, with its own HBIOS platform and drivers (`doc/ROMWBW_PORT.md`);
further changes to the port come with new features, as items below.

Only the Z-80 CPU core is in scope; the other CPU cores inherited from the
original MultiComp, and its built-in boot ROM, have been removed.

The project name has been changed from MultiComp to **MrZ80** to reflect
the shift from multiple microprocessor cores to a distinctly specific
Z80 core targeted to host the RomWBW software environment.  As such,
some file names have been changed to relfect that.

## Current architecture (summary)

- **MMU** (`Components/alancox/MMU.vhd`): 4 logical frames of 16 KB each,
  Z2-compatible mapping-register I/O window, plus a direct-access
  pointer/data port for physical memory access outside the 4 logical
  frames. Parameterized physical address width; currently instantiated
  with `physical_page_bits => 14` (28-bit / 256 MB physical space).
- **Physical memory map**: 128 MB SDRAM at the bottom of the physical
  space, with the 64 KB on-chip block RAM relocated to its own page
  (`block_ram_page`, physical `0x8000000`) just above it — no more
  shadowing between the two. Frame 0 resets to SDRAM page 0 when a `.BIN`
  has been loaded (`bin_loaded`), or to the block-RAM page for the
  block-RAM debug load. There is no built-in boot ROM: the CPU is held in
  reset until a `.BIN` boot image has been loaded. See `HARDWARE.md` for the exact address layout and reset
  mapping.
- **SDRAM controller + client FSM** (`MicrocomputerZ80CPM.vhd`): a 4-state
  FSM (`S_IDLE → S_REQ → S_DONE → S_GAP`) drives the CoCo3-derived
  `sdram2.sv` controller across a clock-domain crossing (`clk_sys` 50 MHz
  ↔ `clk_ram` 100 MHz). `S_GAP` and the read/write-strobe-keyed exit (as
  opposed to raw `MREQ`) were both added to work around, respectively, a
  back-to-back-request CDC deadlock and the Z-80 M1 opcode-fetch/refresh
  hazard. The FSM never releases the CPU wait on the `cpuClock` rising
  edge (phase guard), and the controller refreshes both SDRAM devices
  correctly; sustained access and execution from SDRAM now work (see
  `HISTORY.md`, "Session update — SDRAM reliability fixes"). Project timing constraints live in `MrZ80.sdc`.
- **Loadable boot ROM / RAM disk**: OSD-loaded `.BIN` (boots at physical/
  logical `0x0000`) and `.DSK` (8 MB RAM-disk images, default top-of-SDRAM)
  streamed in over the HPS `ioctl` download path.
- **CamelFORTH** (`forth/`): an interim Z-80 monitor/test harness (not part
  of RomWBW), booted via the `.BIN` loader (the legacy BASIC/CP/M
  ROM is no longer in the core). Includes RAM-disk I/O primitives and MMU debug words built on top of
  the direct-access port. The stock kernel (`camel80.bin`) uses the classic
  inline `NEXT` macro; `camelf.bin` uses the core's custom `NEXT` and
  return-stack instructions (`CUSTNEXT`/`CUSTRSP`).
- **Front-panel LED subsystem** (`Components/FRONTPANEL/`): WS2812/SK6812
  addressable-RGB blinkenlights display, driven by `FrontPanel_Subsystem.vhd`
  from one or more shift-register "capture chains" that snapshot CPU/bus
  signals. Currently wired into `MicrocomputerZ80CPM.vhd` and out to
  `USER_OUT[6]` on the MiSTer USER_IO connector.

## Active problems / requirements

Items 1–7 are closed. Their full text, under the same numbers, is in
`HISTORY.md`, "Requirements items 1–7 (closed 2026-12-20)"; older references to
`REQUIREMENTS.md` items 1–7 point there. Item 6's open licence point is now
part of item 11.

### 8. Future: MuxLink serial/GPIO expansion to an ESP32-S3 (design proposal 2026-11-16)

Repurpose the user port's RTS and CTS pins (`USER_IO[2]`/`[3]`) as a reliable,
multiplexed 1 Mbaud link to an ESP32-S3. The Z-80 gains four 6850 ACIA ports
(two ESP32 hardware UARTs, one TCP connection, one web console) and GPIO; the
ESP32 is managed, upgraded and used as a browser terminal over Wi-Fi.
Requirements R1–R12, protocol, FPGA and firmware design are in
`doc/MUXLINK_DESIGN.md`. Nothing is implemented.

### 9. Future: migrate `sys/` to the current MiSTer template (analysis 2026-12-13)

**Status.** Not started; scoped only. `sys/` is MiSTer-devel/Template_MiSTer
commit `539dbf1` (2024-12-09, "CMD24 ... fix"), synced in `4ef031e` (an exact
file-hash match), plus one local edit: `6fa7088` added the `MRZ80_SD_IGNORE_CD`
and `MRZ80_SD_FORCE` options to `sys/sys_top.v`. The template at analysis time
was `d6324f2` (2026-11-20): 33 commits touching `sys/`, 13 files, +713/-220
lines. Estimated effort: one or two sessions plus a hardware regression pass.

Upstream changes and their impact on MrZ80:

- **`emu` ports (required edit to `MrZ80.sv`).** `HPS_BUS` narrows from
  `[48:0]` to `[45:0]` (scanline/framebuffer status moved into `sys_top`); new
  ports `HDMI_BOB_DEINT` (output, tie to 0) and `LFB_FMT/BASE/WIDTH/HEIGHT/STRIDE`
  (inputs, unused). The port list now lives in `sys/emu_ports.vh`; replace the
  hand-written list in `MrZ80.sv` with `` `include "sys/emu_ports.vh" `` so
  later syncs need no port edits.
- **`hps_io.sv` ioctl handshake (main risk).** `ioctl_download` now rises after
  the start command, with the address already set, and the address
  bookkeeping is new (`7768007`, `3dcffc4`). New parameters (`F12KEYMOD`, `FFB`)
  and joystick ports default off; the instance compiles unchanged apart from
  the bus width. All five download paths in `MrZ80.sv` depend on the edges of
  `ioctl_download` and on `ioctl_addr`: .BIN, .DSK, SSP ROM mount, SSP source
  file (`ssp_filedl`), front-panel profiles. No simulation lane covers
  `hps_io`, so these need a hardware retest.
- **SD routing in `sys_top.v` (conflicts with the local edit).** `fa4c17a`: with
  no MCP23009, `SW[2]`=ON now forces "card present", which also stops card
  detect from gating `SD_MISO`. That covers most of `MRZ80_SD_IGNORE_CD`, but
  `SD_MISO` is still gated by `VGA_EN` and the pins still follow `av_dis`,
  which `MRZ80_SD_FORCE` overrides on the QMTech clone. Test stock upstream on
  that board with `SW[2]`=ON. If the socket works, drop both macros (from
  `MrZ80.qsf`, the `AGENTS.md` macro table and `HARDWARE.md`) and keep `sys/`
  pristine; otherwise re-apply the edit on the new code.
- **`ascal.vhd`.** Bob deinterlacing, 2304/2560-wide output modes, `o_state`
  reset at vsync (the gray-counter rework was reverted). This module holds the
  tightest path in the design: 0.572 ns `pll_hdmi` setup at slow -40 C as of
  2026-12-13. Recheck it in the multi-corner summary.
- **Transparent.** `audio_out.v` -> `.sv` with volume boost; registered analog
  audio outputs with `FAST_OUTPUT_REGISTER` (`sys_analog.tcl`); `SDRAM_DQ[0]`/`[1]`
  pin swap in `sys.tcl` (transparent to our own controller, but rerun
  `sdramstress`); Y/C and composite subcarrier rework; `arcade_video` buffering
  fix; `mcp23009` mode debounce; `osd.v` `OSD_HEADER` -> `MENU_CORE`; frame
  counter; `HDMI_TX_INT` to HPS; one SDC false path narrowed.

Work plan:

1. Sync `sys/` to the latest template, keeping the local `sys_top.v` change in
   view. `MrZ80.qsf` keeps sourcing `sys/sys.tcl`, `sys/sys_analog.tcl` and
   `sys/sys.qip`; their names are unchanged.
2. `MrZ80.sv`: adopt `emu_ports.vh` and tie off `HDMI_BOB_DEINT`.
3. Resolve SD routing as above.
4. Full build. Check the multi-corner timing summary, especially `pll_hdmi`
   and the cold-corner hold paths noted in `HISTORY.md`.
5. Hardware regression: every OSD load (.BIN, .DSK, SSP ROM, SSP source file,
   front-panel profiles), `sdcardtest.asm`, `sdramstress`, HDMI at the usual
   resolutions, analog video and audio, OSD.
6. Record the new template base commit in `HISTORY.md`; commit `build_id.v`
   with the change.

### 10. Future: persistent storage for the Forth environments (design agreed 2026-12-20)

**Status.** Work-plan steps 1-3 implemented 2026-12-20, tested in simulation
(`forth/storage/test/check.py`, the GHDL block-device testbenches) and on
hardware 2026-12-21: a 2-slice partition at 8 GB on the physical card (LBA3
read and write), blocks and labels written and read back, the `forth.img`
image on `$90`, and RomWBW still booting from the same card. The partition
type byte is `0x2F` (owner, 2026-12-20: next to RomWBW's `0x2E`). One choice
is left for the owner to confirm: the `$88` capacity question (below),
answered for now by trusting the requested size. Where the build differs from the design below, an
*As built* note says so.

**Goal.** Give the four Forth environments storage that survives a core reload,
and a common way to load source from it:

| Environment | Storage today | Storage to add |
|---|---|---|
| CamelFORTH, bare metal (`plat-boot.azm`) | RAM disk in SDRAM (FC2, volatile); its SD words are stubs | Forth partition on the S0 image (`$90`) or the physical card (`$88`) |
| CamelFORTH, RomWBW ROM application (not yet written) | — | HBIOS disk units, then the Forth partition (later; not an initial requirement) |
| CamelFORTH, CP/M (`plat-cpm.azm`) | CP/M block file | CP/M files only, initially |
| SSP Mecrisp monitor | FC7 source file in an SDRAM window (`ssp_filedl`, `loader.fs`) | new S1 image slot; physical card while the Z-80 is held in reset |

The secondary SD card is shared with RomWBW. Only RomWBW `hd1k` layouts (with an
MBR partition table) are supported; the older `hd512` layout is not.

#### 10.1 Layout on disk

- **Forth partition.** One MBR entry with a type byte of our own (to choose:
  unassigned, and not RomWBW's `0x2E` or a FAT type). The same layout is used on
  the physical card, the S0 image and the S1 image. The S1 image is a whole disk
  (MBR + partition), not a bare partition, so one discovery routine serves every
  device. *As built:* type `0x2F` (owner's choice, beside RomWBW's `0x2E`); it is one constant,
  `FPART` in `forth/storage/disk.fth` and `tools/forthdisk.py`.
- **Reserved area.** The first 1 MB of the partition holds metadata. With a
  1 MB-aligned partition, every slice then starts on a 1 MB boundary.
- **Slices.** After the reserved area, 8 MB slices (16384 sectors, 8192 Forth
  blocks), the same size as RomWBW's. Slice *s* starts at
  `partition start + 2048 + s * 16384` (sectors). Block 0 of every slice stays
  usable, so `0 LOAD` keeps working.
- **Metadata area** (1024 Forth blocks):

  | Metadata block | Contents |
  |---|---|
  | 0, first sector | header: magic, version, reserved-area size, slice size, slice count, flags, CRC |
  | 0, second sector, onward | slice table: one 32-byte entry per slice — 16-byte label, 32-bit generation number, flags, spare |
  | after the table, to 1023 | reserved for later use (e.g. a startup source file per unit) |

  All multi-byte fields are little-endian. 512 slices (a 4 GB partition) need
  16 KB of table.
- **Generation numbers** are reserved in the slice table now; the two-copy scheme
  that uses them is deferred. On the host side the MiSTer main program opens
  writable images with `O_SYNC`, so a block the core has written is on the card
  when the write completes.

#### 10.2 Forth block interface

Layered so that units and slices can be added later without changing the words
programs use. Layers 2–4 are one shared source for CamelFORTH and Mecrisp
(uppercase; written like `forth/disasm/z80dis.fth`, with a per-environment port);
only layer 1 differs per environment.

1. **Sector drivers**, `( lba addr -- ior )` for read and write, 512 bytes: RAM
   disk, `$88` card, `$90` image, SSP S1, SSP S2 (snapshot image, §10.6), SSP
   physical card; later HBIOS and CP/M file.
2. **Unit table**: unit number → driver, base LBA, size, filled by scanning the
   MBR for the Forth partition or fixed (RAM disk, CP/M file). Unit numbers are
   small integers per environment; they need not match across environments.
3. **Volume**: `VOLUME ( slice unit -- )` selects the current slice; `BLOCK n`
   counts from its start. Slice `META` (-1) is the 1 MB metadata area, so all
   block words — the editor, dumps, the loader — work on it. Block buffers record
   the volume as well as the block number (or are flushed when it changes).
4. **Blocks and loading**: `BLOCK BUFFER UPDATE FLUSH LOAD THRU`, the line loader
   (§10.3), and metadata words that read and write only through `BLOCK`:
   `SLICES`, `LABEL@`/`LABEL!`, `GEN@`/`GEN!`, `SFLAGS@`/`SFLAGS!` (names
   provisional).

Partition management, also in Forth (the host tool, §10.7, is the main way to
partition a card):

- **`MKPART ( nslices unit -- )`** creates the Forth partition's MBR entry. It
  checks the `55 AA` signature; refuses a GPT disk (`0xEE` entry), an existing
  Forth partition, a full table or too little free space; places
  1 MB + `nslices` × 8 MB in a 1 MB-aligned gap inside the device; and writes only
  that 16-byte entry (CHS fields set to the usual "use LBA" values), leaving the
  boot code, disk signature and other entries untouched. It never resizes
  another partition. Writing a new MBR on a disk with no signature needs an
  explicit force argument. *As built:* the force is a separate word,
  `NEWMBR ( unit -- )`, which writes an empty MBR only on a disk without the
  signature.
- **`FORMAT ( nslices unit -- )`** writes the header and an empty slice table; it
  does not clear the slices. It refuses a partition whose type byte is not ours,
  and, unless forced, one that already holds a valid header. The slice count
  comes from the MBR partition size; discovery reports a mismatch between header
  and MBR rather than guessing. *As built:* `FORMAT ( unit -- )`, since the count
  comes from the MBR; `REFORMAT ( unit -- )` is the forced form. The header CRC is
  CRC-16/CCITT over bytes 0-29.

Portability: LBAs and generation numbers are double cells on CamelFORTH (16-bit
cells) and single cells on Mecrisp. The shared source uses explicit field
accessors; Camel's `2@` puts the high cell first in memory and does not match
the little-endian field layout. Error results use standard `THROW` codes.
*As built:* doubles on both Forths (one source, and Mecrisp has the double
words); errors print a message and `ABORT` (Camel) or `quit` (Mecrisp), through
the port's `LD-ERROR`. The CamelFORTH platform code was regrouped into one file
per platform (`forth/plat-boot.azm`, `forth/plat-cpm.azm`), each with a
`DEVICES` table of its storage units.

#### 10.3 Line loader for CamelFORTH

Bring `ssp/fw/apps/loader.fs` to CamelFORTH: classic 16 × 64 blocks and delimited
text lines (CR/LF or LF) up to an end-of-file character (`^Z` in CP/M text
files), nested loads, and an error report naming the block and line. Make it the
shared source of §10.2 layer 4 over the port `ld-read`/`ld-size`/`ld-gen`/
`ld-flags`, with a check target that runs it in both `tools/z80sim.py` and
`tools/qforth.py`.

- CamelFORTH has `DEFER` but no `CATCH`/`THROW`, and `QUIT` cannot be redirected
  (`camel80h.azm`). The Mecrisp loader relies on `hook-quit` to report the error
  position and unwind nested loads. Add `CATCH`/`THROW` to the Camel kernel.
- Mecrisp's loader buffers 4 levels × 260 bytes (about 1 KB); check that this
  fits the bare-metal Camel memory map.
- Port differences to absorb: Mecrisp's `0 variable` and `buffer:` against
  Camel's `VARIABLE` (no initial value).

#### 10.4 SSP: S1 and S2 image slots and block device

- Raise `VDNUM` to 3 in the `hps_io` instance (a parameter; nothing under `sys/`
  changes). Slot 0 stays the Z-80's image (`$90`, RomWBW); slot 1 is SSP storage;
  slot 2 is the `.mrz` snapshot image (§10.6). Add `CONF_STR` entries such as
  `SC1,IMG,SSP Storage;` and `SC2,MRZ,SSP ROM Snapshot;` (`C` makes the main
  program remember the file, as on the `F` entries) and S1/S2 mount lines to
  `MrZ80.mgl`.
- A new SSP-side block device serving slots 1 and 2 (one unit each): a register
  block in the SSP map (in the regmap CSV) and a 512-byte buffer the RISC-V core
  addresses directly. Unlike today's `ld-read`, it needs no Z-80 park.
- An image may be mounted after the SSP firmware has started: the device reports
  a mount generation per slot, like `SSP_FILE_STAT` does for FC7 autoload.
- Simulation: a model of the `hps_io` block interface backed by a host file on the
  Verilator lane, so source and blocks load without feeding characters through
  the console.

#### 10.5 SSP: physical card

- Rule: the SSP uses the physical card only while it holds the Z-80 in reset
  through `ssp_z_reset_n`.
- `sd_controller` is reset by the board reset (`reset_sys | ~bin_loaded`,
  `MrZ80.sv:656`), not by the SSP's Z-80 reset. So the controller keeps working
  while the SSP holds the Z-80, but it is held in reset while no boot ROM is
  loaded, and an OSD reset kills a transfer in progress. Consider releasing it
  from the `~bin_loaded` term.
- Investigate a second, SSP-only port on the controller: a multiplexer on its
  register address, data in/out and read/write strobes, switched by "SSP holds
  the Z-80 in reset" (expected to cost tens of LEs). It avoids depending on
  bridge I/O requests while the T80 is in reset and one bridge request per byte.
  Give it the same registers as the §10.4 device so one SSP driver serves both.
  Check whether the controller's clock and the SSP register clock differ (if so,
  the crossing needs synchronisers).

#### 10.6 SSP: snapshot of the monitor ROM as an `.mrz` image

Capture the 128 KiB MROM (kernel plus the dictionary grown with
`compiletoflash`) as an image FC6 can load. It is taken from the monitor prompt,
never in the middle of a definition. Code and the initial values of variables
persist; the current values of variables do not. Because the kernel is part of
the image, a dictionary always travels with the kernel it was built against.

The firmware reads all of MROM already, so no new MROM port is needed. Two
destinations, both written through the §10.4 block device:

- **The FC6 file itself, mounted on slot 2.** The same `.mrz` file is named by
  FC6 and mounted as a disk image on S2 (an `MrZ80.mgl` entry for each, pointing
  at one file). An `.mrz` image is exactly 128 KiB (256 sectors), so the snapshot
  overwrites it in place; the next FC6 load, or the next launch through the MGL
  file, loads the new image. The firmware refuses a slot-2 image that is
  read-only or not exactly 128 KiB.
- **A slice the SSP can reach**, as 128 Forth blocks preceded by a one-block image
  header (magic, length, kernel hash, CRC). The slice copy is for handling on the
  host (extract, archive, turn into an FC6 file); it is never loaded back into
  MROM from the slice.

Mechanisms ruled out (checked against the Main_MiSTer source, `master` at
`61378e4`):

- `ioctl_upload_req`: the main program polls it only for arcade cores
  (`menu.cpp`, `MENU_SAVE_CHECK`: `is_arcade() && spi_uio_cmd(UIO_CHK_UPLOAD)`),
  so a computer core's request is ignored.
- The `S` letter on an `F` entry (`F[S][C][#]`, e.g. `FSC6`): after the load it
  creates `saves/MrZ80/<name>.sav` and mounts it on block slot 0, which would
  replace the RomWBW image at every FC6 load. It also never writes the loaded
  file itself.

This reverses part of D-32/D-35 and answers OQ-13: record it as a decision in
`doc/SSP_DESIGN.md` when implemented.

#### 10.7 Hardware and host changes

- **LBA3** in `sd_controller` and `hps_blockdev`: write-only at register offset 5
  (the write side is free in both; reads there stay `dbg_state` and `SIZE0`),
  cleared on reset and left at zero unless written, so existing drivers are
  unaffected. This lifts the 8 GB (24-bit LBA) limit. `hps_blockdev`'s 24-bit size
  report stays: host image files will not exceed 8 GB.
- **RomWBW driver** (`~/RomWBW/Source/HBIOS/mrz80sd.asm`, to do): write
  LBA3 on every I/O instead of relying on reset to clear it. Today the driver
  writes only LBA0-2 and gives the SPI card a fixed 24-bit capacity
  (16777215 blocks), so RomWBW addresses only the card's low 8 GB. That is
  safe only because a core reset or ROM load clears LBA3 after Forth has set
  it; a program that switched from Forth to RomWBW without a reset would
  read and write 8 GB higher. Writing the top byte of the 32-bit HBIOS LBA
  (zero for every existing disk) fixes this, and is the first step towards
  RomWBW reaching the Forth partition (the RomWBW ROM application) on a card
  larger than 8 GB, which also needs a real capacity. The file is CRLF.
- **Host tool**: create an S1 image; partition a card or image; format;
  list/label slices; put and get blocks, text files and `.mrz` images; copy a
  partition between an image and a card. Add it and an empty S1 image to the
  `make dist` layout and `doc/BUILDING.md`.

Card capacity: both `sd_controller` and `hps_blockdev` return the device's size in
blocks for control command `$02` (`HARDWARE.md`, "Storage"), so `MKPART` checks that
the partition fits on `$88` as it does on `$90`.

Work plan (step 1 is independent; 3 and 4 build on 2; 5 on 4):

1. Line loader and `CATCH`/`THROW` for CamelFORTH.
2. Block interface (units, slices, `META`), MBR discovery, `MKPART`, `FORMAT`;
   RAM disk and CP/M units.
3. LBA3, CamelFORTH on the Forth partition via `$90`/`$88`, and the host tool.
4. S1 and S2 slots, SSP block device and its simulation model; MROM snapshot to
   the slot-2 image and to a slice.
5. SSP-only port on the physical card.

When user-visible behaviour lands, update `USER.md` and the reference documents
(`HARDWARE.md` for ports and registers, `doc/ARCHITECTURE.md` and
`doc/architecture/block.dot` for the new block device).

### 11. Future: replace the Grant Searle files before distributing a bitstream (low priority, recorded 2026-12-20)

**Status.** Not started; a prerequisite only if the FPGA bitstream is ever
distributed. Today it is not: `.gitignore` excludes `output_files/` and `dist/`,
and the `.rbf` goes only to the owner's own MiSTer. GPL-3.0 conditions apply to
conveying a work, not to building and running it privately (§2).

**Why.** The bitstream combines GPL code — GPL-3.0-or-later (`sdram2.sv`, the
YM2149 core `BHG_jt49.v`, `sys/scandoubler.v`) and GPL-2.0-or-later (`MrZ80.sv`,
most of `sys/`) — with four files under Grant Searle's terms ("must never charge
for it", "ask permission before republishing"). Those are further restrictions,
which GPL-3.0 does not allow (§7, §10), and Grant Searle has died, so permission
cannot be asked. The rest is compatible: T80 (BSD-style), PicoRV32 (ISC),
FemtoRV32 (BSD-3), the project's own code; Intel/Altera generated IP is the usual
MiSTer practice.

**Files to replace** (and their `sim/` copies, `*_sim.vhd`):

| File | Lines | Notes |
|---|---|---|
| `Components/SDCARD/sd_controller.vhd` | 667 | Also built on Steven J. Merrifield's design (licence unknown). Do it with item 10's LBA3 change, sharing register logic with `hps_blockdev`. |
| `Components/UART/bufferedUART.vhd` | 317 | 6850 ACIA with input buffer and RTS/CTS; keep the master-reset, status and interrupt behaviour RomWBW's ACIA driver relies on. |
| ~~`Components/TERMINAL/SBCTextDisplayRGB.vhd`~~ | | Video terminal: replaced by `Components/VT220/`, written from `doc/TERMINAL_DESIGN.md`. |
| `MicrocomputerZ80CPM.vhd` | 1807 | Mostly rewritten already. Restructure into new modules (I/O decode, interrupts, memory client, SSP seam) until no Searle-derived code remains. |

**Method.** Write each replacement from the behaviour documented in `HARDWARE.md`
and the existing tests, without working from the old source. Acceptance: the
existing lanes (`make -C sim terminal`, `make -C sim vdu`, the SD and ACIA tests,
`testing/sdcardtest.asm`) and a hardware regression with RomWBW.

**When it is done:** add the GPL-3.0 text at the root, state in the README
"License" section that the work is GPL-3.0-or-later with a table of third-party
file licences, add SPDX headers to the project's own files, and keep a history
note crediting Grant Searle's MultiComp. Also unrelated to the bitstream: the
unbuilt `ROMS/Z80/` (Microsoft/NASCOM BASIC, "non commercial use only") and
`Z80 CPM and bootloader (basmon)/` are candidates for removal from the public
repository.

### 12. Custom ENTER and DOVAR instructions for CamelFORTH (implemented 2026-12-21)

**Encodings moved.** `F_ENTER` is now `ED 90` and `F_DOVAR` is `ED 91`.
They were `ED 93` and `ED 94`, as the design below still says; `ED 93` is the
Z180's `OTIMR`, which tools may recognise. Operation and timing are unchanged.

**Status.** Work plan steps 1-3 done. On the board, `LB-ALL` on the new
`camelf` gives 289.6 / 222.2 / 43.4 / 28.8 ms per generation, 12-13 % less
than the previous `camelf` there (332.9 / 255.6 / 49.2 / 32.7) and about 1 %
under the emulator's figures; `INIT blocks` is about 3 % faster. `F_ENTER`/`F_DOVAR` are in T80 and pass their own GHDL
test (`sim/run_fcode.sh`: register, stack, flag and `EXX` effects, a small
threaded program, exact cycle counts, random wait states) and the existing
T80 lanes (`run_ixstack`, `run_ixmin`, `run_cpuregs`, `run_regwrite`,
`run_cycle_golden`). `camelf.bin` is built with the new define `CUSTCF`;
`camel80.bin` and `camel80cpm.com` are byte-identical to before. On the T80
under GHDL (`sim/run_forth.sh`, variant `nextrspcf`) the new `camelf` boots,
passes its CPU check and gives the stock transcript, and `tools/z80sim.py`
matches its clock counts within 1 clock on all 12 lines. The full Quartus
build meets timing at every corner (worst slack +0.098 ns, a `pll_hdmi` hold
path). In the emulator the Life benchmark check, the LIFE! game check and the storage check
pass on `camelf` as well as on the stock kernel, SEE shows the same output on
both, and Life takes 292.6 / 224.5 / 43.8 / 29.3 ms per generation, as the
analysis below predicted. The same workloads on the built kernels (`camelf`
before and after `CUSTCF`, current blocks): Life 11.9-13.2 % faster, recursive
FIB 8.3 %, `DISASM` 7.2 %, the sieve 6.1 % (no DOCON), `I .` loop 4.8 %,
compiling blocks 30-49 2.9 %, block 27 `outer` 0 %.

**Why.** Every colon definition starts with `CALL docolon`, and every
VARIABLE or CREATEd word with `CALL dovar`. The CALL pushes the return address
to the hardware stack only for the next instruction to pop it again, as the
parameter field address. In `camelf` (`CUSTNEXT` + `CUSTRSP`):

| Code field action | Today | Cycles | Memory cycles |
|---|---|---:|---:|
| ENTER | `CALL docolon` 17, `ED D5` 14, `POP DE` 10, `ED 92` 14 | 55 T | 16 |
| DOVAR | `CALL dovar` 17, `POP HL` 10, `PUSH BC` 11, `LD B,H` 4, `LD C,L` 4, `ED 92` 14 | 60 T | 14 |

**The instructions.** Two new `ED`-page opcodes; `ED 93` and `ED 94` are
currently in T80's undefined-NOP list (`T80_MCode.vhd`, the `ISet = "10"`
`others` case). Each sits in the code field as a 3-byte `ED xx 00`. The pad
byte keeps every code field 3 bytes, so `>BODY` (`3 +`), `,CF`, `!COLON`'s
`-3 ALLOT`, `DOES>` and `IS` are unchanged. It costs no cycles: it is never
fetched, only skipped by an `Inc_PC` in a write cycle, whose address comes
from IX or SP (T80 applies `Inc_PC` at T2 of any M-cycle). A 2-byte form
would save one byte per colon definition (about 460 bytes in a typical
session) at no speed gain, and would make colon code fields a different size
from every other kind; rejected.

| Mnemonic | Encoding | Operation | T | M-cycles after the prefix |
|---|---|---|---:|---|
| `F_ENTER` | `ED 93 00` | `(IX-1) <- D`, `(IX-2) <- E`, `IX <- IX-2`; `DE <- PC` (the parameter field); then as `F_NEXT` | 20 | fetch `93`; write D; write E; read 2 (thread) |
| `F_DOVAR` | `ED 94 00` | `(SP-1) <- B`, `(SP-2) <- C`, `SP <- SP-2`; `BC <- PC` (the parameter field); then as `F_NEXT` | 21 | fetch `94` (5 T, SP-1); write B; write C; read 2 (thread) |

**T80 changes.** Built from microcode that already exists:

- The push half: `F_ENTER` copies `PUSHIX DE` (`aIX`, `IncDec_IX`);
  `F_DOVAR` copies `PUSH qq` (`aSP`, `IncDec_16 = "1111"`, 5-T first cycle).
  The pad is skipped by `Inc_PC` in the first write cycle.
- The NEXT half: the last two cycles are `ED 92`'s M2/M3 unchanged
  (`aDE`, `LDZ`/`LDW`, `IncDec_16 = "0101"`, `Jump`).
- **One new datapath leg**, the only change outside `T80_MCode.vhd`: a
  control signal that writes PC into a register pair (DE for ENTER, BC for
  DOVAR) in one step, built like `IncDec_IX`: force `RegAddrA` to the pair,
  assert `RegWEH`/`RegWEL`, drive `RegDIH`/`RegDIL` from PC. T80 today writes a
  pair in one step only from `EX DE,HL` or the 16-bit inc/dec unit, and the
  8-bit route (`ExchangeRp` with `BusB` = PC) would take two cycles and clash
  with `BusB`, which the push needs. The write must land after the pad is
  skipped and before the NEXT half's first DE/address use; check this timing
  in the GHDL lane.
- Both fit 5 M-cycles after the prefix, like the longest stock instructions.

**DOCON was considered and rejected.** A fused `ED 95` (push BC, BC <- the
constant, NEXT) would be 27 T against 72 T, but needs 7 M-cycles. T80 reserves
M-cycles 6 and 7 for `(IX+d)`: at M-cycle 7 the sequencer always returns to
`Pre_XY_F_M + 1`, and M-cycle 6 forces the address register to IX and
overwrites WZ with `RegBusC + DI_Reg`. Changing that logic, which every
DD/FD-prefixed instruction relies on, is not worth DOCON's measured gain of
under 1% on every workload. If constants ever matter, CONSTANT could compile
inline `PUSH BC` / `LD BC,nn` / `ED 92` (about 35 T) with no hardware change,
at the cost of the value not being at `>BODY`.

**Simulation results.** Scratch kernels (not committed) built from
`forth/*.azm` with `CUSTNEXT` and `CUSTRSP`: one with `ED 93 00` in every
colon code field (`head`/`immed` macros, the three hand-written headers,
`!COLON`), one also with `!CF` as a code word that lays down `ED 93/94/95 00`
for docolon, dovar and docon (so VARIABLE, CREATE and CONSTANT get them at
run time). They ran in `tools/z80sim.py` with a scratch extension of
`CustomOps` that executes the new opcodes at the cycle counts above, including
in words compiled at run time and in words reached by `EXECUTE` (`JP (HL)`).
Times are from the kernel's own `US@`, so prompt idling is excluded. FIB and
the sieve gave correct results on every kernel. The figures match the cycle
model exactly (FIB: 35,659 ENTERs x 35 T = 124.8 ms predicted, 124.0 ms
measured; sieve: 69,564 DOVARs x 39 T + 7,878 DOCONs x 45 T = 306.7 ms both).

| Workload | camel80 | camelf | + ENTER | + ENTER + DOVAR/DOCON | ENTER gain | DOVAR/DOCON gain | vs camel80 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Life DZ soup (ms/gen) | 543.9 | 337.1 | 323.8 | 292.6 | 4.0% | 9.3% | 46% |
| Life DZ R-pentomino | 424.6 | 258.6 | 247.4 | 224.5 | 4.4% | 8.8% | 47% |
| Life FP soup | 77.7 | 49.9 | 48.4 | 43.3 | 2.9% | 10.2% | 44% |
| Life FP R-pentomino | 53.9 | 33.2 | 31.8 | 29.2 | 4.4% | 7.7% | 46% |
| BYTE sieve, 8190 flags x 3 (ms) | 5730 | 4454 | 4454 | 4148 | 0.0% | 6.9% | 28% |
| `0 400 DISASM`, fixed input (ms) | 1097 | 662 | 612 | 601 | 7.7% | 1.7% | 45% |
| Compile blocks 30-49 (s) | 10.68 | 8.88 | 8.66 | 8.60 | 2.4% | 0.7% | 20% |
| `400 0 DO I . LOOP` (ms) | 1040 | 768 | 731 | 729 | 4.8% | 0.2% | 30% |
| Recursive `21 FIB` (ms) | 2550 | 1502 | 1378 | 1378 | 8.3% | 0.0% | 46% |
| Block 27 `outer` (ms) | 875 | 601 | 601 | 601 | 0.0% | 0.0% | 31% |

Gains are percentages of the `camelf` time. DOCON is at most 0.8% (sieve) and
about 0.3% on Life of the DOVAR/DOCON column; the rest is DOVAR. ENTER helps
factored code (colon definitions are 11-15% of NEXT dispatches in it); DOVAR
helps code working on VARIABLE/CREATE data (10-12% of dispatches in Life and
the sieve). Loops of primitives gain nothing from either.

**Kernel and tool changes.**

- `forth/camel80.azm`: a new build define, `CUSTCF` (with `CUSTNEXT`/`CUSTRSP`), under
  which the `head`/`immed` macros (through a `codefld` macro) emit `DB 0EDh,93h,0` for `docolon` and
  `DB 0EDh,94h,0` for `dovar`/`docreate`; the hand-written headers of `'`,
  `[']` and `:` likewise. Extend the startup CPU check to both opcodes.
- `forth/camel80d.azm`: `!CF` lays down `ED 93 00` / `ED 94 00` for docolon /
  dovar and `CALL adrs` otherwise (a code word is simplest), so `!COLON`,
  CREATE and VARIABLE need no change of their own. DEFER and `DOES>` re-point
  a CREATEd code field with a 3-byte `CALL` as now.
- `forth/Makefile`: a kernel built with the new define (or fold it into
  `camelf`).
- SEE (blocks 21-23): `CALL?`, `>ACT`, `DOCOL`, `DOCREA` and `ACT?` recognise
  the new code fields.
- `forth/disasm/z80dis.fth`: name `ED 93` and `ED 94` (then
  `make -C forth/disasm check`, rebuild the Camel blocks and the SSP ROM).
- `tools/z80sim.py` `CustomOps`: execute both opcodes. Its breakpoints cover
  only the loaded image, and every colon definition compiled at run time
  contains `ED 93`, so it also has to catch them after `ED 92` and `JP (HL)`
  (the scratch extension does this) or by another trap.
- `HARDWARE.md` "Custom CPU instructions" table, `doc/custom-forth-instructions.md`.

**Work plan.**

1. T80: the PC-to-pair write leg, `F_ENTER`, `F_DOVAR`; remove `ED 93`/`ED 94`
   from the undefined-NOP list. Run `sim/run_forth.sh` and the existing
   custom-instruction checks; add a GHDL test that checks both opcodes'
   register, stack and cycle effects.
2. Kernel, SEE, disassembler and `z80sim`; check that the Life benchmark
   (`bench/life/forth/lifebench_check.py`), the LIFE! game check
   (`forth/life/life_check.py`) and the storage check (`forth/storage/test/check.py`) still pass.
3. Full build, `build_id.v` committed with it; run the Life benchmark on the
   board and compare with the table above.

### 13. Future: a HELP facility in CamelFORTH (recorded 2026-12-21)

**Status.** An idea to plan; nothing designed or implemented.

**Goal.** From the CamelFORTH prompt, `HELP` shows plain-text reference
material a screen or two at a time: the MrZ80 platform (ports, devices, OSD
loads, the storage units) as well as the Forth environment (the kernel and
block words, the loadable packages, the editors). It should work on a machine
with only the RAM disk, and not need a host or the SSP.

**Questions for the plan.**

- **Where the text lives.** Candidates: a range of blocks on the RAM disk
  (`forth.ram`, always present on the bare-metal machine, but rebuilt by
  `make` and lost on reload unless saved); the `META` area of a Forth
  partition (1 MB, of which the header and slice table use only the first few
  sectors; persistent, but only on a machine with a formatted disk); or a
  slice of its own on `forth.img`. Possibly more than one, searched in order.
  The CP/M build would read it from a file.
- **Format.** LF-delimited text ending at a NUL, as `LOADT`/`LISTT` already
  read, so it can be written with an ordinary editor and copied in with
  `tools/forthdisk.py put --text`; topics marked by a heading line that
  `HELP name` can find.
- **Viewer.** Page by the terminal's height, with a key to go on or quit;
  reuse the loader's line reader rather than add a second one. `HELP` alone
  lists the topics.
- **Source and build.** One Markdown-ish source in the repository, perhaps
  generated in part from `doc/FORTH-GLOSSARY.md` and `USER.md` so the help
  does not drift from the documents; a `make` step that places it on the
  RAM disk image and in the empty `forth.img`.
- **Size.** The kernel word should be small; the viewer could itself be
  loaded from blocks, like the editors.
- **The SSP monitor** could later show the same text through its own loader.

### 14. Future: a faster Z-80 (analysis 2026-12-23)

**Status.** The groundwork is done (`HISTORY.md`, "Groundwork for a faster
Z-80"). The speed option and the cache are not started.

**Findings.** About half of all T-states are memory cycles, and an SDRAM read
takes 180–200 ns, so a faster clock alone gains little. Simulation and a model
fed with bus traces of CamelFORTH and Life (small programs) gave, against 10 MHz:

| Change | Speed |
|---|---|
| 12.5 MHz | 1.02–1.06x |
| 16.7 MHz | 1.2–1.3x |
| 25 MHz | 1.4–1.55x |
| 25 MHz and an 8 KB cache | about 2.5x |

At 50 MHz (`CPU_DIV` = 1) the SDRAM state machine returns wrong data. No FPGA
build has been made at any speed but 10 MHz.

**Plan.**

1. An OSD speed option, 10 MHz by default. I/O strobes keep their present length.
   RomWBW's `CPUOSC` has to match the speed. `MrZ80.sdc` takes `CPU_DIV` as the
   fixed number of clocks per T-state: with a speed that changes at run time it
   must be the smallest divider that can be selected.
2. An 8 KB write-through cache for SDRAM, on physical addresses, about 12 M10K
   blocks. SSP memory writes and OSD file loads must update or invalidate it.

**SSP data breakpoints** need the hold to reach the CPU before the next
instruction starts. In `sim/tb_bp.vhd` there are three clocks to spare at 10 MHz,
one at 16.7 MHz and none at 25 MHz. So the CPU is to slow down while a data
breakpoint is armed (owner, 2026-12-23): the speed is set by the clock enable
`cpu_cen`, not by a clock of its own, so the divider can change between T-states.
Use 10 MHz, or 16.7 MHz if one spare clock proves enough. If that does not work
out, data breakpoints are refused at speeds that are too fast for them.
Breakpoints on instruction fetches need no slowdown as far as is known; check
that at the new speeds. Programs run slower while such a breakpoint is armed, which
the monitor's documentation should say.

### 15. Future: merge the newer RomWBW version (recorded 2026-12-23)

**Status.** Not started. The newer version changes serial I/O considerably, so the
serial drivers of our copy stay as they are until then (owner).

**To check after the merge: characters lost in unpaced input.** Text pasted at the
CamelFORTH prompt in the RomWBW ROM without pauses loses characters after 40 to 50 of
them at 115200 baud. The UART is not the cause. The ACIA driver empties it by
interrupt into a ring buffer of 32 characters and discards what does not fit. An
interrupt takes about 780 T-states and a character at 115200 arrives every 868, so
Forth hardly runs meanwhile. RTS/CTS does not help: RTS follows the fill level of the
UART's own 127-character buffer, which the driver keeps empty, and the UART ignores
the RTS bits the driver sets in the control register.

Measured in the emulator (`tools/wbwsim.py` with a timed model of the UART, characters
back to back), with the present ROM and with one built with `ACIAINTS` FALSE, which
leaves the characters in the UART until they are asked for:

| | Interrupts (now) | Polled |
|---|---|---|
| 115200, no flow control | lost from the 34th | lost from the 155th |
| 115200, RTS/CTS | lost from the 34th | none lost |
| 38400, no flow control | lost from the 50th | none lost in 200 |
| 19200, no flow control | none lost in 100 | none lost in 100 |

If the new driver still loses characters, polling is the simple remedy. The polled ROM
passes `forth/romwbw/wbw_check.py`. Until then: 19200 baud, or pauses in the input.
