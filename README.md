MrZ80 — a Z-80 MiSTer core for RomWBW
================

A Z-80 based system for the [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/wiki)
FPGA platform, originally a port of Grant Searle's MultiComp and now being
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
| ACIA UART and VGA text terminal | **Grant Searle** (2013-2014), MultiComp. Reworked here for RomWBW (6850 master reset, VT100 key sequences). | `Components/UART/`, `Components/TERMINAL/` |
| MiST-to-MiSTer lineage of the top level | Based on Grant Searle's MultiComp and **WiSo**'s MiST port write-up: [part 1](https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-1/), [part 2](https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-2/). | `MrZ80.sv` |
| MiSTer framework | **Alexey Melnikov (Sorgelig)** and the MiSTer-devel contributors, including **Till Harbaum**, **Ludvig Strigeus** (hq2x), **Kitrinx** (mt32pi), **Grabulosaure** (video_freak) and **bellwood420** (f2sdram terminator). [Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer), [Template_MiSTer](https://github.com/MiSTer-devel/Template_MiSTer). Maintained externally and never modified here. | `sys/` |
| Intel/Altera generated IP | PLL and block-RAM/ROM wrappers produced by Quartus MegaWizard under Intel's licence. | `rtl/`, `Components/INTERNALRAM/`, `Components/TERMINAL/` |
| YM2149 / AY-3-8910 PSG system | **epsilon537** ([YM2149_PSG_system](https://github.com/epsilon537/YM2149_PSG_system)), with enhancements by **BrianHG** and **nockieboy**; built on **Jose Tejada**'s [jt49](https://github.com/jotego/jt49) core (GPLv3). Dual PSG, programmable stereo mixer with bass/treble, DC filter, 8-10-bit exponential DAC and I2S transmitter. Full provenance in `Components/YM2149/README.md`. Vendored unmodified; wrapped by `Components/PSG/` (with a generated Quartus 17 replacement for `BHG_jt49_exp.sv`). | `Components/YM2149/`, `Components/PSG/` |

**System Support Processor cores** (vendored verbatim; hashes and pinned
revisions are in `Components/RISCV/PROVENANCE.md`)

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
| CP/M 2.2 | **Digital Research**, including the published blocking/unblocking routines used by the BIOS. | `Z80 CPM and bootloader (basmon)/source/` |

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
| ACIA UART (6850 model) | `$82`–`$83` | Console — MiSTer `/dev/ttyS0` or the USER-port hardware serial |
| VGA text terminal (80×25 ANSI) | `$80`–`$81` | Keyboard synthesized from USB via the MiSTer framework |
| Cromemco Dazzler graphics | `$0E`–`$0F` | Alternate colour cell page (up to 128×128 cells) rendered from a snooped memory window — no DMA, no wait states; see `doc/DAZZLER.md` |
| SPI SD-card controller | `$88`–`$8F` | Physical SD socket |
| HPS image block device | `$90`–`$97` | Disk image mounted from the OSD; usable alongside the SD socket |
| Front-panel subsystem | `$A0`–`$A7` | The blinkenlights panel (see below) |
| Front-panel data latch | `$FF` | IMSAI-style 8-bit output latch feeding the capture chain |
| Benchmark timers | `$C0`–`$CF` | Free-running µs/ms counters with snapshot channels |
| DS12887 real-time clock | `$70`–`$71` | Time seeded from the MiSTer host |
| Interval timer | `$D0`–`$D7` | Millisecond periodic/one-shot timer and tick count; drives `INT` (RomWBW's 50 Hz tick) |
| Dual YM2149 / AY-3-8910 PSG | `$50`–`$51`, `$68`/`$60` | Six voices in stereo on the MiSTer audio output; OSD Mono/ABC/ACB panning. Device 1 is RomWBW's `AYMODE_COLECO` pair (`ay.asm` finds it, `TUNE.COM` plays); device 2 is vibetune's dual-card "EB" card |

The authoritative **memory map and full I/O port map** live in
[`HARDWARE.md`](HARDWARE.md). Development history and design rationale are in
[`HISTORY.md`](HISTORY.md).

### Custom Z-80 instructions

The T80 core implements a few extra instructions in previously-undefined `ED`
slots — `F_NEXT` and the `PUSHIX`/`POPIX` family — sized to speed up the
CamelFORTH `next` primitive and return-stack push/pop. Details in
`HARDWARE.md` ("Custom CPU instructions").

## Booting & boot "ROM" images

The FPGA core contains **no built-in boot ROM**. Everything the Z-80 runs comes
from a bootable `.BIN` image that the MiSTer HPS (the ARM side) streams into
memory; you pick it with the OSD **Boot Rom Image** item. Until one is loaded the
Z-80 is held in reset. The last image chosen is remembered and auto-loaded at
core start ("sticky" `FC` items) — press Backspace in the file picker to clear
one.

This makes any `.BIN` a bootable "ROM" alternative, including:

* a **RomWBW** ROM image (the target boot path),
* a **CP/M** boot image,
* the standalone **CamelFORTH** kernel (`forth/`),
* the classic Grant Searle **BASIC/monitor** (`basmon`), built from
  `intMon.hex` — see [Legacy BASIC](#legacy-basic) below.

The exact reset / auto-load / sticky behaviour (what survives OSD Reset vs. a
hard reset, block-RAM vs. SDRAM load targets) is fully specified in
[`HARDWARE.md`](HARDWARE.md), "Boot, reset and image loading".

## RomWBW & supported operating systems

RomWBW's HBIOS presents a uniform driver layer, so a single firmware image can
multi-boot a range of Z-80 operating systems. The port's target is to boot these
through the `.BIN` loader with the MMU providing banked RAM:

* **CP/M-80** family — CP/M 2.2 and CP/M 3.0, plus DOS variants such as **ZSDOS**
  and the **Z-System/ZPM3** environment,
* **CamelFORTH** (bundled with RomWBW; also runnable standalone — see below),
* other HBIOS-bootable systems RomWBW supports (e.g. N8DOS, and, on capable
  configurations, Fuzoss, Nut/OS and µClinux).

**Current status:** RomWBW boots and runs on the MrZ80 HBIOS platform (MMU,
both consoles, ROM/RAM disks, the mounted image and the SD socket, clock,
front-panel LEDs, sound, interval-timer tick). Support is new and has seen
less use than the stand-alone CP/M boot images; the RomWBW side of the port is
described in [`doc/OVERVIEW.md`](doc/OVERVIEW.md) §9.

## Front Panel — Maximum Blinkenlights

A WS2812/SK6812 blinkenlights front panel: **256 RGB LEDs driven from a single
FPGA pin** (`USER_IO[6]`), mirroring live CPU state — the address and
data buses **and every T80 register**, including the shadow banks, `IX`/`IY`,
`PC` and `SP`. This is the IMSAI 8080 control-panel idea taken to its FPGA
conclusion: with the CPU in the fabric, there is no reason to show only a few
lamps, so it shows the entire machine.

Highlights of the current build:

* A **384-bit capture chain** feeds the panel; brief pulses (the bus strobes
  `/RD`, `/WR`, `/MREQ`, `/IORQ` and the four interrupt lines — timer request,
  the two ACIA interrupt outputs, and `INT` at the CPU) are **stretched** so
  they're visible to the eye. Each of those eight signals also has an
  **edge-strobe** copy (bits 292–299, `Strobe_Capture_Chain`) that latches
  the rising edge and holds it for at least 20 ms, so the two stretching
  schemes can be compared side by side.
* **8 programmable profiles**, each independently mapping LEDs to signal bits
  with per-LED ON/OFF colours — one profile can paint all the registers, another
  the buses. Switch them from software or **live from the OSD** (invisible to
  the running software).
* Profiles are authored in YAML and built with
  [`Components/FRONTPANEL/tools/fpprofile.py`](Components/FRONTPANEL/tools/fpprofile.py)
  into a `.FPP` file, mounted from the OSD.
* Global brightness control, 75 Hz refresh (physical ceiling ~129 Hz).

The subsystem is decoded at `$A0`–`$A7` with the `$FF` latch port. The full user
guide, register map and profile-file format are in
[`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md); the
CPU-side signal source is in [`doc/t80_reg_debug_vector.md`](doc/t80_reg_debug_vector.md);
the wish-list it grew from is in `Components/FRONTPANEL/FEATURE.md`.

## SSP debug monitor

The **System Support Processor** is a small RV32 soft CPU (FemtoRV32) running
Mecrisp-Quintus Forth inside the FPGA. It never changes what the Z80 does while
you aren't using it: with the OSD **SSP Monitor** item Off it is electrically
absent, and it claims no Z80 I/O ports. Turn **SSP Monitor** and **SSP Serial
Escape** On, and while any software runs, typing the escape character
(**`^]`**) on the serial console parks the Z80 at an instruction boundary and
brings up a `.` prompt. The OSD item **Enter SSP Monitor** does the same
without the escape byte, on the serial port or, with **SSP Console** = Video,
on the monitor's own screen and the keyboard:

```
MrZ80 SSP MONITOR  ? = HELP
.R
PC=00E9 SP=FFFE AF=0044 BC=0000 DE=0000 HL=00C3
```

| Command | Function |
|---------|----------|
| `E [aaaa [n]]` / `D [aaaa]` | Examine (hex + ASCII) / deposit memory |
| `R` | Registers, including the shadow bank, I, R, IM and IFF |
| `G [aaaa]` | Resume the Z80, or restart it at `aaaa` |
| `S [n]` | Single-step `n` instructions, one line each: the next instruction (PC, bytes, mnemonic) and the registers after the step (interrupts held off) |
| `U [aaaa [n]]` | Unassemble `n` instructions (default 16): address, bytes, Z-80 mnemonic; knows the custom CPU instructions |
| `T [n] [R]` | **Instruction history**: the last `n` (hex, default 10) instructions the Z80 executed, oldest first, newest last: back-count, logical and physical address, bytes, mnemonic. A loop that repeats in place (`JR $`, `DJNZ $`, `LDIR`) is one line with its count (`X1023`). `R` adds a line per entry with `A F BC DE HL SP IX IY` as they were when that instruction started, for the newest 1024 entries. `T CLEAR` / `T OFF` / `T ON` empty the history / stop / resume recording and show the fill. Needs the Z80 parked; the history survives `RESET CPU` |
| `I aaaa` / `O aaaa dd` | Read / write a Z80 I/O port |
| `MAP` | The four MMU frames and the physical pages they map |
| `PHY` / `LOG` | Examine/deposit by **28-bit physical** SDRAM address (`0000000`–`7FFFFFF`, bypassing the MMU) or by the Z80's logical address |
| `RESET CPU` | Reset the **Z80 only** (the CPU's own `/RESET`: it restarts at `$0000`; the MMU map, peripherals and memory keep their state) |
| `RESET SYSTEM` | Reset the **whole core** for ~1.3 ms, monitor included (the same depth as the OSD **Reset** item): peripherals, MMU and the Z80 start over, and the front-panel profile returns to its default; the loaded boot image and the SDRAM contents survive, so the boot image restarts. Type `^]` again afterwards to re-enter the monitor |
| `F` | Leave to the raw Forth the monitor is written in |

The one-letter forms above are the short names; every command also answers to
any unique prefix of its full name (`EXAMINE`, `STEP`, `PHYSICAL`, ...). An
ambiguous word lists the candidates instead of guessing. The two `RESET`
commands are deliberately long: `RESET` must be spelled out and always takes a
target (`RESET C` / `RESET S` are the shortest forms), and there is no default.

Physical access covers the SDRAM only; the block-RAM page at `0x8000000` is
reached through the logical view. The OSD also has **Reset SSP** to restart the
monitor processor without touching the Z80. A hardware watchdog keeps a hung
monitor from holding the Z80. The monitor firmware is a Forth ROM image built
in `ssp/fw/` and baked into the core; a newer image can be loaded from the OSD
(**SSP Monitor ROM**, built by `make -C ssp/fw image`, copied over by
`make -C ssp/fw install`) without rebuilding the core. Its register interface
is generated from `ssp/regs/ssp_regs.csv`. See [`doc/OVERVIEW.md`](doc/OVERVIEW.md) §6 for a
tour, [`doc/SSP_DESIGN.md`](doc/SSP_DESIGN.md) for the design and
[`doc/SSP_STATUS.md`](doc/SSP_STATUS.md) for current status.

## CamelFORTH

There is a port of **CamelFORTH** for the Z-80 (`forth/`). It runs both as a
CP/M application and standalone on bare metal (direct console I/O, no OS), where
it doubles as a monitor for exploring the hardware. It can be booted directly
from the OSD, and an up-to-8 MB disk image loaded into the top of SDRAM serves
as a Forth **block device** (RAM disk) for loading, listing and editing code.
The custom `F_NEXT`/`PUSHIX`/`POPIX` instructions exist to speed up its `NEXT`
primitive.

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
VARIABLE COUNT
0 COUNT !
: INC-COUNT ( -- ) 1 COUNT +! ;
: SHOW-COUNT ( -- ) ." Counter: " COUNT @ . CR ;
SHOW-COUNT     \ Counter: 0
INC-COUNT SHOW-COUNT   \ Counter: 1
```

## Legacy BASIC

The classic **Grant Searle BASIC/monitor (`basmon`)** that used to live in the
built-in boot ROM is still available — it is now just another bootable `.BIN`
image you select with the OSD **Boot Rom Image** item (see
[Booting](#booting--boot-rom-images)). Its sources remain in `ROMS/Z80/` and
`Z80 CPM and bootloader (basmon)/`, and `intMon.hex` can be built into a `.BIN`.
BASIC is also reachable through the RomWBW environment.

The 6502 and 6809 BASIC variants belonged to the original MultiComp multi-CPU
design; those CPUs have been removed from the core.

The full keyword reference and BASIC program examples (including the
6502/6809 comparisons, kept for historical reference) are archived in
[`doc/BASIC.md`](doc/BASIC.md).

## Using the MiSTer serial terminal/console

### Connection methods

1. **USB:** connect the MiSTer's console port to your computer with a USB cable.
2. **Network:** SSH into the MiSTer over Ethernet or Wi-Fi.
3. **USB/serial cable** to the USER port — see the pinouts below (and the
   Serial Port section of the Altair8800_MiSTer repository:
   <https://github.com/MiSTer-devel/Altair8800_MiSTer>).

### Setting up the connection

#### UART/serial with PuTTY

Connect at 115200 baud, 8 bits, no parity to the COM port.

#### SSH with PuTTY

Connect to the IP address of your MiSTer FPGA.

#### USER port — extra USB 3.1-A style connector on MiSTer

| USB | P7 | Name |   | MiSTer | emu wire |
|---|---|---|---|---|---|
| 1 | +5V | +5V | | | |
| 2 | 2 | TX | SDA | AH9 | `USER_IO[1]` |
| 3 | 1 | RX | SCL | AG11 | `USER_IO[0]` |
| 4 | GND | GND | | | |
| 5 | 8 | DSR | IO10 | AF15 | `USER_IO[5]` |
| 6 | 7 | DTR | IO11 | AG16 | `USER_IO[4]` |
| 7 | 6 | CTS | IO12 | AH11 | `USER_IO[3]` |
| 8 | 5 | RTS | IO13 | AH12 | `USER_IO[2]` |
| 9 | 10 | IO6 | IO8 | AF17 | `USER_IO[6]` |
| 10 | Shield | Shield | | | |

> The USER-port signals are **3.3 V TTL** — the FPGA is not 5 V tolerant.

Current use of the four spare lines (the serial trio `USER_IO[0]/[1]/[3]` is
above):

| Pin | MiSTer | Direction | Use |
|---|---|---|---|
| `USER_IO[5]` | IO10 / DSR (AF15) | output | **500 kHz clock out** for the future front-panel board: `clk_sys`/100 square wave while `FP_LIVE` = 0 (today); with `FP_LIVE` = 1 the panel switch interface (`ssp/rtl/fp_capture.v`) sends framed bursts instead (72 pulses at 500 kHz, then 40 µs released, for the board's latch one-shot). The port is open-drain in the framework (`sys_top.v`): fabric 0 drives low, fabric 1 releases the pin — the high half-cycle is held by the FPGA's weak internal pull-up (~30 kΩ), so a stiff pull-up on the target board is recommended for long cables. Requires board DIP **SW[1] OFF** (on = the pin carries HDMI LRCLK). |
| `USER_IO[4]` | IO11 / DTR (AG16) | input | Switch-shift-register serial data **in** from the front-panel board (sync'd into `clk_sys` in `MrZ80.sv` as `user_sw_sr_in`), read by `fp_capture` -- ignored while `FP_LIVE` = 0, and while the SSP's virtual panel (monitor `PANEL ON`) stands in for the board. A frame counts only with the board's signature bits (frame bits 71:68 = 0101) and no lever reading both ways, so a missing board (the line floats high) reads as no panel. Also requires SW[1] OFF. |
| `USER_IO[2]` | IO13 / RTS (AH12) | output | serial RTS (flow control) |
| `USER_IO[6]` | IO8 / IO6 (AF17) | output | front-panel WS2812 LED string |

#### FT232 USB-to-serial cable

| Wire | Name | MiSTer USB IO |
|---|---|---|
| Red | 5V | N/C |
| Black | GND | GND |
| White | RXD | 2 |
| Green | TXD | 3 |
| Yellow | RTS | 7 |
| Blue | CTS | 8 |

#### Linux command line

1. Identify the UART device (usually `/dev/ttyS1` or `/dev/ttyUSB0`):

   ``` bash
   dmesg | grep tty
   ```

2. Access the serial terminal with `screen` or `minicom`:

   ``` bash
   screen /dev/ttyS1 115200
   ```

   Replace `/dev/ttyS1` with the correct device and adjust the baud rate.

3. Enable hardware flow control before `screen`:

   ``` bash
   stty -F /dev/ttyS1 crtscts
   ```

### Additional information

For more on console connections, see the official
[MiSTer Console Connection Guide](https://MiSTer-devel.github.io/MkDocs_MiSTer/advanced/console/).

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
| [`doc/OVERVIEW.md`](doc/OVERVIEW.md) | Technical tour: RomWBW/CP/M environment, OSD workflow, blinkenlights, CamelFORTH diagnostics, SSP monitor |
| [`HARDWARE.md`](HARDWARE.md) | Memory map, full I/O port map, boot/reset behaviour, SD-card board options, SSP monitor summary, custom instructions |
| [`doc/ARCHITECTURE.md`](doc/ARCHITECTURE.md) | The machine in one block diagram, with the port map |
| [`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md) | Front-panel subsystem user guide / datasheet |
| [`doc/SIGNAL-CAPTURES.md`](doc/SIGNAL-CAPTURES.md) | Which front-panel LED shows which signal |
| [`doc/DAZZLER.md`](doc/DAZZLER.md) | The Cromemco Dazzler colour-graphics page |
| [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md) | CamelFORTH word glossary |
| [`doc/BASIC.md`](doc/BASIC.md) | Legacy BASIC keyword reference and examples |

For people working on it:

| Where | Contents |
|-------|----------|
| [`doc/BUILDING.md`](doc/BUILDING.md) | Building the distribution and deploying it to a MiSTer |
| [`AGENTS.md`](AGENTS.md) | Contributor guide (structure, build, toolchain, repository rules) |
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
