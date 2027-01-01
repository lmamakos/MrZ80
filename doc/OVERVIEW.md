# MrZ80 — A Technical Tour for Users

*The machine, the software, and the experience of running RomWBW, CP/M and
Z80 assembly — plus a Forth-powered debug monitor — on a MiSTer FPGA.*

This document is for the people who will actually sit down in front of a
MrZ80: CP/M application users, Z80 assembly programmers, and anyone curious
about what a 1970s microcomputer looks like when it is rebuilt with 2020s
silicon technology and the rulebook of "what fits on the board" is thrown
away. It is a tour, not a reference — the full register-level detail lives
in [`HARDWARE.md`](../HARDWARE.md) and the linked documents cited at the end.

---

## 1. What is the MrZ80?

MrZ80 is a Z-80-based microcomputer that lives entirely inside the FPGA on a
**MiSTer** board (Cyclone V `5CSEBA6U23I7`, the same silicon as the
Terasic DE10-Nano). It descends from Grant Searle's MultiComp, but has been
rebuilt around two deliberate goals:

1. **Host RomWBW** — Wayne Warthen's ROM firmware, HBIOS driver layer and
   multi-boot environment for Z-80 hardware, which boots CP/M 2.2, CP/M 3.0,
   ZSDOS, the Z-System/ZPM3 environment, CamelFORTH and other operating
   systems from one firmware image. This drove the removal of MultiComp's
   non-Z-80 CPUs and the addition of a banked-memory MMU.
2. **"Maximum Blinkenlights"** — take the IMSAI 8080 control-panel motif to
   its logical, over-the-top conclusion. In an FPGA, every internal signal of
   the CPU is observable, so MrZ80 drives **256 addressable RGB LEDs** with
   the live state of the *entire machine*: both buses, and every register of
   the CPU including the shadow banks.

Around those two goals sits a complete, practical microcomputer: 128 MB of
SDRAM, an 80×25 color VT220-class terminal that is a Tektronix 4014 as well, hardware serial, SD-card and
disk-image storage, a DS12887 clock/calendar, free-running microsecond- and
millisecond-resolution counters, hardware performance counters that show where a
program's time goes, a programmable interval timer and interrupt
source, two AY-3-8910/YM2149 sound chips, full-color bitmap graphics, a Cromemco
Dazzler color graphics page, a TMS9918A video chip with sprites, joysticks, a floating point unit, a bootable ANS Forth, and an embedded RISC-V "system
support processor" running Forth that gives the machine a PDP-11-ODT-style debug console with
breakpoints, single-step, an instruction history and a virtual front panel. And
none of this fills the chip: it occupies about three quarters of the
FPGA's logic, which matters when we talk about room to grow (§8).  The whole thing on one page is
the block diagram in [`doc/ARCHITECTURE.md`](ARCHITECTURE.md).

### The CPU and memory in one paragraph

A single **T80** Z-80-compatible core runs at **25 MHz**, or at 16.7 or 10 MHz
if the OSD says so (the FPGA generates a clock-enable pulse one cycle in two,
three or five from its 50 MHz system clock, so the CPU sees true Z80 T-states). It sits on a banked memory system:

* **128 MB of SDRAM** — main RAM, physical addresses `0x0000000`–`0x7FFFFFF`,
  at essentially block-RAM speed (§8); above 10 MHz with the help of an 8 KB cache.
* **64 KB of on-FPGA block RAM** — the fastest memory in the machine, at
  physical `0x8000000`; the OSD can load a boot image straight into it, and it holds
  the frame buffer of the bitmap graphics page and the video memory of the TMS9918A.
