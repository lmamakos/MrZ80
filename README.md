MrZ80 — a Z-80 MiSTer core for RomWBW
================

A Z-80 based system for the [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/wiki)
FPGA platform. It began as a port of Grant Searle's MultiComp and has been
rebuilt around two goals:

1. **Host the [RomWBW](https://github.com/wwarthen/RomWBW) system software** —
   Wayne Warthen's ROM firmware, HBIOS driver layer and OS build environment for
   Z80/Z180 hardware, which multi-boots CP/M and a family of other operating
   systems. This drove the removal of the original MultiComp's non-Z-80 CPUs and
   the addition of a banked-memory MMU.
2. **A "Maximum Blinkenlights" front panel** — take the IMSAI 8080 motif to its
   over-the-top conclusion: because the CPU lives in an FPGA, every internal
   signal is observable, so drive **256 addressable RGB LEDs** with the state of
   the whole machine.

Alongside the Z80 sits an embedded RISC-V **System Support Processor (SSP)**
running Forth, which provides a PDP-11/ODT-style debug monitor: park the Z80 at
an instruction boundary from the serial console — or from the
monitor's own screen and keyboard — examine and deposit memory
(logical or physical), view registers, single-step, and restart at any address.

The core boots CP/M 2.2/3.0 and RomWBW. To install and use it, read
[`USER.md`](USER.md), the user guide.


## Some background, why would I do such a thing?

Years ago, in the 1980's I built an S-100 Z80 based system: the North
Star Horizon.  It was a handsome looking system with a beautiful
walnut wood cover, in complete disregard for any EMI concerns.  Worked
great, and with not one, but _two_ floppy disk, I was the envy of my
peers.  Since then, I'd given away the North Star after one too many
moves and recently got an itch to do the CP/M thing again.

During my career as an Internet guy, I did a lot of early work in in
the pre-commercial Internet days running large backbone networks.  I
had occasion for a few years to work for a router start-up that no one
has ever heard of, and we built a larger router with an FPGA-based
packet network forwarding engine.  I wasn't an FPGA guy; I was one of
the engineering team having to _use_ the forwarding engine and I had
occasion to work closely with the guys who spent their day laboring
over VHDL and floorplanning and the like.  I only picked stuff up
along the way, and learned enough to mostly just be a danger to
myself.

Flash forward 25 years, and now Anthropic LLMs and local models running
on my Mac have enabled me to extend my little FPGA knowledge and now I
can be a danger to myself **and others!**

So this is a heads-up to those of you allergic to LLM-assisted and
-generated code.  There's a bunch in here, all lovingly directed by me
as I can now realize my desires and plans for a fancy Z80 RomWBW and
CP/M system.  And I am still the envy of my friends with their
hardware Z80 systems.

If you poke around, you'll see that the design incorporates
programmable timer that can generate an interrupt.. fair enough.  Of
course there's also an RTC chip to do civil timekeeping, sure, sure.
And then you'll find four 32 bit counters, a pair running at
millisecond granularity, and another pair that increments each
microsecond.  My excuse here is that I spent a lot of time in the
early days of NTP (the Network Time Protocol) and developed an unusual
interest in precise timekeeping and measurement.  These times come in
handy for benchmarking.

Stuff gets added because it's pretty easy to do so.  And why let all
those FPGA logic cells just sit there unused?  This is the reason why
the Z80 has access to a 128**MB** address space through it's MMU.  Is
that overkill?  _Of course it is!_

## Credits & origin

Port of Grant Searle's MultiComp to the MiSTer by Louis Mamakos.

Ported by Cyril Venditti and Fred VanEijk.

Updated by S0urceror to use MiSTer image files, use all 4 machine types, and
have the MiSTer UART connected to serial interface 2 of the core (the latter
allows the core to be used remotely).

The original MultiComp design and much of its software are by **Grant Searle**
— see [Grant's MULTICOMP pick-and-mix computer](http://searle.x10host.com/Multicomp/).

### Earlier MiSTer port and contributors

This repository descends from the MiSTer MultiComp port,
[MiSTer-devel/MultiComp_MiSTer](https://github.com/MiSTer-devel/MultiComp_MiSTer)
(the `upstream` remote). Besides the people named above, the git history of that
line of work also records commits by **Mario Smit** (Nov 2020: new `sys`
framework and configuration, serial through the UART) and **honupata** (2018:
edits to `MicrocomputerZ80CPM.vhd` and the README).

### Third-party code and sources

Parts of this core and its software come from other people's projects. Each
file keeps its original copyright and licence notice; look there for the exact
terms before reusing it.

**HDL in the FPGA design**

| Component | Author / source | Where |
|---|---|---|
| T80 Z-80 CPU | **Daniel Wallner** (2001-2002), with fixes by **Mike Johnson**. [OpenCores T80](https://opencores.org/projects/t80). Extended here with the custom `ED` instructions, clock enable, boundary parking and the register debug vector. The direct register load (`DIRSet`/`DIR`, the write side of that vector) is derived from **Sorgelig**'s MiSTer T80 (T80(c), 2018) as used in the [MiSTer Amstrad PCW core](https://github.com/MiSTer-devel/Amstrad-PCW_MiSTer) (`rtl/T80/`). | `Components/Z80/` |
| 16K paged MMU | **William R. Sowerbutts** (2013-2014), from his *socz80* Z80 FPGA computer. [sowerbutts.com/socz80](https://sowerbutts.com/socz80/). Extended with physical addressing, a direct-access window and the block-RAM page. | `Components/MMU/MMU.vhd` |
| SDRAM controller | **Sorgelig** (2015-2019), modified by **Stan Hodge** (Oct 2021). Taken from the [MiSTer CoCo3 core](https://github.com/MiSTer-devel/CoCo3_MiSTer) (`rtl/sdram/sdram2.sv`). Parts derive from the [Hamsterworks Simple SDRAM Controller](http://hamsterworks.co.nz/mediawiki/index.php/Simple_SDRAM_Controller). | `Components/SDRAM/sdram2.sv` |
| SPI SD-card controller | Adapted from a design by **Steven J. Merrifield** (2008); read states derived from the Apple II emulator by **Stephen Edwards**; Grant Searle's 2013 modifications; SDHC support and 25 MHz SPI clock by **Rienk Koolstra**. | `Components/SDCARD/sd_controller.vhd` |
| ACIA UART | **Grant Searle** (2013-2014), MultiComp. Reworked here for RomWBW (6850 master reset). | `Components/UART/` |
| Terminal fonts | X11 *misc-fixed* 10×20 and 7×14, public domain, with line-drawing characters added here. | `Components/VT220/fonts/` |
| MiST-to-MiSTer lineage of the top level | Based on Grant Searle's MultiComp and **WiSo**'s MiST port write-up: [part 1](https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-1/), [part 2](https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-2/). | `MrZ80.sv` |
| MiSTer framework | **Alexey Melnikov (Sorgelig)** and the MiSTer-devel contributors, including **Till Harbaum**, **Ludvig Strigeus** (hq2x), **Kitrinx** (mt32pi), **Grabulosaure** (video_freak) and **bellwood420** (f2sdram terminator). [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer), [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer). Maintained externally and never modified here. | `sys/` |
| Intel/Altera generated IP | PLL and block-RAM/ROM wrappers produced by Quartus MegaWizard under Intel's licence. | `rtl/`, `Components/INTERNALRAM/` |
| TMS9918A video display processor | **Arnim Läuger** (2006), *vdp18*, taken from the [MiSTer ColecoVision core](https://github.com/MiSTer-devel/ColecoVision_MiSTer) (`rtl/vdp18/`). Two corrections to the sprites, and a new CPU interface and raster (`tms9918.vhd`); see `PROVENANCE.md` there. | `Components/VDP18/` |
| YM2149 / AY-3-8910 PSG system | **epsilon537** ([YM2149_PSG_system](https://github.com/epsilon537/YM2149_PSG_system)), with enhancements by **BrianHG** and **nockieboy**; built on **Jose Tejada**'s [jt49](https://github.com/jotego/jt49) core (GPLv3). Dual PSG, programmable stereo mixer with bass/treble, DC filter, 8-10-bit exponential DAC and I2S transmitter. Full provenance in `Components/YM2149/README.md`. Vendored unmodified; wrapped by `Components/PSG/` (with a generated Quartus 17 replacement for `BHG_jt49_exp.sv`). | `Components/YM2149/`, `Components/PSG/` |

**System Support Processor cores** (the upstream files are kept unmodified, with
hashes and pinned revisions in `Components/RISCV/PROVENANCE.md`; the build uses a
lightly modified copy of gracilis, `femtorv32_gracilis_mrz80.v`)

| Component | Author / source | Licence |
|---|---|---|
| FemtoRV32 "gracilis" (the SSP CPU) | **Bruno Levy**, [BrunoLevy/learn-fpga](https://github.com/BrunoLevy/learn-fpga) | BSD-3-Clause (`LICENSE.learn-fpga`) |
| PicoRV32 (kept as a fallback core) | **Claire Xenia Wolf (Clifford Wolf)**, [YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) | ISC (file header) |

**Software and firmware**

| Component | Author / source | Where |
|---|---|---|
| CamelFORTH for the Z80 | **Bradford J. Rodriguez**, GPLv3. [camelforth.com](http://www.camelforth.com/), [papers](http://www.bradrodriguez.com/papers/). Extended here (`DEFER`/`IS`, `CASE`/`OF`/`?OF`, `THRU`, `QUIT` recovery, custom `NEXT`). | `forth/` |
| Mecrisp-Quintus Forth (the SSP monitor's Forth) | **Matthias Koch**, GPLv3. [mecrisp.sourceforge.net](https://mecrisp.sourceforge.net/). This repository holds a target port, and `multitask.fs` is vendored unchanged; the common core is referenced in place (Mecrisp-Quintus 1.1.2a). | `ssp/fw/` |
| Grant Searle's BASIC/monitor and CP/M BIOS | **Grant Searle**, [MultiComp](http://searle.x10host.com/Multicomp/). | `ROMS/`, `Z80 CPM and bootloader (basmon)/` |
| NASCOM ROM BASIC 4.7 | (C) 1978 **Microsoft**; the listing was scanned from 80-BUS NEWS (1983-84) and adapted by "PA". | `ROMS/Z80/basic.asm` |
| North Star BASIC 5.5 (`NSBASIC`, `FPBASIC`) | (C) 1978, 1980, 1981 **North Star Computers, Inc.** The company no longer exists; its BASIC is here to preserve it. The source is a disassembly of the eight programs on North Star's system disk, and assembles to the same bytes; the names and comments were added here, and so were the changes for the MrZ80 and CP/M. An image of that disk, from the [bitsavers](http://bitsavers.org/) archive, is there, too (`D01B02.NSI`). | `nsbasic/` |
| CP/M 2.2 | **Digital Research**, including the published blocking/unblocking routines used by the BIOS. | `Z80 CPM and bootloader (basmon)/source/` |

**Pictures**

| Component | Author / source | Licence | Where |
|---|---|---|---|
| Ship drawings (Cylon raider, Viper, Battlestar *Galactica*) in two pictures of the Tektronix 4014 demo `galactica.bin`, and in `BATTLE2.TEK` and `BATTLE3.TEK`, which `TEKDEMO` shows | **Monty McGraw** (2025), from the *Battlestar Galactica Demo 2025* for the Tektronix 4050 series: [Tektronix-4051-4052-4054-Program-Files](https://github.com/mmcgraw74/Tektronix-4051-4052-4054-Program-Files), directory `Battlestar_Galactica-and_Tektronix_4051`. The data files are unmodified except for their names; the demo scales, turns and repeats the drawings. | [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/): with this credit, and not for commercial use. That goes for `galactica.bin`, `BATTLE2.TEK` and `BATTLE3.TEK`, too. | `testing/galactica/` |
| Coastlines (`testing/coastline.txt`) in the globes of `TEKDEMO.COM` and `PACIFIC.TEK` | [Natural Earth](https://www.naturalearthdata.com/), 1:110 million | Public domain | `testing/` |

**Target software and tools**

* **Wayne Warthen**, [RomWBW](https://github.com/wwarthen/RomWBW): the system
  software this core exists to host. The MrZ80 platform support lives in the
  RomWBW tree, not here.
* **Aaron Wohl**, [um80_and_friends](https://github.com/avwohl/um80_and_friends):
  the `um80`/`ul80` assembler and linker used for the Forth build (see
  Building / toolchain).

**Hardware references** (datasheets kept in `Hardware/Datasheets/`): the QMTech
Cyclone V SoC dual-SDRAM board schematic, the SK6812MINI-E LED datasheet and the
74HCT125/165 datasheets.

## What's in the core

A single **T80 Z-80** CPU (the 6502 and 6809 from the original MultiComp have
been removed for RomWBW compatibility) on an Altera Cyclone V
(`5CSEBA6U23I7`, DE10-Nano / MiSTer), with 128 MB of SDRAM and 64 KB of
on-FPGA block RAM. Peripherals:

| Block | I/O ports | Notes |
|-------|-----------|-------|
| MMU (Z2-compatible, banked memory) | `$B0`–`$BF` | 4 × 16 KB frames over a 256 MB address space; the key addition for RomWBW. `Components/MMU/MMU.vhd` |
| Two serial ports (6850 model) | `$82`–`$83`, `$84`–`$85` | MiSTer Linux (`/dev/ttyS1`) and USER-connector hardware serial; the OSD says which one is at `$82` |
| Video text terminal (80×25, VT220 class) | `$80`–`$81` | Keyboard synthesized from USB via the MiSTer framework; 80 or 132 columns, 458 lines of scrollback; also a Tektronix 4014 graphics terminal, with crosshair and mouse. Text and graphics are in the MiSTer board's DDR3 memory; see `HARDWARE.md` |
| Cromemco Dazzler graphics | `$0E`–`$0F` | Alternate color cell page (up to 128×128 cells) rendered from a snooped memory window — no DMA, no wait states; see `doc/DAZZLER.md` |
| Bitmap graphics | `$DC`–`$DF` | 320×200 or 320×180 pixels, 256 colors, in the 64 KB on-chip RAM; see `doc/GRAPHICS.md` |
| TMS9918A | `$98`/`$99` | 256×192 pixels, tiles and sprites; shares the on-chip RAM with the bitmap graphics, and the one turned on last is shown; see `HARDWARE.md` |
| Joysticks | `$18`–`$1F` | Two MiSTer game controllers as a Cromemco D+7A with JS-1 consoles; see `HARDWARE.md` |
| Floating point unit | `$DA`–`$DB` | IEEE single precision, and decimal in the format of the North Star FPB-A; see `doc/FLOATING_POINT.md` |
| SPI SD-card controller | `$88`–`$8F` | Physical SD socket |
| HPS image block device | `$90`–`$97` | Disk image mounted from the OSD; usable alongside the SD socket |
| Front-panel subsystem | `$A0`–`$A7` | The blinkenlights panel (see below) |
| Output latches | `$F8`–`$FF` | Eight IMSAI-style 8-bit output latches feeding the capture chain (write only) |
| Benchmark timers | `$C0`–`$CF` | Free-running µs/ms counters with snapshot channels |
| DS12887 real-time clock | `$70`–`$71` | Time seeded from the MiSTer host |
| Interval timer | `$D0`–`$D7` | Millisecond periodic/one-shot timer and tick count; drives `INT` (RomWBW's 50 Hz tick) |
| Dual YM2149 / AY-3-8910 PSG | `$50`–`$51`, `$68`/`$60` | Six voices in stereo on the MiSTer audio output; OSD Mono/ABC/ACB panning. Device 1 is RomWBW's `AYMODE_COLECO` pair (`ay.asm` finds it, `TUNE.COM` plays); device 2 is vibetune's dual-card "EB" card |

The authoritative **memory map and full I/O port map** live in
[`HARDWARE.md`](HARDWARE.md). Development history and design rationale are in
[`HISTORY.md`](HISTORY.md).

### Custom Z-80 instructions

The CPU has a few extra instructions, in `ED` opcodes a stock Z-80 leaves
undefined. They speed up what a Forth system does all day: moving to the next word
(`F_NEXT`), entering a definition (`F_ENTER`), fetching a variable's address
(`F_DOVAR`) and using the return stack (`PUSHIX`, `POPIX`). Details in
[`HARDWARE.md`](HARDWARE.md), "Custom CPU instructions".

### Programs written for this machine

A disk of CP/M programs comes with the core ([`USER.md`](USER.md) §9.2):

* **`MZINFO`** reports what the hardware is doing: memory map, clock, timers, front
  panel, sound chips. It also adjusts the front panel and plays tones.
* **`MZSHOW`** shows full-color PNG pictures; **`GFXDEMO`** and **`TMSDEMO`** show what the bitmap graphics and the
  TMS9918A can do.
* **`TEKDEMO`** draws on the video terminal's Tektronix 4014 screen: surfaces, curves that it computes with the
  floating point unit, and plots from files. It lets you draw with the mouse, too.
* **`WASTENOT`** is a game for the TMS9918A that plays itself, with music, and lets you try if it must.
* **`RTTTL`** plays Nokia-style ringtones on the sound chips. **38 sample tunes**
  are included, from the Nokia tune to Pachelbel's Canon in three parts.
* **VibeTune**, a PT2/PT3 chip-music player, is set up for both sound chips.
* **`FPBASIC`** is North Star's own BASIC, and calculates with the floating point unit; **`NSBASIC`** does without. Its
  files are on North Star disks, or are files of CP/M (`CFPBASIC`, `CNSBASIC`). To preserve it, its whole source is here,
  disassembled and with comments ([`nsbasic/README.md`](nsbasic/README.md)).

## Booting & boot "ROM" images

The FPGA core contains **no built-in boot ROM**. Everything the Z-80 runs comes
from a bootable `.BIN` image that the MiSTer HPS (the ARM side) streams into
memory; you pick it with the OSD **Boot Rom Image** item. Until one is loaded the
Z-80 is held in reset. The last image chosen is remembered and auto-loaded at
core start — press Backspace in the file picker to make it forget.

This makes any `.BIN` a bootable "ROM" alternative, including:

* a **RomWBW** ROM image (the target boot path),
* the standalone **CamelFORTH** kernel (`forth/`),
* the old Grant Searle **BASIC/monitor**, `CPMBOOT.BIN` (deprecated) — see
  [Legacy BASIC](#legacy-basic) below.

The exact reset / auto-load / sticky behaviour (what survives OSD Reset vs. a
hard reset, block-RAM vs. SDRAM load targets) is fully specified in
[`HARDWARE.md`](HARDWARE.md), "Boot, reset and image loading".

## RomWBW & supported operating systems

RomWBW's HBIOS presents a uniform driver layer, so a single firmware image can
multi-boot a range of Z-80 operating systems, with the MMU providing its banked
RAM:

* **CP/M-80** family — CP/M 2.2 and CP/M 3.0, plus DOS variants such as **ZSDOS**
  and the **Z-System/ZPM3** environment,
* **CamelFORTH** (bundled with RomWBW; also runnable standalone — see below).

RomWBW has drivers for the whole machine: all three consoles, ROM and RAM disks, the
mounted image and the SD socket, the clock, the front-panel LEDs, sound and the
timer tick. [`doc/OVERVIEW.md`](doc/OVERVIEW.md) §9 describes them.

## Front Panel — Maximum Blinkenlights

A WS2812/SK6812 blinkenlights front panel: **256 RGB LEDs driven from a single
FPGA pin** (`USER_IO[6]`), mirroring live CPU state — the address and
data buses **and every T80 register**, including the shadow banks, `IX`/`IY`,
`PC` and `SP`. This is the IMSAI 8080 control-panel idea taken to its FPGA
conclusion: with the CPU in the fabric, there is no reason to show only a few
lamps, so it shows the entire machine.

Highlights:

* A **384-bit capture chain** feeds the panel; brief pulses (the bus strobes
  `/RD`, `/WR`, `/MREQ`, `/IORQ` and the four interrupt lines — timer request,
  the ACIA interrupt outputs of the video terminal and the serial port at `$82`, and `INT` at the CPU) are **stretched** so
  they're visible to the eye. Each of those eight signals also has an
  **edge-strobe** copy (bits 292–299, `Strobe_Capture_Chain`) that latches
  the rising edge and holds it for at least 20 ms, so the two stretching
  schemes can be compared side by side.
* **8 programmable profiles**, each independently mapping LEDs to signal bits
  with per-LED ON/OFF colors — one profile can paint all the registers, another
  the buses. Switch them from software or **live from the OSD** (invisible to
  the running software).
* Profiles are authored in YAML and built with
  [`Components/FRONTPANEL/tools/fpprofile.py`](Components/FRONTPANEL/tools/fpprofile.py)
  into a `.FPP` file, loaded from the OSD.
* Global brightness control, 75 Hz refresh (physical ceiling ~129 Hz).

The subsystem is decoded at `$A0`–`$A7` with the `$FF` latch port. The full user
guide, register map and profile-file format are in
[`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md); the
CPU-side signal source is in [`doc/t80_reg_debug_vector.md`](doc/t80_reg_debug_vector.md).

## SSP debug monitor

The **System Support Processor** (SSP) is a small RISC-V CPU, tucked into the same
FPGA and running Mecrisp-Quintus Forth. Think of it as a very patient engineer
with a logic analyser. Press **`^]`** on the serial console, or choose **Enter SSP
Monitor** in the OSD, and it gives you a prompt, with the Z80 stopped between two
instructions or, on the monitor's own screen, running on:

```
MrZ80 SSP MONITOR  ? = HELP
.R
PC=00E9 SP=FFFE AF=0044 BC=0000 DE=0000 HL=00C3
```

From there you can:

* examine and change memory (`E`, `D`), registers (`R`), I/O ports (`I`, `O`) and
  the MMU map (`MAP`), by logical or physical address (`LOG`, `PHY`);
* disassemble (`U`), single-step (`S`) and restart anywhere (`G`);
* set **hardware breakpoints** on execution, reads or writes (`B`, `BC`), and even
  attach a Forth word that runs on every hit while the Z80 carries on;
* look back at the **instruction history** (`T`): what the Z80 did just before you
  stopped it;
* work a **virtual front panel** (`PANEL`), and reset the Z80 or the whole machine
  (`RESET CPU`, `RESET SYSTEM`);
* **load your own tools**, written in Forth, from the OSD.

Your Z80 software needs no changes for any of this. The monitor uses no Z80 I/O
ports or memory, and with the OSD's **SSP Enable** item off it stays out of the
way completely.
[`USER.md`](USER.md) §12 shows you how to use it, and
[`doc/OVERVIEW.md`](doc/OVERVIEW.md) §6 takes a longer tour.

## CamelFORTH

There is a port of **CamelFORTH** for the Z-80 (`forth/`). It runs both as a
CP/M application and standalone on bare metal (direct console I/O, no OS), where
it doubles as a monitor for exploring the hardware. The easiest way in is the
`MrZ80-CamelFORTH` launcher, which starts the kernel that uses the custom
instructions.

A library of Forth source comes with it: a disassembler, a decompiler, block
editors, benchmarks, Conway's Life, floating point words and LUNAR LANDER, a game for
the TMS9918A and a joystick. Your own work goes on a **Forth disk**,
which can be the RAM disk, an image file on the MiSTer or a real SD card, and
holds both classic 1 KB blocks and ordinary text files.

* Getting started: [`USER.md`](USER.md) §9.3
* Port background, I/O modules and tooling: [`forth/README.md`](forth/README.md)
* Full word glossary: [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md)
* Build: `cd forth && make` (uses the um80/ul80 toolchain — see
  [Building](#building--toolchain))

For a gentle introduction to the language, *Starting Forth* is the classic:
<https://www.forth.com/starting-forth/>.

### Forth programming examples

```forth
\ Basic stack operations
5 3 2    \ put three numbers on the stack
.S       \ print stack contents -- output: 5 3 2
DUP      \ duplicate top number
.S       \ stack now: 5 3 2 2
SWAP     \ swap top two numbers
DROP     \ remove top number
.        \ print top number
CR       \ newline

\ Definitions
: SQUARE ( n -- n^2 ) DUP * ;
: CUBE   ( n -- n^3 ) DUP SQUARE * ;
5 SQUARE .   \ 25
3 CUBE .     \ 27

\ A counter variable
VARIABLE HITS
0 HITS !
: INC-HITS ( -- ) 1 HITS +! ;
: SHOW-HITS ( -- ) ." Hits: " HITS @ . CR ;
SHOW-HITS     \ Hits: 0
INC-HITS SHOW-HITS   \ Hits: 1
```

## Legacy BASIC

The classic **Grant Searle BASIC/monitor** is included for historical reasons only. It
is deprecated and not maintained, and the CP/M it can boot has a BIOS written for an
older I/O configuration, which probably no longer works here. For CP/M, use RomWBW.

To try the monitor and its BASIC, choose `CPMBOOT.BIN` with the OSD **Boot Rom
Image** item (see [Booting](#booting--boot-rom-images)). Its sources are in
`ROMS/Z80/` and `Z80 CPM and bootloader (basmon)/`. You can also run BASIC from
RomWBW.

The 6502 and 6809 BASIC variants belonged to the original MultiComp multi-CPU
design; those CPUs have been removed from the core.

The full keyword reference and BASIC program examples (including the
6502/6809 comparisons, kept for historical reference) are archived in
[`doc/BASIC.md`](doc/BASIC.md).

## Connecting a terminal

You can use the machine with a screen and USB keyboard, over the network through
the MiSTer's Linux side, or from a serial cable on the USER port. The serial
settings are 115200 baud, 8 data bits, no parity. [`USER.md`](USER.md) §6 covers
each way, with the pinout, cable wiring and terminal commands. **The USER port is
3.3 V only**: a 5 V adapter can damage the FPGA.

## OSD configuration

The On-Screen Display controls boot, storage, front panel, serial, sound and
the SSP monitor. Every item, with its options and effect, is listed in
[`USER.md`](USER.md) §5; the reset and auto-load behaviour behind them is
specified in [`HARDWARE.md`](HARDWARE.md), "Boot, reset and image loading".

## Building / toolchain

Target device: Cyclone V `5CSEBA6U23I7` (DE10-Nano / MiSTer).

The top-level Makefile builds everything and packages it for the MiSTer:

```sh
make                # bring every artifact up to date, the FPGA core included
make dist           # ... and assemble dist/, laid out like the MiSTer's /media/fat
make deploy         # ... and rsync dist/ to the MiSTer (ssh host "mister")
```

The FPGA build runs Quartus 17.0 in Docker on a remote host via
`tools/build.sh` (output `output_files/MrZ80.rbf`). Z-80 software is assembled
with the **um80/ul80** MACRO-80/LINK-80 toolchain (not `pasmo`). Prerequisites,
every target and the layout of `dist/` are in
[`doc/BUILDING.md`](doc/BUILDING.md); the `MRZ80_SD_*` build macros for SD-card
board options are in `HARDWARE.md`.

## Documentation map

For people using the machine:

| Where | Contents |
|-------|----------|
| [`USER.md`](USER.md) | **User guide**: installing, the OSD, consoles, storage, software, sound, front panel, SSP monitor, troubleshooting |
| [`doc/SSP_MANUAL.md`](doc/SSP_MANUAL.md) | **SSP monitor manual**: debugging beside a running Z80, breakpoint hooks, the profiler, writing your own tools |
| [`doc/OVERVIEW.md`](doc/OVERVIEW.md) | Technical tour: RomWBW/CP/M environment, OSD workflow, blinkenlights, CamelFORTH diagnostics, SSP monitor |
| [`HARDWARE.md`](HARDWARE.md) | Memory map, full I/O port map, boot/reset behaviour, SD-card board options, SSP monitor summary, custom instructions |
| [`doc/ARCHITECTURE.md`](doc/ARCHITECTURE.md) | The machine in one block diagram, with the port map |
| [`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md) | Front-panel subsystem user guide / datasheet |
| [`doc/SIGNAL-CAPTURES.md`](doc/SIGNAL-CAPTURES.md) | Which front-panel LED shows which signal |
| [`doc/GRAPHICS.md`](doc/GRAPHICS.md) | Bitmap graphics: 320×200 with 256 colors |
| [`doc/DAZZLER.md`](doc/DAZZLER.md) | The Cromemco Dazzler color-graphics page |
| [`doc/FLOATING_POINT.md`](doc/FLOATING_POINT.md) | The floating point unit: commands, number formats, rounding, examples, and its hardware |
| [`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md) | Forth blocks, text files, slices, volumes and partitions, for both Forths |
| [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md) | CamelFORTH word glossary |
| [`doc/custom-forth-instructions.md`](doc/custom-forth-instructions.md) | The extra Z-80 instructions and what they do for Forth |
| [`doc/BASIC.md`](doc/BASIC.md) | Legacy BASIC keyword reference and examples |

For people working on it:

| Where | Contents |
|-------|----------|
| [`doc/BUILDING.md`](doc/BUILDING.md) | Building the distribution and deploying it to a MiSTer |
| [`AGENTS.md`](AGENTS.md) | Contributor guide (structure, build, toolchain, repository rules) |
| [`doc/ROMWBW_PORT.md`](doc/ROMWBW_PORT.md) | How RomWBW is fitted to this machine |
| [`forth/README.md`](forth/README.md) | CamelFORTH Z-80 port notes and tooling |
| [`doc/SSP_DESIGN.md`](doc/SSP_DESIGN.md) / [`doc/SSP_STATUS.md`](doc/SSP_STATUS.md) | SSP architecture and decisions / live status (start with `SSP_STATUS.md`) |
| [`HISTORY.md`](HISTORY.md) | Development history and design rationale |
| [`REQUIREMENTS.md`](REQUIREMENTS.md) | Requirements and the RomWBW roadmap |

## Troubleshooting

[`USER.md`](USER.md) §16 covers the common problems (a machine that looks
dead, a bad sticky image, serial, storage, the SSP escape, LEDs, sound), and
§17 the known limitations.

## License

By downloading the software and VHDL project you agree to the following: the
original copyright owners of the ROM contents are respectfully acknowledged. Use
of the contents of any file within your own projects is permitted freely, but
any publishing of material containing whole or part of any file distributed here,
or derived from the work done here, will contain an acknowledgment back to
Grant Searle and a link back to his page. Any file published or distributed that
contains all or part of any file from here must be made available free of charge.

### Original author

Grant Searle

### URL

[Grant's MULTICOMP pick-and-mix computer](http://searle.x10host.com/Multicomp/)