* **3 MB of the MiSTer board's own DDR3 memory**, which Linux leaves free: the terminal keeps its text, its scrollback and its
  Tektronix 4014 frame buffer there. The Z-80 does not see this memory, and loses nothing to it
  ([`HARDWARE.md`](../HARDWARE.md#ddr3-memory)).
* An **MMU** (compatible with the RomWBW **Z2** platform) maps four 16 KB
  frames anywhere in the resulting 28-bit / 256 MB physical address space.
  The Z80's 64 KB logical address space is thus four live pages over a
  quarter-gigabyte address space — exactly the banked model RomWBW expects.

The MMU is programmed from Z80 I/O ports `$B0`–`$BF`: four frame-low bytes,
four frame-high bytes, and a **direct-access window** — a 28-bit physical
address pointer port plus a data port that auto-increments after every read or
write. That last port deserves applause: `INIR`/`OTIR` through it becomes a
block-move instruction for the whole 128 MB of RAM, which is how the Forth
block device and RomWBW's bank-to-bank copies work (§9).

---

## 2. The CP/M peripheral environment

If you write CP/M applications or bare-metal Z80 assembly, this is the I/O
world you program against. Every device is a chip-select in I/O space, and
`HARDWARE.md` keeps the authoritative map; here is the flavor of it:

| Ports | Device | What it is |
|-------|--------|-----------|
| `$0E`–`$0F` | Cromemco Dazzler | Color graphics: `$0E` enables the display and sets its base address, `$0F` sets the format. Your writes into the display window are snooped from the memory bus, so there is no DMA and no wait state (`doc/DAZZLER.md`). |
| `$18`–`$1F` | Joysticks | Two of the MiSTer's game controllers, as Cromemco's JS-1 consoles on a D+7A board. |
| `$50`–`$51` | PSG 1 | AY-3-8910/YM2149 sound chip: `$50` register select, `$51` data (RomWBW's Coleco layout, so `TUNE.COM` plays). |
| `$60`, `$68` | PSG 2 | A second chip for two-chip players: `$68` select, `$60` data. Both feed a stereo mixer with OSD Mono/ABC/ACB panning. |
| `$70`–`$71` | DS12887 clock/calendar | AT-style index/data pair: time, date, day-of-week, alarms and 112 bytes of general-purpose RAM. Time is seeded from the MiSTer Linux host at power-up, so the clock is always valid. Software may then take over. |
| `$80`–`$81` | Video text terminal | 80×25 VT220-class terminal: 256 colors, text attributes, scroll regions, line and character editing, 458 lines of scrollback; also a Tektronix 4014 that draws lines on a second screen; keyboard arrives as if from a serial line (see §3). 6850-ACIA programming model. |
| `$82`–`$83` | Serial port | The serial console. Also 6850-style: status/data, `RXRDY`/`TXDONE` handshake. |
| `$84`–`$85` | Second serial port | The same again. One of the two goes to the MiSTer's Linux (`/dev/ttyS1`), the other to TTL pins on the USER connector, and the OSD says which one is at `$82`. |
| `$88`–`$8F` | SPI SD card | Talks to the physical SD socket on the I/O board. 512-byte blocks, SDHC addressing, and a command that reads the card's capacity. |
| `$90`–`$97` | HPS block device | A disk-image file on the MiSTer Linux side, mounted from the OSD. Same register layout as the SD controller *plus* size registers, and it lets you move a whole sector with `INIR`/`OTIR` because its ready flag stays asserted for the block. Hot-mountable while running. |
| `$98`–`$99` | TMS9918A | The video chip of the MSX and the ColecoVision, with sprites, at the ports it has in an MSX and in RCBus systems. Its memory is in the on-chip RAM, shared with the bitmap graphics; the one turned on last is shown (`HARDWARE.md`). |
| `$A0`–`$A7` | Front panel | Brightness, LED mapping, colors, lamp model, profile select for the blinkenlights (§4). |
| `$A8`–`$AF` | Title line indicators | Which front-panel signals the 16 indicators at the top of the screen show; at first, the byte written to `$FF` and the cache's hits and misses. |
| `$B0`–`$BF` | MMU | Frame mapping + direct physical-access port (§1). |
| `$C0`–`$CF` | Benchmark timers | Free-running 32-bit **microsecond and millisecond** counters that run from the moment the core is loaded and carry on through every CPU reset. (Loading the core again starts them from zero.) Four snapshot channels so your program and a monitor can time things simultaneously without corrupting each other. |
| `$D0`–`$D7` | Interval timer | A programmable millisecond timer (1–65535 ms, periodic or one-shot) and one of the five sources of the Z80 `INT` pin. `$D4` latches and reads a 32-bit count of elapsed intervals, least significant byte first. RomWBW uses it as its 50 Hz system tick (§9). |
| `$D8` | CPU speed | 10, 16.7 or 25 MHz. |
| `$D9` | Performance counters | Twelve 64-bit counts of what the CPU does: cache hits and misses, T-states, instructions, I/O operations, wait states, interrupts. They run all the time, cost nothing, and are read in one `INIR`. |
| `$DA`–`$DB` | Floating point unit | IEEE single precision, and North Star's decimal format with 2 to 14 digits (`doc/FLOATING_POINT.md`). |
| `$DC`–`$DF` | Bitmap graphics | A 320×200 or 320×180 display with 256 colors in the on-chip RAM: `$DC` shows it, `$DD` tells when a frame ends, `$DE` scrolls it (`doc/GRAPHICS.md`). |
| `$F8`–`$FF` | Front-panel sense ports and output latches | **Read:** the panel's 32 toggle switches at `$FC`–`$FF` and the encoder cursor at `$FB`. Every port reads 0 until a panel board (or the SSP's virtual panel, §6) is present. **Write `$FF`:** an IMSAI-style 8-bit output latch that feeds the LED panel and the indicators at the top of the screen; `OUT ($FF),A` and the lights show your byte. **Write `$F8`–`$FE`:** seven more latches of the same kind, which a panel profile or the indicators can show. |

Four details programmers will care about:

* **Two independent block devices.** The physical SD socket and the mounted
  image can both be in service at once — two "drives" of genuinely different
  provenance — and neither can disturb the other's hardware.
* **Time, at every resolution.** The RTC gives wall-clock date and time; the
  benchmark timers give elapsed time at **microsecond and millisecond**
  resolution, monotonic from the moment the FPGA is configured, on four
  independent snapshot channels. Write to any port of a channel to latch it,
  read the four bytes back little-endian, idempotently; elapsed time is
  `end − start` mod 2³². The µs counter rolls after ~71.6 minutes, plenty.
* **A profiler built into the hardware.** A timer says how long your code took;
  the twelve counters at `$D9` say why. They count cache hits and misses, T-states,
  wait states, instructions, I/O operations and interrupts, all the time and at no
  cost to the program. One `OUT` copies all twelve at the same instant and one `INIR`
  reads them, so you subtract two readings to measure what lies between. They are 64
  bits wide, so they will not roll over in your lifetime, and a CPU reset leaves them
  alone. Forth has words for them (§5), and the SSP can measure a program that knows
  nothing about them (§6).
* **Color on the console.** The video terminal is an ANSI device: escape
  sequences for SGR color, cursor addressing and erasure, so CP/M software can
  be as vivid (or as WordStar-shaped) as you like. And because the terminal
  emulator is a state machine in the FPGA fabric rather than fixed silicon,
  extending its repertoire is a weekend of HDL, not a hardware mod.

### Graphics, three times over

A program that wants graphics has three displays to choose from. Each of them takes the place
of the terminal while it is on. The terminal goes on working underneath and comes back as
it was. (Line drawings are the terminal's own business: it is a Tektronix 4014, too, see §3.)

**The Dazzler** is the period piece: Cromemco's 1976 color board, for software that
already knows it. It trades detail for color: 32×32 or 64×64 squares, each in any of 16
colors, or 128×128 squares that are only on or off, in one color for the whole display.

**The bitmap page** is what you might have wished for instead. The Dazzler's display is a bitmap
too, but a very coarse one; this one has 320×200 or 320×180 square
pixels, each with its own choice of 256 colors, and one byte for each pixel. What makes it
pleasant to program:

* **The display is memory-mapped.** It is in the 64 KB of on-chip RAM, so the MMU maps it into the
  Z-80's address space 16 KB at a time, and `LD (HL),A` sets a pixel. Each 16 KB page holds
  51 complete rows, so no row is ever split between two pages.
* **Drawing never waits.** The RAM has two ports. The video hardware reads through one of
  them and the Z-80 has the other to itself, so there are no wait states, no snow on the
  screen and no reserved moments for drawing.
* **Scrolling is one `OUT`.** Port `$DE` says which row of the memory is at the top, and
  after the last row comes the first again. To scroll, draw the new line where it cannot be
  seen yet, then change one number.
* **Changes are clean.** A new setting takes effect between two frames, never in the middle
  of one, and port `$DD` tells a program when that moment comes, 60 times a second.

The limit is the Z-80 itself. A full screen of 320×200 is 64,000 bytes, about as much as the
whole memory of an S-100 machine, and at 25 MHz even `LDIR` needs 54 ms to fill it: about three
frames. Full-screen video is out of reach, but redrawing only what changed works well.

`GLIFE!`, Conway's Life in CamelFORTH, does that. It has 160×100 cells and draws a birth in
green, a death in red and a cell that lives on in gray. With its inner loops in machine code
it makes 5 to 10 generations a second. The same program entirely in Forth, `FLIFE!`, is there
to compare. `GFXDEMO` shows the colors and the scrolling, and `MZSHOW` shows a PNG image
from CP/M. [`doc/GRAPHICS.md`](GRAPHICS.md) is the programming guide, with a complete example.

**The TMS9918A** is the one other retrocomputers have: Texas Instruments' video chip, known
from the MSX, the ColecoVision and the TI-99/4A. It makes its 256×192 display from tiles, in 15
colors, and moves 32 sprites over it without any redrawing. Its ports, `$98` and `$99`, are the
same as in the MSX and in RCBus and RC2014 systems with such a video board, so a CP/M program
that uses the chip there finds it here. Unlike the real chip, it never makes the Z-80 wait
between two accesses. It shares its memory with the bitmap page, so use one of the two at a
time. `TMSDEMO` shows its colors and sprites, and `WASTENOT` is a game that plays itself in all four of
its display modes; [`HARDWARE.md`](../HARDWARE.md) has the registers and
the list of compatible machines.

**A joystick** was an accessory in the S-100 world, too. Cromemco sold the JS-1 console for playing games on
the Dazzler, connected through the analog inputs of its D+7A board. Here two of the MiSTer's
game controllers take its place, at the same ports.

**Floating point** hardware existed as well: North Star's FPB-A board did decimal arithmetic for its BASIC. The unit
here has the board's decimal format and commands, behind two I/O ports instead of in the middle of the memory,
and adds IEEE single precision. It finishes most calculations within a few instructions of the Z-80.

`LANDER` in CamelFORTH uses all of this at once. It is a lunar lander whose flight is calculated in floating
point from the time the millisecond counter shows, so gravity is right at any number of frames per second.

### Writing and loading your own code

As a CP/M user you transfer `.COM` files the traditional way (serial, or by
populating the disk image on your PC with `cpmtools` — `cpmls`/`cpmcp` — and
mounting it in the OSD). As a bare-metal Z80 programmer, MrZ80 is even more
welcoming: any `.BIN` file is a bootable ROM. Assemble your code to load at
`$0000`, copy it to the SD card on the MiSTer, pick it as the **Boot Rom
Image**, and the machine *is* your program from the first instruction — no
EPROM burner required. (The repo itself builds its Z-80 software with the
MACRO-80-compatible `um80`/`ul80` toolchain; see `doc/BUILDING.md` if you want
to reproduce those builds exactly.)

---

## 3. The user experience: the OSD, and why it exists

MrZ80 hardware has no knobs, DIP switches, or drive bays — it is a circuit
board inside an FPGA. The MiSTer platform therefore provides a standard
**On-Screen Display (OSD)**: a menu drawn over the video output, generated not
by the core but by the board's resident **ARM SoC running Linux** (the "HPS").
Each FPGA core describes its menu as data; MiSTer draws it, persists the
settings, and hands the core a status word. This is why configuration that in
1978 would have been jumper blocks and rotary switches — baud rate, which
serial port is live, which disk is mounted — is an OSD menu item here, saved
between sessions and re-applied automatically at power-up. It also means the
core can offer conveniences the original hardware never dreamed of: mounting a
disk image while the machine runs, or overriding the LED display without the
CPU ever noticing.

The MrZ80 OSD menu, and what it means:

* **Boot Rom Image** (`.BIN`/`.ROM`) — the machine has **no boot ROM at all**.
  The Z80 sits in reset until the HPS streams the file you pick into SDRAM at
  address 0; then it is released and runs your "ROM". This single mechanism
  makes *everything* swappable: a RomWBW ROM, the
  standalone CamelFORTH kernel, or Grant Searle's classic BASIC/monitor.
* **Boot Load Target** (`SDRAM` / `Block RAM`) — where that image lands: SDRAM
  at address 0 as usual, or the 64 KB of on-FPGA block RAM for a run at the
  machine's fastest memory. Manual picks only; a sticky auto-load uses SDRAM.
* **"Sticky" selections** — the file you chose is remembered and auto-loaded
  on every core start, so the machine boots into your OS like a real computer.
  (If a sticky image ever hangs the system, open the file picker and press
  **Backspace** — a little hatch MiSTer doesn't advertise — to clear the saved
  selection.)
* **8MB Disk Image** (`.RAM` or `.DSK`) — streams an image into the top 8 MB of SDRAM,
  where it becomes a RAM disk (also used for Forth blocks, §5).
* **SD card image** (`.IMG`) — mounts a disk image on
  the HPS block device (`$90`); you can swap images at any time — an in-flight
  transfer simply aborts.
* **CPU Speed** (25 / 16.7 / 10 MHz) — the Z-80's clock, at once
* **Serial at $82 / Baud Rate / Flow Control** — which serial port is the usual console: the one to
  the MiSTer's Linux (`/dev/ttyS1`) or the hardware UART on the USER connector. The other one
  stays available at `$84`. 2400–115200; optional
  RTS/CTS. *Remember the USER port is 3.3 V TTL — the FPGA is not 5 V
  tolerant.*
* **Front Panel Profiles** (`.FPP`) and **Panel Profile** — load and
  live-select the blinkenlights maps (§4).
* **Panel Lamps** — Software (the Z80's choice at `$A4`), Snapshot, LED
  or Incandescent: how the blinkenlights render signal activity (§4).
* **SSP Enable / Serial Escape / SSP Console / Enter SSP Monitor / Reset
  SSP** — enable and use the embedded debug console (§6), on the serial port or
  on its own screen with the keyboard. **SSP Monitor ROM** (`.MRZ`) loads a new
  monitor firmware image without touching the running Z80.
* **SSP Source File / SSP Autoload** — a file of your own Forth words for the
  monitor, compiled on demand or every time the monitor starts (§6).
* **PSG Stereo** (Mono / ABC / ACB) — how the six sound channels are spread between
  left and right.
* **Graphics Device** (Auto / Bitmap / TMS9918A / Off) — which of the color displays programs can use. Off brings
  back the terminal if a program has left its graphics on the screen.
* **Terminal Width / Rows / Type, Title Line, Backspace Key, Terminal Bell** — the size of the text screen
  (80 or 132 columns, 24, 25 or 27 rows), the line at the top with a title and 16
  indicators, PC or VT220 behaviour, what
  Backspace sends, and whether the bell sounds.
* **Tektronix Speed / Erase Flash** — how fast the terminal's Tektronix 4014 draws, and what an erase of its
  screen looks like.
* **ESP Link** — a loopback test for a future expansion board. Leave it
  Off.
* **Reset** — restarts the loaded image (SDRAM contents survive). A **hard**
  reset (the framework Reset) discards the loaded boot image; OSD Reset
  doesn't. Rule of thumb: *OSD Reset restarts the software; hard reset removes
  it.*

The console you type into is a choice: the easy route is to SSH into the
MiSTer and run `screen /dev/ttyS1 115200,crtscts` there; the purist route is a USB-serial adapter on the USER
connector with real handshake lines. Meanwhile the **HDMI 80×25 color
terminal** works independently — the MiSTer framework takes your USB keyboard
and the core's terminal turns its key events into characters, so the machine has a "screen and keyboard" even though neither
is physically attached to the core. Under RomWBW all are consoles at once: the
serial port at `$82` is unit 0, the screen and keyboard unit 1, the other serial port unit 2, and a key pressed on
any of them at the boot loader prompt takes the console there. The arrow, Home/End,
Page and function keys send the usual VT100/xterm sequences.

**When it scrolled past too fast.** The terminal keeps the last 458 lines that left the
top of the screen, 18 screens of them, in both widths and with their colors. **Shift-Page Up** and **Shift-Page Down** move
through them half a screen at a time, **Shift-Up** and **Shift-Down** line by line, and
**Ctrl-Shift-Page Up** goes straight to the oldest. They are in the MiSTer board's DDR3 memory, as the
screen itself is, and take nothing from the Z-80. The title line says how far back you are, the program carries on meanwhile, and any other
key returns to the live screen. It works under every operating system, because the
terminal does it and the software never knows. The SSP monitor's screen (§6) keeps 48
lines of its own.

**Line graphics, 1974 style.** The same terminal is a Tektronix 4014: after `ESC [ ? 38 h` it draws lines on a
second screen of 1,024 × 780 dots, which glow and then settle, as on the original's storage tube, until the
whole screen is erased with a flash. A crosshair, moved with the mouse, lets a program ask for
a place on the display. **Shift-Home** shows the graphics or the text, and neither disturbs the other. The 4014's frame buffer is in the
MiSTer board's DDR3 memory, so it takes nothing from the Z-80. `TEKDEMO` on the utilities disk shows it all
(`USER.md` §6.4).

### Booting

The boot path is short: the core loads, the Boot Rom Image streams in (the one it
remembers, or the one you pick), the core waits three seconds in case more files are
coming, and the Z80 starts running it.

With `MRZ80_std.rom` that means **RomWBW**: one ROM that starts CP/M 2.2 and 3.0,
ZSDOS, the Z-System, CamelFORTH and others from its loader menu (§9). Or pick
something simpler: the CamelFORTH kernel, the BASIC/monitor, or a program of your
own.

---

## 4. Maximum Blinkenlights

The IMSAI 8080 front panel — rows of lamps for address, data and status, a
bank of toggle switches — is the ur-image of the microcomputer age. It was
always a compromise: you could probe a few bus wires because that's all the
edge connector and your patience allowed.

MrZ80 asks: *what if the CPU lives in an FPGA, and every internal signal is
already visible?* Its answer is a strip of **256 WS2812/SK6812 RGB LEDs driven
from a single FPGA pin** (the MiSTer USER header), refreshed 75 times a
second, each LED independently colored and independently mapped to *any* bit of
the machine. Every one of those bits is sampled continuously, about 130,000
times a second, and each lamp glows in proportion to how much of the time its
signal is true, just as a lamp wired straight to the signal would.

What the LED string can show, straight out of the shipped core:

* The **address bus** (16 bits) and **data bus** (8 bits).
* **Every T80 register — all 192 bits of it**: `A F B C D E H L`, the entire
  **shadow bank** `A' F' B' C' D' E' H' L'`, `IX`, `IY`, `PC`, and `SP`. You
  can literally watch `EXX` flip banks, or see `SP` breathe as calls and
  returns run.
* The MMU's **28-bit physical address** — logical banking made visible.
* CPU **control signals**: `/WR` `/RD` `/INT` `/NMI` `/M1` `/HALT` `/BUSRQ`…
* An IMSAI-style **8-bit output latch** at port `$FF`, because such a panel isn't
  complete without a byte you drive yourself, and seven more at `$F8`–`$FE`.
* The **memory cache**: read hits, read misses, write hits and write misses.

**Watch the cache work.** Those four cache signals need no LED strip: they are also
on the screen, among the 16 indicators in the title line, just left of the byte at
`$FF`. Every event lights its lamp for the same 100 ns, so the brightness of the four
shows their true proportions. A tight loop is nearly all read hits; a program that
wanders through memory makes the miss lamp glow. At 10 MHz the cache is off, and so
are they.

**Choose the kind of lamp.** How a signal's activity turns into light is
selectable, from software (port `$A4`) or live from the OSD item **Front Panel
Lamps**:

* **LED** (the default): brightness follows the signal's duty cycle, so the
  low address lines of a running program sit at a steady half glow and a
  rarely asserted line is faint, the way LEDs on a real panel look.
* **Incandescent**: the same duty cycle drives a little thermal model of a
  filament. Lamps warm up over a few tens of milliseconds, fade out more
  slowly, and barely glow at low power, the look of a vintage panel with
  bulbs.
* **Snapshot**: each lamp is fully on or off from one sample per frame, for a
  crisp register-dump look.

Bus strobes last microseconds, too brief to register even as a duty cycle.
So the capture hardware
**stretches** selected pulses: a `/RD` or `/WR` glows for about 50 ms, long
enough to see, and so do four interrupt lamps (the interval timer's request,
the two UARTs' interrupt outputs, and `INT` as the CPU sees it). Reading memory
makes the data lamps shimmer with your program's traffic; a HALT lights the
halt lamp. (RomWBW ticks the timer every 20 ms, faster than the hold, so its
interrupt lamps simply glow while it runs.) This is honest instrumentation, at
blinky-light speed.

Programmatic control lives at `$A0`–`$A7`: global brightness (classic `scale8`
dimming — these LEDs can be *blinding*), a streaming port that programs each
LED's ON and OFF color (OFF is usually a dim glow, not dark, so a zeroed
register still breathes faintly), a 256-entry mapping table per profile, and a
framebuffer mode for software that just wants to paint, with its own colors so
that painting leaves the profiles alone. There are **8
profiles** — one can paint the registers, another the buses, another your
telemetry — switched instantly from software, or **live from the OSD** in a way
that is completely invisible to the running program (port `$A7` reads back what
the Z80 wrote, not what the human overrode to).

Profiles are authored in **YAML** — you name the signals (`ADDR`, `DATA`,
`REG_AF`, `PC`, `STROBES`…) and give per-signal colors — and the
`fpprofile.py` tool bakes them into a 16,400-byte `.FPP` file mounted from the
OSD. Your register map is
a *software* artifact now. Dream it, edit the YAML, re-mount, and the panel
physically re-interprets the machine.

**The other half: switches.** The IMSAI ritual needs toggles as well as lamps,
and the core side of that is built: a switch interface that scans **32 toggle
switches** (dual personality: panel inputs *and* classic sense switches
readable by your Z80 code at `$FC`–`$FF`), two-way function levers for
EXAMINE/DEPOSIT/RUN/STOP/STEP and the rest, a rotary encoder, and a hardware
**panel engine** that executes Reset, Step, Examine and Deposit *in the FPGA
itself*, so the panel works even if the monitor firmware (§6) is absent or
hung. What does not exist yet is the **board** that connects it all to the
MiSTer's USER header (§8). Until then the SSP's **virtual front
panel** (the monitor's `PANEL` command, §6) stands in for the board and is
scanned by the real switch interface, so you can flick levers and set toggles
from the console and watch the engine and your Z80 programs react.

---

## 5. CamelFORTH: an ANS Forth that boots like an operating system

MrZ80 ships a port of the classic **CamelFORTH** for the Z-80, and treats it
as a first-class citizen of the system rather than just another program. It
runs three ways, from the same dictionary:

* **Under CP/M** — `CAMELF`, a normal `.COM` application, with its blocks in an ordinary
  CP/M file.
* **From RomWBW's boot menu** — press `F`. It is in the ROM with its library, and needs no
  disk.
* **Standalone, on bare metal** — a bootable `.BIN` with no OS at all: direct
  ACIA I/O, direct memory, and *you* own the machine. This is where it stops
  being merely a programming environment and becomes the **diagnostic and
  exploration monitor** for the hardware.

Boot the standalone kernel from the OSD, press the space bar on the serial
terminal or the keyboard to say which is the console, and you have a full ANS
Forth REPL there within a blink. Because Forth is live on the bare hardware,
diagnostics are one line long:

* `PC@` / `PC!` expose raw `IN`/`OUT` port access — poke the RTC, snapshot
  the benchmark timers, write the LED latch at `$FF` and watch the panel.
* `MS@` / `US@` return the monotonic millisecond/microsecond hardware counters
  as 32-bit doubles — real timing measurements, not a software tick.
* `@` `C@` `!` `C!` roam the four mapped frames; the MMU direct-access pointer
  lets you walk all 128 MB of physical SDRAM; and the block package loads
  **1 KB Forth blocks straight out of the OSD-loaded 8 MB RAM disk** — code,
  saved state, and a screen editor live in a block device you can refill from
  your PC in seconds.
* The library that ships in those blocks has line and full-screen **editors**,
  `DUMP`/`DUMPW` hex dumps, a benchmark suite (`timed`, `utimed`, `times`,
  `bench`) that measures the machine with its own hardware timers, Conway's
  **Life** on the Dazzler or in the bitmap graphics (§2), and **`DISASM`** — a full Z-80 disassembler (`HEX 100 10 DISASM`) that
  even decodes the custom instructions below. It is the same source the SSP
  monitor's `U` command uses (see §6).
* The **performance counters** have words too. Load them with `perf`, then put
  `PERF-START` and `PERF-STOP` around the code you wonder about:

  ```
  ok : T PERF-START 1000 0 DO I DROP LOOP PERF-STOP ;
  ok T
  Cache read hits              68039    94.4%
  Cache read misses             4004
  Cache write hits              4008   100.0%
  Cache write misses               0
  T-states                    313371
  Instructions                 30023
  I/O reads                        0
  I/O writes                       0
  Wait T-states                16165
  50 MHz clocks               626742
  M1 cycles                    43028
  Interrupts                       0
  ```

  That is real output, at 25 MHz, with the cost of the measurement itself taken off.
  The loop took 626,742 clocks of 20 ns, or 12.5 ms, and 94.4 % of its reads came from
  the cache. Waiting for memory took about 5 % of the time.

  Use `PERF-LAP` in place of `PERF-STOP` to collect many runs, and `.PERF-LAPS` shows
  the average, the least and the most of each. Interrupts that arrive meanwhile are
  counted, as they are part of what your program really experiences.

The `MrZ80-CamelFORTH` launcher sets all this up. Type `INIT` for
the utilities and block system, then `disasm`, `see` or `screen` to load the
disassembler, the decompiler or the full-screen editor. Three tools then cover
"what is this machine doing": `SEE` reads a Forth definition back as source,
`DISASM` disassembles the machine code underneath it, and the SSP's `U` (§6) does
the same from *outside*.

**Somewhere to keep your work.** Forth has its own disks. A Forth disk can be the
RAM disk, an image file mounted from the OSD (the launcher mounts an empty one,
`forth.img`) or a real SD card, divided into volumes of 8 MB. It holds classic
1 KB blocks and ordinary text files side by side, and `forthdisk.py` moves files
between it and your PC. The [user guide](../USER.md) §9.3 shows how, and
[`doc/FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) lists every word.

### Custom Z-80 instructions, forged for Forth

Here is the part that makes this core genuinely unusual: **the CPU itself was
modified to run Forth faster.** The T80 decoder implements instructions in
previously-undefined `ED`-prefixed slots — harmless NOPs on a stock Z-80, so
software that avoids them is untouched:

| Mnemonic | Encoding | Operation | T-states | Stock Z-80 equivalent |
|----------|----------|-----------|---------:|-----------------------|
| `F_NEXT` | `ED 92` | `PC ← (DE)`; `DE ← DE+2` | 14 | the Forth `NEXT` primitive: 7 instructions, 38 T |
| `PUSHIX rr` | `ED C5/D5/E5` | store BC/DE/HL at `IX−1,IX−2`; `IX ← IX−2` | 14 | 4 instructions, 58 T |
| `POPIX rr` | `ED C1/D1/E1` | load BC/DE/HL from `(IX)`; `IX ← IX+2` | 14 | 4 instructions, 58 T |
| `F_ENTER` | `ED 90 xx` | push DE on the `IX` stack; `DE ←` the word's body; then `F_NEXT` | 20 | a colon definition's code field and `ENTER`: 55 T |
| `F_DOVAR` | `ED 91 xx` | push BC; `BC ←` the word's body; then `F_NEXT` | 21 | a VARIABLE's code field and `DOVAR`: 60 T |

`F_NEXT` *is* the inner interpreter of a threaded Forth: one instruction that
fetches the next word's address and advances the instruction pointer.
`PUSHIX`/`POPIX` make `IX` a true return-stack pointer, which is exactly how
CamelFORTH organizes its return stack. `F_ENTER` and `F_DOVAR` go one step
further: they *are* the code field of a colon definition or a VARIABLE (the
CPU does not read the byte `xx`), so entering a word no longer costs a `CALL`
whose return address is popped straight back off. None of them disturb the
flags.

What does it buy? On the board, `F_NEXT` and the `IX` stack instructions made a
simple CamelFORTH loop about **30 % faster**, and `F_ENTER` and `F_DOVAR` then took a
further 12–13 % off the time of a Game of Life benchmark. All three versions, standalone, CP/M and RomWBW, use these
instructions. CamelFORTH wraps the encodings in macros, switched on together by the build define `CUSTOM`, so
one source builds for a stock Z-80 or for this core, and a kernel built with
them verifies at startup that the CPU really implements them. No *assembler*
knows these mnemonics — you emit `DB 0EDh,092h` like a pioneer, exactly as you
would have coded undocumented opcodes in 1979. The disassembler does know them,
and prints them by name (§6).

---

## 6. The SSP: ODT reborn on a RISC-V core

The **System Support Processor (SSP)** is the most ambitious piece of the
project: a second, complete soft CPU resident in the FPGA alongside the Z80 —
a **FemtoRV32** RV32IMC core running **Mecrisp-Quintus Forth** — whose whole
job is to know everything the Z80 is doing and let you interrogate it.

Why would you want that? Because MrZ80's designers grew up on the **ODT
consoles** of the 1970s: the PDP-11's `.` prompt, Intel's and IMSAI's
examine/deposit monitors. Type a letter and an address, and the machine shows
you memory; poke bytes; land the CPU wherever you like. MrZ80's SSP is that
experience, *improved in every dimension the FPGA makes possible*.

### Using it

1. Turn on **SSP Enable** on the OSD's **SSP Monitor** page (with it off, the subsystem is
   electrically indistinguishable from absent — the Z80 machine is untouched).
   Turn on **Serial Escape** if you want the keyboard hatch.
2. While CP/M (or anything else) runs, type **`^]`** on the serial console.
   The escape is recognized **in hardware** in the RX stream and consumed —
   the running software never sees the byte. (Or pick **Enter SSP Monitor** in
   the OSD; with **SSP Console** set to Video the monitor comes up on its own
   green-on-black screen with the keyboard, the Z80's screen put aside
   untouched until `G`, and the Z80 runs on.)
3. On the serial port the Z80 is parked **at an instruction boundary** — never mid-instruction:
   the CPU's own freeze logic grants the bus only where the next state is an
   M1 cycle, prefix-aware, honoring the EI shadow and completing interrupt
   acknowledges. The console silently hands over to the monitor:

```
MrZ80 SSP MONITOR  ? = HELP
.R
PC=00E9 SP=FFFE AF=0044 BC=0000 DE=0000 HL=00C3
IX=0000 IY=0000 AF'=0000 BC'=0000 DE'=0000 HL'=0000
I=00 R=07 IM=1 IFF=3
.
```

The command set is deliberately tiny and classic:

| Command | Function |
|---------|----------|
| `E [aaaa [n]]` | **Examine** — hex+ASCII dump; a bare `E` carries on where the last one stopped. Logical address by default, physical after `PHY` |
| `D [aaaa]` | **Deposit** — prompts with each address and its current byte; type a value to replace it, a bare CR to skip, `.` to end |
| `G [aaaa]` | **Go** — resume where you stopped, or start the Z80 at an arbitrary address via a hardware reset trampoline that injects `JP aaaa` at the reset vector |
| `R [name value]` | **Registers** — PC, SP, AF, BC, DE, HL, IX, IY, the whole shadow bank, I, R, interrupt mode and flip-flops; `R name value` sets one (`R PC 0100`, `R HL' 1234`, `R IM 2`), and a new `PC` takes a halted CPU out of HALT |
| `I aaaa` / `O aaaa dd` | **Input/Output** — master Z80 I/O ports while the CPU is parked |
| `MAP` | **MMU decode** — the four logical frames and the physical pages they point at |
| `S [n]` | **Single-step** — one line per instruction: `PC`, its bytes, the registers after the step and the **disassembled next instruction**; CR repeats; any key breaks out. `HALTED` when the CPU halts. |
| `T [n] [R]` | **Instruction history** — the last `n` (hex, default 16) instructions the Z80 executed, oldest first: back-count, logical and physical address, bytes and mnemonic; an instruction that repeats in place is one line with its count (`X1023`). `R` adds the registers `A F BC DE HL SP IX IY` at the start of each of the newest 1024 entries. `T CLEAR` / `T OFF` / `T ON`. Recorded in hardware (`ssp_hist`, 4096 entries), so nothing runs slower and the history is there after a crash or `RESET CPU` |
| `U [aaaa [n]]` | **Unassemble** — address, instruction bytes and Z-80 mnemonic, `n` instructions (default 16; a bare `U` carries on); `JR`/`DJNZ` show the target address; understands the custom instructions; any key breaks out. The decoder is the same source CamelFORTH uses (`forth/disasm/`) |
| `PHY` / `LOG` | Switch examine/deposit between the **28-bit physical** SDRAM view (up to 7-digit addresses, `0000000`–`7FFFFFF`) and the Z80's logical, MMU-translated view |
| `B [n aaaa [t] [word]]` / `BC [n]` | **Breakpoints** — four hardware slots. `B` lists them; `B n aaaa` sets slot `n` (0–3) at a logical address (translated through the current MMU map; physical after `PHY`), type `X` (stop *before* executing it, the default), `R` or `W` (stop *after* the instruction that read or wrote it). The hardware compares physical addresses, so the same logical address in another bank never matches. A hit parks the Z80 and hands you the console with `BREAK n T @ppppppp PC=aaaa`; `G` steps off the breakpoint and carries on. Name a Forth **hook word** last and a hit no longer stops you: the word is called with the slot, the access type (`BP-X`/`BP-R`/`BP-W`), the physical address, the PC and the address of the instruction that made the access, then the Z80 carries on with its console untouched. Count hits, log them, or call `BP-STOP` to drop into the monitor. `BC` clears one slot or all four |
| `PANEL ...` | **Virtual front panel** — a stand-in for the panel board. `PANEL ON`/`OFF` plugs it in; `PANEL SW xxxxxxxx` sets the 32 toggles; levers by name (`PANEL EXAMINE`, `EXNEXT`, `DEPOSIT`, `DEPNEXT`, `RUN`, `STOP`, `STEP`, `RESET CPU` …) or number (`F1+`, `F8-` …), each followed by the engine's result line; `PANEL ENC`, `PUSH` and `ESC` work the encoder and the escape toggle |
| `RESET CPU` | **Reset the Z80 only** — the CPU's own `/RESET` pin: it restarts at `$0000` with the MMU map, peripherals and memory exactly as they were. Needs the CPU parked |
| `RESET SYSTEM` | **Reset the whole core** (~1.3 ms), the monitor too — the same depth as the OSD **Reset** item. The boot image and SDRAM contents survive, so the loaded image restarts, and the front-panel profile goes back to its default; type the escape again to get the monitor back |
| `F` | Drop out of the ODT skin into the **raw Mecrisp Forth** that the monitor is written in |

Routine commands are one letter, and every command also answers to any unique
prefix of its name (`EX`, `STEP`, `PHYSICAL`); an ambiguous prefix lists the
candidates (`? RE: REGISTERS RESET`) instead of guessing. The two resets are
deliberately wordy — `RESET` must be spelled out, a target word is always
required (`RESET C` or `RESET S` at the shortest), and a typo gets a `?`, never
a reset.

That last one is the trick the PDP-11 never had: the monitor *is* Forth. The
ODT command layer is a friendly skin over a live, extensible RISC-V Forth
dictionary — you can define new commands on the console itself, in the same
keystrokes. The monitor also never *disturbs* what it watches (the design's
"state-neutral observation" invariant): registers come from side taps in the
T80, the MMU map is read back through the MMU's own ports (reading them has
no side effects), and physical memory access happens only while the Z80 is
parked, by a small client that borrows the SDRAM wiring for one transaction
at a time — it cannot even request the bus while the Z80 runs, and the Z80's
bus multiplexer is untouched. The Z80's own state, ports and MMU come back
bit-identical when you type `G`.

### A taste of it: physical memory and single-stepping

*(An illustrative session: the format is exactly what the monitor prints; the
contents come from a simulated machine.)*

```
.PHY
PHYSICAL (SDRAM, 28-BIT)
.E 2000000 10
2000000: 10 11 12 13 14 15 16 17 18 19 1A 1B 1C 1D 1E 1F  ................
.LOG
LOGICAL
.S 3
0100: C3 00 50 00 AF=005A BC=0000 DE=0000 HL=0000 SP=FFFE JP 5000h
5000: 21 00 80 7E AF=005A BC=0000 DE=0000 HL=0000 SP=FFFE LD HL, 8000h
5003: 7E 23 B7 20 AF=005A BC=0000 DE=0000 HL=8000 SP=FFFE LD A, (HL)
.U 5003 4
5003: 7E            LD A, (HL)
5004: 23            INC HL
5005: B7            OR A
5006: 20 FB         JR NZ, 5003h
```

`PHY` lets you look at — and patch — any byte of the 128 MB of SDRAM by its
true physical address, regardless of how the MMU currently maps the Z80's four
windows: handy for checking that a RomWBW bank swap put the bytes where you
meant. (The 64 KB of fast block RAM at `0x8000000` is reachable through the
Z80's logical view only; a physical address at or beyond `08000000` just gets a
`?`.) `S` retires one instruction at a time with a hardware one-shot — release,
wait for the CPU to actually leave the parked state, re-park at the next
boundary — and prints the next instruction's address, bytes and disassembly
plus the registers after the one that just ran, so a trace reads like a
listing. The interrupt line is masked for the whole sequence, so a clock tick
cannot hijack it. `U` lists code the same way without running anything.

### Breakpoint hooks: counting without stopping

A breakpoint normally stops you at the monitor. Name a Forth word as the last
argument of `B` and the hit calls that word instead; the Z80 then carries on
and its console is never touched. The classic use is a counter. Define the
word at the `F` prompt, then set the breakpoint:

```
F
0 variable hits
: tally  2drop 2drop drop  1 hits +!  hits @ 1000 = if bp-stop then ;
mon
PHY
B 0 0270100 X tally
G
```

The word is called as `( n type paddr pc by -- )`: the slot, the access type
(`BP-X`, `BP-R`, `BP-W`, or'd together), the physical address, the Z80's PC
and the address of the instruction that made the access. `tally` has no use
for them, so it drops all five, adds one to `hits`, and after a thousand hits
calls `BP-STOP`, which keeps the Z80 parked and gives you the monitor and a
normal `BREAK` line. Any time before that, `F` and `hits @ .` read the count
while the machine runs. `B` lists the slot with `HOOK tally`.
Under RomWBW, run `MZINFO` (§9) to get the physical address of the CP/M program
to put after `B 0`.

**What it costs the Z80.** Each hit parks the Z80 for the time the monitor
needs to read the hit, run the word, step the Z80 off an execute breakpoint and
release it. Measured in simulation, that is about **80 µs** per hit with an empty counting word.
Nothing is lost during the hold: the Z80 is simply not clocked, and a pending
interrupt stays pending. A hook on code that runs once per 20 ms RomWBW tick
costs about 0.4 %; on a tight loop it is a slowdown of whatever that loop's
period is plus 80 µs per pass, so a hook on an address hit tens of thousands of
times a second is no longer invisible. A heavier word costs more in proportion
(the monitor's Forth runs on a small RISC-V core), and a word that runs longer
than about 0.4 s trips the park watchdog.

**Measuring with hooks.** `BP-PERF-START` where a piece of code begins and `BP-PERF-LAP`
where it ends collect the performance counters of every pass; `.PERF-LAPS` at the `F`
prompt then shows the average, least and most cache misses, T-states, instructions and
so on, of a program that knows nothing about it ([`USER.md`](../USER.md) §12.3).

Hooks are served whether you are at the monitor's prompt, at the `F` prompt or have left
the monitor. Limits: `^]` is not recognised while the Z80 is parked, so on an address that
is hit almost continuously use the OSD **Enter SSP Monitor** item or have the
word call `BP-STOP`; **Reset SSP** turns hooked slots back into ordinary
breakpoints.

### One disassembler, two Forths

The disassembler behind `S` and `U` is a Z-80 decoder written in Forth — and
the very same source file also runs **on the Z-80 itself**, inside
CamelFORTH. Type `HEX 0 2 DISASM` at the standalone Forth prompt and the
Z-80 reads its own memory and decodes its own boot vector with a disassembler
that is itself running on that Z-80:

```
HEX 0 2 DISASM
0000: DI
0001: JP 008Dh
```

On the other side of the wall, the SSP's 32-bit RISC-V Forth runs the identical
text against the *parked* Z-80's memory — logical or physical, through the same
sequencer the `E` command uses. One source file, two cell sizes, two CPUs, two
Forths; a thin per-environment "port" supplies only the byte reader and the
output format, so a fix or a new instruction made once appears in both.

It knows the undocumented corners too (`IXH`/`IXL`, the `DDCB` register-copy
forms, the mirror encodings of `NEG`/`RETN`/`IM`) — and it knows this core's
custom instructions *by name*, which no stock disassembler can do. Here
is CamelFORTH's own `>R` on a custom-instruction kernel, as the monitor's `U`
shows it:

```
.U 31C 3
031C: ED C5         PUSHIX BC
031E: C1            POP BC
031F: ED 92         F_NEXT
```

Three instructions are the whole word: push the old top of stack onto the
return stack, pop the new one off the data stack, run the inner interpreter.
(The same `>R` on a stock Z-80 is twelve instructions.)

The disassembler is trusted because it is tested to the bone, not because it
looks right. A repeatable check (`make -C forth/disasm check`, six seconds)
disassembles **all 1,784 instruction encodings** — every base opcode, the full
`CB`, `ED`, `DD`, `FD` and `DDCB`/`FDCB` pages, negative displacements, stacked
prefixes — in CamelFORTH (under a Z-80 emulator, loaded from the real Forth
blocks) *and* in Mecrisp (under QEMU). Each line of output is then fed back to
a Z-80 assembler and must reproduce the original bytes, and the two Forths
must print **byte-for-byte identical text**. Deliberately breaking either the
decoder or the 16/32-bit portability makes the check fail, which is the point.

### Adding your own tools

The monitor is itself a Forth program, and you can add to it in two ways:

* **Load source from a file.** Write your words in a text file, pick it with the
  OSD's **SSP Source File**, then type `F` and `0 LOADT`. Turn on **SSP Autoload** to
  have it loaded every time. [`SSP_MANUAL.md`](SSP_MANUAL.md) shows how, with the profiler as the example.
* **Build a new monitor.** The whole monitor is one Forth source file. A few minutes
  of building gives you a `.mrz` image to load with **SSP Monitor ROM**; the monitor
  restarts on it by itself, and the machine it is watching carries on throughout. No
  FPGA rebuild is needed. See [`doc/BUILDING.md`](BUILDING.md).

### Engineering underneath (because you'll appreciate it)

* **You are always in charge.** The way into the monitor is built in hardware, and
  works even if the monitor's software has crashed. If the monitor hangs with the
  Z80 stopped, the OSD's **Reset SSP** restarts it without touching the Z80 or its
  memory. Brief internal holds of the Z80 are cut off by a hardware watchdog.
* **Transparency by default.** Without the OSD's **Serial Escape**
  (`OM`), no byte value on the wire has special meaning — WordStar `^K`
  sequences and binary uploads are safe. Only an enabled, single configurable
  escape character (`ESC_CHAR`, default `^]`) triggers a hand-over; with `OM`
  off, the only way in left is deliberately picking **Enter SSP Monitor** in
  the OSD.
* **Interrupts held during stepping** so a 50 Hz clock tick can't hijack your
  trace; pending sources stay visible.
* **Instruction history (`T`):** a hardware ring records the address of every
  instruction the Z80 starts — logical and physical, with a repeat count so a
  waiting loop is one line — and, for the newest 1024, the registers
  (`A F BC DE HL SP IX IY`) as they were when it started. After a stop, a
  breakpoint or a crash you can see how the program got there, and `RESET CPU`
  does not erase it. It costs the CPU nothing: it is a passive copy of what the
  Z80's bus already shows.
* **Breakpoints (`B`):** four hardware slots comparing *physical* addresses, so
  banking cannot fool them. An execute breakpoint stops *before* the
  instruction runs: the hardware injects a self-loop at the matched opcode so
  `PC` is exactly the breakpoint. Read and write breakpoints stop just after
  the access.
* **Virtual front panel (`PANEL`):** the SSP writes switch positions into the
  same scanner the real board will use, so the panel engine, the Z80's sense
  ports and the `EXAMINE`/`DEPOSIT`/`STEP` behaviour can be exercised and
  demonstrated before the board exists.

---

## 7. What works, and what to watch for

Nearly everything in this tour has been run on real hardware: RomWBW and its
family of operating systems, all three consoles, every storage device, the clock and
timers, the sound chips, the color graphics, the Tektronix 4014, the LED panel, CamelFORTH, and the SSP monitor
with its breakpoints, instruction history and virtual panel.

A few things to know:

* **RomWBW is the way to run CP/M here.** The port has drivers for all the MrZ80's
  devices, and is well tested and reliable. The old CP/M boot image from the MultiComp
  days (`CPMBOOT.BIN`) is deprecated, and included for historical reasons only.
* **The switch panel is not a thing you can hold yet.** The LED strip works today;
  the board with the toggles, levers and encoder has not been built. The monitor's
  virtual panel stands in for it.
* **No analog video.** The SD socket shares its pins; use HDMI.
* **ESP Link** in the OSD is a test for a future expansion. Leave it off.

[`USER.md`](../USER.md) §16 and §17 have the troubleshooting guide and the full list
of limitations.

## 8. Room to grow

Headroom *is* a feature. The entire machine — CPU, MMU, SDRAM controller, terminal,
UARTs, front-panel engine, sound, and the whole SSP with its 4096-entry instruction
history — uses **31,165 of 41,910 ALMs, about 74 % of the FPGA's logic**, and 493 of
its 553 block-RAM units. New peripherals, whatever gets dreamed up
next: there's a place for it.

* **Memory for the next idea.** Of the MiSTer's DDR3, 256 MB are within the core's reach, and it uses 3. Moving the
  terminal's text there freed 28 block-RAM units and made its scrollback almost ten times as long.
* **Memory at full speed.** A clock-enabled CPU, waits released the cycle the data
  arrives, speculative reads and posted writes bring SDRAM to within **0.7 %** of
  on-chip block RAM: the CamelFORTH benchmark runs at effectively the same speed from
  either.
* **A real front-panel PCB.** Upcoming hardware design: a board that
  interfaces to the MiSTer's USER header, drives the 256-WS2812 light strip,
  and carries the toggle bank, function levers and encoder from §4's panel
  engine. The IMSAI reference becomes physical.
* **MuxLink, a serial expansion.** A designed (not yet built) multiplexed link
  to an ESP32-S3 over two USER-port pins at 1 Mbaud: four more 6850-style serial
  ports for RomWBW's ACIA driver, a block of GPIO, and a browser terminal and
  Wi-Fi management on the ESP32 side, with the Z80 machine unaffected when the
  ESP32 is absent. Only a loopback test of the link exists so
  far.
* **The monitor is just software.** It is Forth source built into a ROM image. A new
  one is a file, not an FPGA build: load it from the OSD, and the Z80 never notices.
* **Customization is the design idiom.** ANSI terminal emulation you can
  extend in the fabric, panel maps that are YAML data files, boot behavior and
  serial routing chosen in the OSD, the debugger written in an interactive
  Forth… On a machine whose hardware is reconfigurable by design, the line
  between user and designer is thin on purpose.

## 9. RomWBW on the MrZ80

RomWBW is the reason the MrZ80 has an MMU, so it deserves a section of its own. It
is Wayne Warthen's firmware for Z-80 machines: a hardware layer (HBIOS), a boot
loader, and a shelf full of operating systems that all run on top.

`MRZ80_std.rom` is a 512 KB image that you load with **Boot Rom Image** like any
other. It holds the HBIOS, the loader, some utilities and a 384 KB ROM disk. Above it
in SDRAM, RomWBW has 2 MB of banked RAM, most of which is a RAM disk.

What RomWBW does with the hardware:

| Device | Under RomWBW |
|--------|--------------|
| Serial port | Console unit 0, where it boots |
| Screen and keyboard | Console unit 1. Press the space bar twice on either one at the loader prompt and the console moves there |
| Mounted disk image | `MRZ80SD0`, a hard disk of up to 8 GB |
| SD card in the socket | `MRZ80SD1`. RomWBW reads the card's size and can use up to 1 TB of it |
| ROM and RAM disks | Two small drives that are always there |
| Clock | Date and time, set from the MiSTer |
| Interval timer | The 50 Hz system tick |
| First sound chip | RomWBW's sound driver; `TUNE.COM` plays music on it |
| LED latch at `$FF` | Shows boot progress and disk activity |

Memory moves between banks, which CP/M 3 does constantly, go through the MMU's
direct-access port and take less than half the time of RomWBW's standard method
(1992 against 4160 µs per KB).

### Programs written for this machine

A disk slice of MrZ80 programs comes with the distribution. [`USER.md`](../USER.md)
§9.2 explains how to mount it and lists every command. The short version:

**`MZINFO`** is the machine's own guided tour. By itself it shows the memory map and
where your program sits in physical memory:

```
A>MZINFO
RomWBW bank IDs: HBIOS bank 80h, user bank BEh (the TPA when a CP/M program runs)

MMU frames (read from ports B0h-B7h):
  Frame  Logical      Page  Physical   Bank
    0    0000-3FFF  009C  0270000   RAM bank BEh +0000h  (user bank)
    1    4000-7FFF  009D  0274000   RAM bank BEh +4000h  (user bank)
    2    8000-BFFF  009E  0278000   RAM bank BFh +0000h  (common)
    3    C000-FFFF  009F  027C000   RAM bank BFh +4000h  (common)

This program runs at 0100h in frame 0:
  physical 0270100  RAM bank BEh +0100h  (user bank)

To break on it from the SSP monitor (^] or OSD Enter SSP Monitor):
  PHY
  B 0 0270100 X
```

This solves a real puzzle. Breakpoints compare *physical* addresses, but the SSP
monitor translates a logical address through whatever map the Z80 happens to be
parked in, and under RomWBW that is often the HBIOS bank and not your program.
`MZINFO` prints the right address, and even the commands to type.

Its other commands report on the system (`SYS`), timers (`TIMER`), clock (`RTC`),
front panel (`PANEL`) and sound chips (`PSG`), or everything at once (`ALL`). It can
change things too: `PANEL BRIGHTNESS`, `PANEL PROFILE` and `PANEL LAMP` adjust the
LEDs, and `PSG TONE`, `MIX`, `PAN`, `MASTER` and `OFF` turn the prompt into a small
synthesizer.

**`RTTTL`** plays Nokia ringtones. `RTTTL MARIO` plays a file, and you can type a
tune straight onto the command line. A file can hold up to three voices, which play
in step on three channels. Timing comes from the hardware's millisecond counter, so
the tempo is right whatever else the machine is doing. **38 sample tunes** are
included, from the Nokia tune by way of *Star Wars* to Pachelbel's Canon.

**`MZSHOW`** shows a PNG image on the bitmap page. Four come with it, and your own need
only be 320×200 or 320×180 pixels with a palette. **`GFXDEMO`** shows all 256 colors and
smooth scrolling.

**`TEKDEMO`** draws on the Tektronix 4014 screen (§3): plots, a globe and other surfaces, a cube that turns in front of a
stored grid, and a sketch pad for the mouse. With the floating point unit it computes curves while you watch. It also
shows plots from files, for example from `gnuplot`.

**`TMSDEMO`** shows the TMS9918A's colors and sprites, and **`WASTENOT`** is a game on it: unused logic gates fall out of
the FPGA, and a Z-80 on foot has to catch them before they go to waste. It plays by itself, with music, until you take over.

**`FPBASIC`** is North Star's own BASIC. It calculates in decimal with the floating point unit, as the original did with
the FPB-A board; **`NSBASIC`** does all of it in software. Both come with 8 and with 14 digits, and keep
their files on North Star disks; **`CFPBASIC`** and **`CNSBASIC`** keep them in files of CP/M, and **`NSCOPY`** copies
programs and data from North Star disks for them. North Star Computers no
longer exists, so its BASIC is preserved here: one source for all eight of its programs, disassembled and with comments, which
assembles to the originals byte for byte ([`nsbasic/README.md`](../nsbasic/README.md)).

**`CAMELF`** is CamelFORTH (§5) as a CP/M program, with its block library in `FORTH.BLK`.

**VibeTune** plays PT2 and PT3 chip music on both sound chips, and is already set up
for this machine.

If you want to know how the port is put together, or change it, see
[`doc/ROMWBW_PORT.md`](ROMWBW_PORT.md).

## 10. Where to read more

| Document | Contents |
|----------|----------|
| [`doc/ARCHITECTURE.md`](ARCHITECTURE.md) | A one-page block diagram of the machine — the functional blocks, their I/O ports and memory ranges — with the port map and the on-screen file-load targets in text |
| [`USER.md`](../USER.md) | The user guide: installing, every OSD item, consoles, storage, software, troubleshooting |
| [`README.md`](../README.md) | Project overview, credits, build |
| [`HARDWARE.md`](../HARDWARE.md) | Authoritative memory map, full I/O port maps, boot/reset semantics, custom instructions |
| [`Components/FRONTPANEL/README.md`](../Components/FRONTPANEL/README.md) | Front-panel datasheet, profile file format, capture chain |
| [`forth/README.md`](../forth/README.md) + [`doc/FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) | CamelFORTH port notes and tooling, and the kernel word glossary |
| [`forth/disasm/README.md`](../forth/disasm/README.md) | The Z-80 disassembler shared by CamelFORTH and the SSP monitor |
| [`doc/SSP_REGS.md`](SSP_REGS.md) | SSP bridge register map (generated from `ssp/regs/ssp_regs.csv`) |
| [`doc/GRAPHICS.md`](GRAPHICS.md) | Bitmap graphics: memory, ports, drawing, scrolling |
| [`doc/DAZZLER.md`](DAZZLER.md) | The Cromemco Dazzler color graphics |
| [`doc/FLOATING_POINT.md`](FLOATING_POINT.md) | The floating point unit: commands, number formats, rounding, and its hardware |
| [`nsbasic/README.md`](../nsbasic/README.md) | North Star BASIC for CP/M: its programs, its files, and its source |
| [`doc/BUILDING.md`](BUILDING.md) / [`AGENTS.md`](../AGENTS.md) | Building and deploying the distribution / contributor guide: repository layout, toolchain, rules |
| [`doc/ROMWBW_PORT.md`](ROMWBW_PORT.md) | For developers: how RomWBW is fitted to this machine |
| [`doc/README.md`](README.md) | Index of everything in `doc/`, including the design documents |

*Stop-hazards are for 1978. On MrZ80 the machine glows, the Forth answers,
and the `.` prompt is waiting.*
