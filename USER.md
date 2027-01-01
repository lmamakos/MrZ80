# MrZ80 — User Guide

A practical guide to **running** the MrZ80: a Z-80 microcomputer that lives
entirely inside the FPGA of a [MiSTer](https://github.com/MiSTer-devel/Main_MiSTer/wiki)
board (DE10-Nano / Cyclone V `5CSEBA6U23I7`). It boots RomWBW, which
starts CP/M 2.2, CP/M 3.0 and other operating systems. It ships a standalone ANS
Forth (CamelFORTH) and a legacy BASIC/monitor, drives up to 256 RGB "blinkenlights" LEDs that mirror the
live CPU state, and carries an embedded RISC-V debug processor (the **SSP**)
that gives you a PDP-11-ODT-style monitor over the Z-80 — park it, examine and
deposit memory, single-step, set breakpoints, disassemble.

This guide is for people who *use* the machine. It is self-contained for day to
day operation; bit-level register detail lives in [`HARDWARE.md`](HARDWARE.md),
the narrative tour in [`doc/OVERVIEW.md`](doc/OVERVIEW.md), and the block
diagram in [`doc/ARCHITECTURE.md`](doc/ARCHITECTURE.md). Building the files
yourself from source is described separately, in
[`doc/BUILDING.md`](doc/BUILDING.md).

---

## 1. The machine at a glance

| | |
|---|---|
| CPU | T80 Z-80, 25 MHz; 16.7 or 10 MHz with the OSD's **CPU Speed** (§5) |
| Main memory | 128 MB SDRAM, physical `0x0000000`–`0x7FFFFFF` |
| Fast memory | 64 KB on-FPGA block RAM at physical `0x8000000` |
| The terminal's memory | 3 MB of the MiSTer board's own DDR3, for the text, its scrollback and the Tektronix 4014's frame buffer. It takes nothing from the Z80 ([`HARDWARE.md`](HARDWARE.md#ddr3-memory)) |
| Memory management | Z2-compatible MMU: four 16 KB logical frames mapped anywhere in a 28-bit (256 MB) physical space, plus a direct-access window onto any physical byte |
| Video | 80×25 color ANSI text terminal on HDMI, with 458 lines of scrollback (§6.1); full-color bitmap graphics, 320×200 or 320×180 (§14.1); optional Cromemco Dazzler color-graphics page (§14.2); TMS9918A video chip with sprites, at the MSX's ports (§14.3); Tektronix 4014 line graphics in the terminal (§6.4). Analog VGA is not available in the shipped build (§8.2) |
| Keyboard | Any USB keyboard, via the MiSTer (appears to the machine as terminal input) |
| Joysticks | Two of the MiSTer's game controllers, as Cromemco JS-1 consoles (§14.4) |
| Floating point | A unit for IEEE single precision and for North Star's decimal numbers of up to 14 digits; Forth (§9.3) and `FPBASIC` (§9.2) use it |
| Audio | Two YM2149 / AY-3-8910 PSGs — six voices, stereo mix, OSD panning |
| Storage | Physical SD-card socket (SPI), a mountable disk-image block device, and an 8 MB RAM disk at the top of SDRAM |
| Serial | Two ports, each a 6850 ACIA: one to the MiSTer's Linux (`/dev/ttyS1`), one with TTL signals on the USER connector (§6.2) |
| Clock/calendar | DS12887 RTC, seeded automatically from the MiSTer's Linux clock |
| Timers | Free-running µs/ms benchmark counters (four snapshot channels) and a programmable interval timer that drives the Z80 `INT` line |
| Front panel | 256 addressable RGB LEDs (WS2812/SK6812) on one FPGA pin, 8 programmable profiles, live CPU state |
| Service processor | FemtoRV32 RISC-V soft core running Mecrisp-Quintus Forth: the SSP debug monitor |
| Boot | **No boot ROM.** Any `.BIN` you pick in the OSD becomes the machine's "ROM" |

The Z80 sees 64 KB of logical address space at a time — four 16 KB frames the
MMU points anywhere in the big address space. That banking is what lets one
firmware image (RomWBW) carry whole operating systems, and it is why the SSP
monitor can talk about *logical* addresses (the Z80's view) and *physical*
addresses (the real 28-bit SDRAM byte) as two different things.

## 2. What you need

- A **MiSTer** (DE10-Nano or compatible Cyclone V board) with current firmware,
  and its SD card.
- An **HDMI display** and a **USB keyboard** (the keyboard is the machine's
  terminal input). The shipped build gives up the analog VGA output so that
  the SD socket works on boards without an I/O expander (§8.2).
- A way to reach the **serial console** — any one of:
  - a USB cable from your PC to the MiSTer's console port,
  - network access (SSH into the MiSTer), or
  - a 3.3 V TTL USB-serial adapter on the USER connector (§6.3).
- The **MrZ80 distribution**: the core and the software it loads — a **boot
  image** (`.BIN`/`.ROM`), disk images (`.IMG`), the Forth block file
  (`.DSK`), front-panel profiles (`.FPP`) and the SSP monitor ROM (`.MRZ`).
  It comes as one directory laid out like the MiSTer's SD card (§3).
- Optional: a **USB mouse** for the Tektronix 4014's crosshair (§6.4), and **game controllers** as joysticks (§14.4).
- Optional hardware: a WS2812/SK6812 LED strip for the front panel (its data
  line is on the USER connector; a purpose-built panel board is not available
  yet), with its own 5 V supply (§11), and a physical SD card for the
  SD-socket drive.

## 3. Installing

### 3.1 The distribution

Everything the MiSTer needs comes as one directory whose layout matches the
MiSTer's SD card (`/media/fat`):

```
MrZ80.mgl                   menu launcher: RomWBW, with hd1k_all.img mounted
MrZ80-CamelFORTH.mgl        menu launcher: bare-metal CamelFORTH, with forth.img mounted
_Computer/
    MrZ80_YYYYMMDD.rbf      the core, dated by its build
games/MrZ80/
    MRZ80_std.rom           RomWBW (§9.1)
    MRZ80_debug.rom         RomWBW with verbose HBIOS and driver messages
    hd1k_combo.img          RomWBW disk image: the standard combo set
    hd1k_all.img            RomWBW disk image: CP/M, Z-System, games, utilities
    hd_mrz80.img            the MrZ80 utilities disk on its own (§9.2)
    CPMBOOT.BIN             old BASIC/monitor, deprecated (§9.4)
    camel80.bin             CamelFORTH, stock Z-80 (§9.3)
    camelf.bin              CamelFORTH using the custom instructions (§9.3)
    forth.ram               the Forth block library, loaded into the RAM disk (§9.3)
    forth.img               an empty disk image with a Forth partition (§9.3)
    forthdisk.py            the Forth partition tool, for a PC or the MiSTer (§9.3)
    mkforthlib.py           packs Forth text files into one library (§12.5)
    mrz80-ssp.mrz           SSP monitor ROM (§12.6)
    profile.fpp             front-panel profiles (§11)
    example_profiles.fpp    front-panel profiles, the annotated example set
    cpm/                    CP/M programs to copy onto a disk image (§9.5)
    ssp/                    Forth source files for the SSP monitor (§12.5)
    diags/                  test and diagnostic boot images (§9.5)
```

Copy the whole directory onto the SD card, merging it with what is there:
from a PC with the card mounted, or over the network into `/media/fat`.
Nothing in it replaces another core's files.

> **Disk images hold your data.** The core writes to a mounted `.IMG`. When
> you install a newer distribution over an older one, skip the `.img` files
> you have been using, or keep a copy first. Over the network, `rsync` does
> both in one go (with `dist/` being the distribution directory):
>
> ```bash
> rsync -rt --exclude='*.img' dist/ root@mister:/media/fat/
> rsync -rt --ignore-existing dist/ root@mister:/media/fat/
> ```

The OSD shows the build date of the core you loaded, so you can always tell
which build you are running.

### 3.2 Starting the core

Two ways, both from the MiSTer main menu:

- **A launcher.** `MrZ80` and `MrZ80-CamelFORTH` appear at the top level of
  the menu. Each starts the core with its files already loaded: `MrZ80` boots
  RomWBW with `hd1k_all.img` mounted, the block library in the RAM disk, the
  front-panel profiles and the SSP monitor ROM; `MrZ80-CamelFORTH` boots the
  CamelFORTH kernel `camelf.bin` instead, with the block library in the RAM
  disk and `forth.img`, an empty Forth disk, mounted and ready for your work
  (§9.3).

  A launcher takes a few seconds: the Z80 waits until every file is in place,
  and then starts once.
- **The bare core.** Open the **Computers** category and select **MrZ80**. The
  core loads with **no software running**: the OSD shows the line *Load a Boot
  ROM to start*, and that is normal — there is no boot ROM,
  so the Z80 stays in reset until you pick a boot image (§4).

### 3.3 The files the core loads

The OSD file pickers browse the SD card; the distribution keeps everything in
`/media/fat/games/MrZ80/`, where the pickers open by default.

| File | Loaded by the OSD item | What it is |
|------|------------------------|------------|
| `MRZ80_std.rom`, `CPMBOOT.BIN`, `camel80.bin`, … (any `.BIN`/`.ROM`) | **Boot Rom Image** | the software the Z80 runs: RomWBW, the CamelFORTH kernel, the BASIC/monitor, a diagnostic, or your own program |
| `forth.ram` (`.RAM` or `.DSK`) | **8MB Disk Image** | a RAM-disk image streamed into the top 8 MB of SDRAM — the Forth block library |
| `hd1k_all.img`, `hd_mrz80.img` (`.IMG`) | **SD card image** | a disk image mounted as the image "drive" (CP/M disks, RomWBW's combined image, the MrZ80 utilities disk; §9.2) |
| `profile.fpp`, `example_profiles.fpp` (`.FPP`) | **Front Panel Profiles** | the 8 blinkenlights LED profiles (§11) |
| `mrz80-ssp.mrz` (`.MRZ`) | **SSP Monitor ROM** | replacement debug-monitor firmware; loaded without disturbing the running Z80 (§12) |
| your own Forth source (any extension) | **SSP Source File** | tools for the debug monitor, written in Forth (§12.5) |

**Which RomWBW disk?** Both contain bootable CP/M 2.2, ZSDOS, NZ-COM, CP/M 3 and
ZPM3 slices, plus WordStar. `hd1k_combo.img` (49 MB) stops there, and is the
standard RomWBW disk. `hd1k_all.img` (185 MB) adds languages (Turbo Pascal, C,
COBOL, Fortran, BASIC and more), games, Infocom adventures and the MrZ80 utilities
(§9.2). If you are not sure, take `hd1k_all.img`; it is the one the launcher uses.

> **Note:** the pickers filter by extension (`.BIN`/`.ROM`, `.RAM`/`.DSK`,
> `.IMG`, `.FPP`, `.MRZ`). A file of your own with another extension has to be
> renamed to a matching one first.

## 4. First boot — quick start

1. **Load the core** (§3.2). The OSD line *Load a Boot ROM to start* appears; nothing runs yet. (Started from the `MrZ80` launcher
   instead, the machine boots RomWBW straight away: connect a console and
   carry on at *What to try first* below.)
2. **Connect a console.** The easiest is SSH into the MiSTer and run
   `screen /dev/ttyS1 115200,crtscts` (§6.2 has the other ways). The video terminal on your display
   also works as a console as soon as software runs — no setup needed.
3. **Pick a boot image.** Open the OSD (F12 / the OSD button on a gamepad), choose
   **Boot Rom Image**, navigate to your file (e.g. `games/MrZ80/MRZ80_std.rom`,
   which is RomWBW) and select it. The file streams into memory, the core waits
   three seconds in case more files are on their way, and then the Z80 starts. You
   should see output on the console you are connected to (and on the video
   terminal for anything that drives it).
4. **It is now "sticky".** The chosen file is remembered and auto-loaded every
   time the core starts, so the machine boots into your software like a real
   computer. To un-stick it (for example a bad image that hangs the machine):
   open **Boot Rom Image** again and press **Backspace** in the file picker —
   an undocumented but reliable MiSTer escape hatch that clears the saved
   selection.

What to try first, depending on the image you picked:

- **RomWBW (`MRZ80_std.rom`)** → the RomWBW banner and boot menu; it
  multi-boots CP/M and friends, and has a BASIC (§9.1).
- **CamelFORTH (`camel80.bin`)** → press the space bar on the console you want to
  use, then try `5 3 + .` and `.S` (§9.3).
- **Your own Z-80 program** → any `.BIN` assembled to run from `$0000` is a
  bootable "ROM": no EPROM burner required.

## 5. On-Screen Display (OSD) reference

The OSD is drawn by the MiSTer (the board's Linux side), not the core: it is
where boot, storage, serial and debug options live, and it can save your choices
and apply them again whenever the core starts. Open it with F12 (or the
OSD button). The menu has a main page and three further pages, **SSP Monitor**,
**Settings** and **Terminal**; select one to open it, and **Back** at the bottom to return.

A changed setting takes effect at once, but lasts only until the core is loaded again, from the menu or with a
launcher. To keep it, choose **Save settings** in the MiSTer's own part of the OSD. The choice of files is kept without that.

**Main page**

| Item | Options | What it does |
|------|---------|--------------|
| **Boot Rom Image** | file picker (`.BIN`/`.ROM`) | The machine's "ROM": streamed into memory and run from address 0. Remembered ("sticky") and auto-loaded at core start. **Backspace** in the picker clears the saved choice. |
| **8MB Disk Image** | file picker (`.RAM`/`.DSK`) | Streams an image into the top 8 MB of SDRAM as a RAM disk (used for the Forth block library, §9.3). Remembered like the boot image. |
| **SD card image** | mount (`.IMG`) | Mounts a disk-image file as the HPS block device at ports `$90`–`$97` (§8). Independent of the physical SD socket; both can be in use at once. Hot-swappable: mounting a new image aborts any transfer in progress. |
| **Front Panel Profiles** | file picker (`.FPP`) | Loads the 8-profile blinkenlights map/color file (§11). |
| **SSP Monitor ROM** | file picker (`.MRZ`) | Replaces the monitor's 128 KB firmware ROM and restarts the monitor on it **without resetting the Z80**. Remembered and auto-loaded at core start; with no file chosen, the built-in monitor runs. |
| **SSP Source File** | file picker (any file with an extension) | Loads a file of Forth source for the monitor's Forth (§12.5). **Resets nothing**: the Z80 only pauses while the bytes arrive. Remembered and auto-loaded at core start. |
| **SSP Monitor** | (page) | Opens the page for the debug monitor, below. |
| **Settings** | (page) | Opens the page for the serial ports, sound and front panel, below. |
| **Terminal** | (page) | Opens the page for the video terminal, below. |
| **Reset** | (action) | Restarts the loaded boot image (SDRAM contents survive); the peripherals and the SSP monitor are reset with it (§7). |

While no boot image is loaded, the main page also shows the line *Load a Boot ROM
to start*: the Z80 is held in reset until you pick one.

**SSP Monitor page**

| Item | Options | What it does |
|------|---------|--------------|
| **Enter SSP Monitor** | (action) | Enters the monitor immediately, without needing the escape byte. With **SSP Console: Video** the Z80 runs on; with **Serial** it is parked. Closes the OSD. |
| **SSP Console** | Serial, Video | Where **Enter SSP Monitor** puts the monitor: the serial port at `$82`, or the monitor's own screen + keyboard on the display (it replaces the Z80's screen until `G`; the Z80's terminal is left untouched, and the Z80 keeps running). |
| **SSP Enable** | Off, On | Enables the debug subsystem. Off = it is electrically indistinguishable from absent and claims no resources (§12). |
| **Serial Escape** | Off, On | With On, the escape character (`^]`) typed on the console parks the Z80 and enters the monitor. With Off, every byte passes through to the Z80 untouched — safe for WordStar-style `^K` sequences and binary uploads. |
| **SSP Autoload** | Off, On | With On, the monitor compiles block 0 of each new source file by itself (§12.5). |
| **Reset SSP** | (action) | Restarts the monitor processor only (~1 ms pulse); the Z80 and its memory are untouched. The way out of a hung monitor. |

**Settings page**

| Item | Options | What it does |
|------|---------|--------------|
| **Serial at $82** | HPS Port, User Port | Which of the two serial ports has the usual console address, `$82`: the one to the MiSTer's Linux or the one on the USER connector. The other one is at `$84` (§6.2). |
| **Baud Rate** | 115200 … 2400 | Baud rate of both serial ports. |
| **Flow Control** | None, RTS/CTS | Hardware flow control of the serial ports (§6.2). |
| **ESP Link** | Off, Loopback Test | Reserved for a future ESP32 serial-expansion adapter. *Loopback Test* is an electrical test in which the FPGA echoes every byte on `USER_IO[2]`/`[3]`. Leave at **Off**. |
| **PSG Stereo** | Mono, ABC, ACB | Stereo panning of the two sound chips' channels (§10). |
| **Panel Profile** | Software, 0–7 | Overrides which profile the LEDs display, live. Picking a number also leaves framebuffer (bitmap) mode and shows signals again; if one is already selected, change to another. |
| **Panel Lamps** | Software, Snapshot, LED, Incandescent | How the LEDs render signal activity (§11). |
| **Graphics Device** | Auto, Bitmap, TMS9918A, Off | Whether programs can use the full-color bitmap graphics (§14.1), the TMS9918A (§14.3) or both. **Auto** allows both and shows the one turned on last. **Off** takes any graphics off the screen, the Dazzler's too, and brings the terminal back. It acts at once. |
| **CPU Speed** | 25, 16.7, 10 MHz | The Z-80's clock; it changes at once, also while a program runs. See below. |
| **Boot Load Target** | SDRAM, Block RAM | Where a manually picked boot image lands: SDRAM at 0 (normal) or the 64 KB of on-chip block RAM (fastest memory; a debug option). Auto-loaded (sticky) images always go to SDRAM. |

**CPU Speed.** Above 10 MHz an 8 KB cache holds what was last read from SDRAM. Programs
whose loops and data fit in it run up to 1.7 times as fast at 16.7 MHz and 2.5 times at
25 MHz. SDRAM itself does not get faster, so work on more data than that gains
less. Block RAM always gets the full gain. The cache needs no attention from
software. Programs can choose the speed as well (port `$D8`, [`HARDWARE.md`](HARDWARE.md)):
`MZINFO SPEED 25` or RomWBW's `CPUSPD DOUBLE` does it from CP/M (§9.2) and `2 CPU!` from
Forth (§9.3). Changing this item takes the choice back, and so does a reset; it does
not show what a program has chosen. Things to know above 10 MHz:

- I/O instructions keep the bus timing they have at 10 MHz, so devices, baud rates,
  timers and sound are not affected.
- Software that times itself by counting instructions runs too fast; select 10 MHz for
  it. RomWBW itself follows the speed, also when you change it here while it runs: it
  reports it, and its delays and the time it waits for a disk stay the same. A program
  that asked RomWBW for the speed when it started (a file transfer program, for example)
  keeps that answer until it is started again.
- With an SSP breakpoint on reading or writing memory set (`B n aaaa R` or `W`), the
  Z-80 runs at 10 MHz until it is cleared, because such a breakpoint could stop one
  instruction late otherwise. Breakpoints on execution do not slow it down.
  Single-stepping is at 10 MHz, too.

**Terminal page** (§6.1)

| Item | Options | What it does |
|------|---------|--------------|
| **Terminal Width** | 80, 132 | Columns on the screen. |
| **Terminal Rows** | 25, 24, 27 | Rows on the screen: 24 is a VT220's page, 27 fills the display. |
| **Title Line** | On, Off | The line at the top of the screen with a title and 16 indicators (§6.1). While it is on, 27 rows become 26. |
| **Terminal Type** | PC ANSI, VT220 | Settles the few points where PC software and a VT220 disagree. *PC ANSI* suits CP/M; *VT220* suits a Linux or VMS host. |
| **Backspace Key** | BS (08), DEL (7F) | The code the Backspace key sends, also to the SSP monitor. Linux hosts usually expect `7F`; CamelFORTH (§9.3) takes either. Delete always sends `7F`. |
| **Terminal Bell** | On, Off | Whether the bell character (`07`) sounds a short 800 Hz tone, for both the terminal and the SSP monitor's screen. |
| **Tektronix Speed** | Original, Full | How fast the terminal's Tektronix 4014 draws (§6.4). *Original* is the pace of the real one, where lines grow as you watch; *Full* draws as fast as the program sends. |
| **Erase Flash** | Tube, Explosion, Off | What you see when the 4014's screen is erased: a green flash, as on the real one, an explosion, or nothing. Choose *Off* if flashing light is a problem for you. |

These act at once. Changing the width or the rows **clears the screen**; so does
switching the title line on or off when 27 rows are chosen. Programs can
change the size and type too; a reset brings back what the OSD says.

## 6. Consoles: screen, keyboard and serial

The machine has three consoles, and software can use all of them at once. RomWBW does: the
serial port at `$82` is console unit 0, the screen and keyboard are unit 1, and the other serial port is unit 2. Press
the space bar twice on any of them at the boot loader's prompt, and that one is the console.

### 6.1 Video terminal and keyboard

- A **color terminal** on HDMI, 80×25 characters unless you choose 132 columns or
  24 or 27 rows in the OSD (**Terminal** page, §5). It is drawn at 960×540, which a 1080p display
  shows at exactly twice the size. It obeys the VT220's control sequences and the
  usual ANSI and xterm additions: cursor movement, scroll regions, inserting and
  deleting lines and characters, 256 colors, bold, dim, italic, underline, blink
  and reverse, double-width and double-height lines, and a bell (code `07`). Codes `80`–`FF` show the IBM PC (CP437) characters. The sequences
  are listed in [`HARDWARE.md`](HARDWARE.md), "Control sequences".
- For a **Linux or Unix system**, reached over a serial line or network program,
  switch the terminal to UTF-8 by sending `ESC % G`, for example with
  `printf '\033%G'` once you are logged in, and set `TERM=xterm-256color` (or
  `TERM=vt220` without colors) and the size, `stty rows 25 cols 80`. A terminal
  description made for this machine, [`terminfo/mrz80.ti`](terminfo/mrz80.ti),
  matches its Backspace and Delete keys as well: copy it to the system, run
  `tic -x mrz80.ti` and set `TERM=mrz80` (`mrz80-w` for 132 columns). Accented
  letters, line drawing and common symbols then appear as they should; characters
  the terminal does not have show as `�`. A second screen lets editors and the like
  put the first one back when they end.
- It is a **Tektronix 4014** graphics terminal as well, for programs that draw with lines: §6.4.
- The **title line** at the top names what is on the screen: the terminal, its Tektronix 4014 display, the
  bitmap graphics, the Dazzler or the SSP monitor. It is hidden while a 320×180 bitmap fills the
  screen. A program can put its own text there with the usual xterm
  sequence, `ESC ] 2 ; text` and a `07`, sent to the terminal; `ESC ] 1976 ; text` and
  `07` does it for the Dazzler page. On the right are **16 indicators**. The eight
  rightmost show the byte last written to port `$FF`; from BASIC, `OUT 255,170`
  lights every other one. The next four show the memory cache at work, from left to right:
  read hits, read misses, write hits and write misses. The brighter a lamp, the more often
  it happens. They are dark at 10 MHz, where there is no cache. Software can connect any of them to any signal of the front
  panel, through ports `$A8`–`$AA`: see [`HARDWARE.md`](HARDWARE.md), "Title line".
  The OSD item **Title Line** turns the line off.
- **Scrolling back.** The terminal keeps the last 458 lines that left the top of the screen, 18 screens
  of them, with their colors, at 80 and at 132 columns. **Shift-Page Up** and **Shift-Page Down** move half a screen,
  **Shift-Up** and **Shift-Down** one line. **Ctrl-Shift-Page Up** goes to the oldest line and
  **Ctrl-Shift-Page Down** back to the live screen. The title line then says how far back you are;
  programs keep running. Any other key brings back the live screen, too, and is sent as usual.
  The SSP monitor's own screen (§12) has 48 lines of its own. A reset and a change of the
  terminal's size forget the kept lines.
- **Reset** clears the screen and puts every terminal setting back to its default.
- Your **USB keyboard** is the terminal's input: the MiSTer captures it and the
  core turns it into characters, in the US layout. Caps Lock starts on. Up to 63
  bytes are buffered; keys that no longer fit are dropped.
- Special keys send the usual VT220/xterm sequences: arrows
  (`ESC [ A/B/C/D`), Home/End (`ESC [ H` / `ESC [ F`), Insert/Page
  (`ESC [ 2~/5~/6~`), F1–F12; with Shift, Alt or Ctrl, their xterm forms
  (except the six that scroll back, and Shift-Home once a program has used the Tektronix 4014).
  Alt with a character key sends `ESC` first. Esc sends `1B`, Backspace `08`
  (or `7F`, OSD **Backspace Key**), Delete `7F`. Num Lock starts on; with it off, the keypad moves the cursor.
- While the SSP monitor has its own video screen up (§12), this terminal keeps
  no keys; they resume for the Z80 after `G`.

### 6.2 Serial ports

There are two serial ports, and both are always there:

| Port | Where it goes | Receive buffer |
|---|---|---|
| **HPS port** | to the MiSTer's own Linux, as the device `/dev/ttyS1`. No cable needed | 1,023 characters; Linux buffers the rest |
| **User port** | to 3.3 V TTL pins on the USER connector (§6.3), for a serial cable or USB-serial adapter | 4,095 characters |

To the Z80 each is a 6850 ACIA: status and control at an even I/O port, data at the next
one. The OSD item **Serial at $82** decides which is which:

| Serial at $82 | `$82`/`$83` | `$84`/`$85` |
|---|---|---|
| **HPS Port** | HPS port | User port |
| **User Port** | User port | HPS port |

Software that knows only one serial port uses `$82`, so this item puts its console where you
want it, and the software needs no change. The one at `$82` is also the serial port of
the SSP monitor (§12). You can change the item at any time, also while a program runs. With the video
terminal at `$80`, the machine has three ACIAs.

Connection settings: **115200 baud, 8 data bits, no parity, 1 stop bit** by
default. The OSD's **Baud Rate** (115200/38400/19200/9600/4800/2400) and **Flow Control** apply to
both ports.

**Connecting to the HPS port.** Log in to the MiSTer over SSH, or with a USB cable from your
PC to its console port, and run:

```bash
screen /dev/ttyS1 115200,crtscts
```

`crtscts` matters: it makes Linux wait when the MrZ80 has no room for more. Without it,
text that arrives faster than the program reads it is lost after about 1,000 characters. Setting it with
`stty` beforehand does not help, because `screen` sets up the port anew. Other terminal programs call it
hardware or RTS/CTS flow control (`tio -f hard`).

**Connecting to the User port**, from a Linux PC:

```bash
dmesg | grep tty          # find the new serial device, often /dev/ttyUSB0
```

```bash
screen /dev/ttyUSB0 115200
```

With the RTS and CTS wires connected, and **Flow Control** set to RTS/CTS, write
`115200,crtscts` here as well.

Windows: PuTTY → Serial, 115200, 8N1. macOS: the device appears under
`/dev/tty.*`.

Details worth knowing:

- **Flow Control: None** ignores CTS on both ports and leaves the User port's RTS and CTS pins
  unused. The HPS port still tells Linux when to wait, whatever this item says. **RTS/CTS**
  switches on the rest. If nothing drives the User port's CTS pin then, that
  port does not send, and RomWBW does not find it. The HPS port sends even if no
  program in Linux has it open; those characters are lost.
- Text pasted into a program that is slower than the line waits in the receive buffer. On the
  User port without flow control, what does not fit is
  lost, so paste long text in pieces of up to about 4,000 characters. With flow
  control enabled, RTS stops the sender when the buffer is 1/8 full.
- **`^]` and flow control.** If a program has stopped reading and more than 128 characters are already
  waiting, Linux holds back whatever you type next on the HPS port, `^]` included. **Enter SSP Monitor** in the OSD always
  works.
- **File transfer under RomWBW:** `RZ` receives and `SZ` sends files with ZModem. The recipe is in
  [Cookbook: moving files with ZModem](#cookbook-moving-files-with-zmodem).
- A **master reset** of the ACIA (a 6850-style control write) discards
  buffered input and can truncate a character in flight — RomWBW's driver
  detection relies on this behaviour; nothing to do, just be aware.
- **Known limit:** the `DOWNLOAD.COM` serial-transfer program can drop
  characters over CP/M at high baud. 2400 and 9600 have proven reliable;
  115200 can drop characters even with flow control on.

### 6.3 USER port pinout (hardware serial, front panel, expansion)

The USER connector is a USB 3.1-A-style socket on the MiSTer I/O board. The
signals are **3.3 V TTL — the FPGA is not 5 V tolerant.** Do not connect 5 V
TTL equipment to these pins.

| USB pin | Signal | MiSTer | Use |
|---------|--------|--------|-----|
| 1 | +5V | | power (do not exceed connector ratings) |
| 2 | TX (SDA) | `USER_IO[1]` | core → adapter: serial TX |
| 3 | RX (SCL) | `USER_IO[0]` | adapter → core: serial RX |
| 4 | GND | | ground |
| 5 | DSR (IO10) | `USER_IO[5]` | front-panel 500 kHz scan clock (for the future panel board) |
| 6 | DTR (IO11) | `USER_IO[4]` | front-panel switch data in (future panel board) |
| 7 | CTS (IO12) | `USER_IO[3]` | serial CTS — used when OSD **Flow Control** = RTS/CTS; taken over by the loopback test when **ESP Link** is on |
| 8 | RTS (IO13) | `USER_IO[2]` | serial RTS — used when OSD **Flow Control** = RTS/CTS; taken over by the loopback test when **ESP Link** is on |
| 9 | IO8 (USB-IO6) | `USER_IO[6]` | front-panel WS2812/SK6812 LED data string |
| 10 | Shield | | |

With an FT232-style USB-serial cable:

| Wire | Name | MiSTer USER pin |
|------|------|-----------------|
| Red | 5V | not connected |
| Black | GND | GND (pin 4) |
| White | RXD | pin 2 (core TX) |
| Green | TXD | pin 3 (core RX) |
| Yellow | RTS | pin 7 |
| Blue | CTS | pin 8 |

> **I/O board slide switch `SW[1]` must be OFF.** On, it re-purposes
> `USER_IO[2]`/`[4]`/`[5]` for HDMI audio, which would break the front-panel
> lines, the ESP-link pins and serial **RTS** (pin 8). Plain serial without flow
> control, on pins 2 and 3, works either way. See `HARDWARE.md`, "The slide
> switches".

For the official MiSTer console-connection methods, see the
[MiSTer Console Connection Guide](https://MiSTer-devel.github.io/MkDocs_MiSTer/advanced/console/)
and the Serial Port section of the Altair8800_MiSTer repository.

### 6.4 Tektronix 4014 graphics

The Tektronix 4014 of the 1970s drew lines on a storage tube, a screen that holds an image by itself. New
strokes are bright and settle to a dimmer green, and the only way to remove anything is to erase the whole
screen, with a flash. The video terminal can do all this, too. The 4014 display has 1,024 × 780 dots, shown at
two thirds of that size.

The program to begin with is **`TEKDEMO`** on the MrZ80 utilities disk (§9.2). Software
for the 4010 and the 4014 draws as it should once the terminal has been switched to them. Software for xterm or a
VT240, which have a 4014 screen too, switches by itself.

**Two screens.** The text and the 4014's display are kept side by side, and neither changes the other.
A program switches to the 4014 by sending `ESC [ ? 38 h`, and back with `ESC [ ? 38 l`.

| Key | |
|---|---|
| **Shift-Home** | shows the other screen: the text, or the 4014's display. The program does not notice |
| **Shift-Page Down**, while the 4014 is shown | erases its display, like the PAGE key of the real one |

Some programs go back to the text as soon as the plot is finished. Then press **Shift-Home** to see the plot.
It stays until a program or you erase it, or until a reset. Shift-Home does this once a program has used the 4014 since the
last reset; before that it goes to the program, like any other key.

**The crosshair.** A program can ask you to point at something: a crosshair appears over the display.

- Move it with the **mouse**, or with the **cursor keys**: one dot at a time, or ten with Shift.
- Press a **mouse button** or any **letter, digit or symbol** to answer. The program gets the key and the position.
  What each key and button does is up to the program.

**From a Linux host:** connect the terminal to it with a communications program, or with `diags/termlink.bin`
(§9.5), and try:

```
printf '\033[?38h\033\014\035#d#D5|<D\037Hello\033[?38l'
```

It draws a line with a word at its end; press Shift-Home to see it. In `gnuplot`, type `set terminal xterm`, then
`plot sin(x)/x`, and press Shift-Home.

**Settings:** OSD → Terminal → **Tektronix Speed** and **Erase Flash** (§5). Whatever a program does, the flash comes
twice a second at the most. The sequences are in [`HARDWARE.md`](HARDWARE.md), "Tektronix 4014 graphics".

## 7. Booting, resets and sticky images

**There is no boot ROM in the core.** Everything the Z-80 runs comes from a
bootable `.BIN` image that the MiSTer streams into memory; you pick it with
**Boot Rom Image**. Until one is loaded the Z-80 is held in reset (the OSD says
so). This makes *any* `.BIN` a bootable "ROM": the CamelFORTH kernel, the
BASIC/monitor, or your own program.

The usual choice is **RomWBW**, `MRZ80_std.rom`. It is how the machine runs CP/M 2.2,
CP/M 3.0 and the rest of that family, and it is well tested and reliable here (§9.1).

### Reset types — what survives what

| Reset | How | Loaded boot image | Notes |
|-------|-----|-------------------|-------|
| **Power-up / core (re)load** | FPGA configured, core started from the MiSTer menu | auto-loaded if saved ("sticky") | every sticky file item is re-loaded before the Z80 runs |
| **Hard reset** | a reset request from the MiSTer's own software (the framework `RESET`); there is no OSD item for it | **discarded** — CPU stays in reset until you pick a boot image again; sticky files are *not* re-loaded (reload the core for that) | SDRAM is re-initialised; the front-panel profile file is also cleared |
| **OSD Reset** | OSD item **Reset** | **kept** — the loaded image restarts from `$0000` | resets the Z80, its peripherals and the SSP monitor; SDRAM is not re-initialised |
| **User button** | the MiSTer's user button | kept (restarted) | same depth as OSD Reset |
| **File download** | picking any file in the OSD | the machine is held in reset during the download and until 3 seconds have passed without another load, then restarts | same depth as OSD Reset, and a menu launcher that loads several files starts the Z80 only once; the monitor's two files are the exception: with a `.MRZ` the Z80 keeps running, and an **SSP Source File** only pauses it and resets nothing |

Only two things ride through every reset: SDRAM contents (except after a hard
reset) and the free-running benchmark counters (§13). The SSP monitor's own
**Reset SSP** and its `RESET CPU` command are narrower still — see §12.

Rules of thumb:

- **OSD Reset restarts the software; a hard reset removes it.** Use OSD Reset
  to restart a loaded image; re-select the Boot Rom Image after a hard reset.
- A sticky selection survives every reset; only **Backspace in the file
  picker** clears it. Clearing it does not stop anything already running.
- Any Z80 write to the old ROM-disable port `$38` is ignored (there is no ROM
  to disable).

## 8. Storage

The core has **two independent block devices** that can be in use at the same
time, plus a RAM disk. The two block devices move 512-byte blocks addressed by
block number (SDHC-style); the RAM disk is plain memory that software (the
Forth block package) reads in 1 KB blocks.

| Device | Z80 ports | Backing store | How you use it |
|--------|-----------|---------------|----------------|
| SPI SD card | `$88`–`$8F` | a physical SD/SDHC card in the socket | insert a card; software talks to it directly |
| HPS block device | `$90`–`$97` | an image file on the MiSTer (`SD card image` mount) | mount a `.IMG` from the OSD; hot-swappable |
| RAM disk | (memory, not ports) | top 8 MB of SDRAM at physical `0x7800000` | load a `.RAM` or `.DSK` with **8MB Disk Image**; used for Forth blocks |

Neither block device can disturb the other's hardware. The mounted image can
be swapped at any time — an in-flight transfer simply aborts. With no image
mounted the device reports "no image"; with no card in the socket the SPI
controller stays in its init state (that is how software sees an absent card).

### 8.1 Preparing CP/M disk images on your PC

The usual workflow: build the image on a PC with
[cpmtools](https://www.cpm8680.com/cpmtools/) (Michael Haardt's `cpmls` /
`cpmcp` suite; also packaged for Debian/Ubuntu as `cpmtools`), copy it to the
MiSTer SD card, mount it:

```bash
cpmls -f z80pack-hd mydisk.img          # list contents
cpmcp -f z80pack-hd mydisk.img hello.com 2:   # copy a file in
```

The `-f` format must match how the image was made. For **RomWBW** disks
(`hd1k_all.img`, `hd_mrz80.img`, and disks you make for RomWBW) use the
definitions in RomWBW's own `Tools/cpmtools/diskdefs` (part of the RomWBW
distribution): run `cpmtools` from a directory holding
a copy of that file (it reads a `diskdefs` in the current directory before the
system one), or append its entries to your system `diskdefs`:

```bash
cpmls -f wbw_hd1k_0 hd_mrz80.img            # the MrZ80 utilities disk
cpmls -f wbw_hd1k_0 hd1k_all.img            # slice 0 of the combined image
```

(`wbw_hd1k_N` addresses slice *N* of an image that starts with the standard
1 MB prefix; `diskdefs` defines the first few slices — add more by raising the
offset in 8 MB steps.)

Then in the OSD choose **SD card image** → your file. Under RomWBW, give the
disk a drive letter with `ASSIGN` (§9.2).

### 8.2 The SD socket and I/O-board variants

Whether the SPI controller can reach the physical socket depends on how your
I/O board wires card-detect and the SD pins. The shipped build is configured
for boards *without* the MCP23009 I/O expander (it ignores a missing
card-detect and forces the SD routing); the configuration tested on hardware is
a QMTech DE10-Nano clone. If the card is not seen:

- run **`diags/sdcardtest.bin`** as a boot image — it prints the
  card's capacity and the controller's diagnostics (MISO/CS/SCLK levels, SDHC flag, card-detect, init
  restarts);
- consult `HARDWARE.md`, "FPGA build options for the SPI SD card socket", for
  the board table and the slide-switch rules.

> **Analog VGA is off in the shipped build.** On these boards the SD signals
> share the `SDIO` pins with the analog video output. The shipped build always
> routes those pins to the SD socket, so the analog VGA output does not work;
> use HDMI. If your I/O board wires card-detect and you would rather have VGA
> than the SD socket, that takes a differently configured build of the core
> (`HARDWARE.md` has the board table).

Software can ask how big the card is, and RomWBW and CamelFORTH both do, so you
don't need to configure its size. If you pull the card out while the machine is
running, disk accesses report an error; put a card back in and it is picked up
again without a reset. Finish any writing before you pull it.

### 8.3 RAM disk (8MB Disk Image)

A `.RAM` or `.DSK` file is streamed into the top 8 MB of SDRAM (physical
`0x7800000`), out of the way of program memory. Its main use is the **Forth
block library**: load `forth.ram`, boot CamelFORTH, and the block system, screen
editor and disassembler are all in there, ready to load (§9.3). It survives OSD
Resets; like the boot image it is sticky.

## 9. Software

### 9.1 RomWBW and CP/M

**RomWBW** (Wayne Warthen's ROM firmware + HBIOS driver layer) is the
machine's primary target: one firmware image multi-boots a family of Z-80
operating systems — **CP/M 2.2 and CP/M 3.0**, ZSDOS, the Z-System/ZPM3
environment, and a bundled CamelFORTH (§9.3).

- The MrZ80 image is `MRZ80_std.rom` (512 KB: HBIOS banks plus a 384 KB ROM
  disk). Pick it with **Boot Rom Image**, or start the `MrZ80` launcher (§3.2).
- RomWBW on the MrZ80 drives the MMU, all three consoles, the ROM and RAM disks,
  the mounted disk image and the SD socket, the clock, the front-panel LEDs,
  sound and the interval-timer tick. The port is well tested and reliable.
- Under RomWBW all consoles are live at once: the serial port at `$82` is unit 0, the
  screen+keyboard unit 1 and the serial port at `$84` unit 2. The space bar pressed twice in a row on one
  of them at the boot-loader prompt takes that console.
- The ports that are not the console are free for programs. RomWBW's `MODE` calls the units `COM0:`,
  `COM1:` and `COM2:`. With the console on unit 0, CP/M 2.2 has unit 2 as `UR1:` and `UP1:`, so
  `STAT PUN:=UP1:` and then `PIP PUN:=FILE.TXT` send a file there; CP/M 3
  has `DEVICE AUX:=COM2`.
- The boot banner reports what was found (`AY:
  MODE=COLECO IO=0x50`, the three ACIAs, the interval timer, …).
- CP/M applications are ordinary `.COM` files: populate a disk image on your
  PC (§8.1) and mount it, or [transfer it with ZModem](#cookbook-moving-files-with-zmodem).

**Booting an operating system.** After the banner, RomWBW lists the disk
units it found and waits at its loader prompt, `Boot [H=Help]:`.

- To use another console, press the **space bar twice in a row** there. One press, or any other key, does
  nothing. RomWBW sends the banner and the first prompt only to the serial port at `$82`; the screen and the other
  serial port stay blank until you do this. `D` then lists the devices again.
- `H` shows the loader's commands.
- To boot from a disk, type its unit number, optionally followed by a slice
  number: `<unit>[.<slice>]`. The unit numbers are the ones in the banner's
  disk list, which also names each unit's device. Besides the RAM and ROM
  disks, there are the two MrZ80 disk devices:
  - `MRZ80SD0` is the image mounted with **SD card image**;
  - `MRZ80SD1` is the physical SD socket.

  So with `hd1k_all.img` mounted, `<unit>.3` boots that image's CP/M 3 slice.

Once an OS is up, RomWBW's `ASSIGN` command (no arguments) shows which drive
letter is which disk unit and slice. `ASSIGN D:=MRZ80SD0:2` maps drive `D:`
to slice 2 of the mounted image.

If a disk access fails, HBIOS prints a line that names the disk and the reason, for
example `MRZ80SD0: READ-ONLY [WRITE @ LBA=0x00001388]` when a program writes to an
image that is mounted read-only. The program gets its error as well.

#### Cookbook: moving files with ZModem

`RZ` receives files on the MrZ80 and `SZ` sends them. This recipe leaves the console on the screen and keyboard
and moves the files through a serial port that is free. You need:

- a system disk with the two programs: in `hd1k_all.img` and `hd1k_combo.img`, CP/M 2.2 (slice 0) and CP/M 3 (slice 3)
  have them in user area 0. The MrZ80 utilities disk (§9.2) has them in user area 15, and finds them there
  when you boot from it. If yours is an older one without them, start CP/M 2.2 from slice 0 and copy them over:
  `ASSIGN D:=MRZ80SD0:22`, `PIP D:=A:RZ.COM` and `PIP D:=A:SZ.COM`;
- `sz` and `rz` on the Linux side: the MiSTer has them, and on a PC they are in the package `lrzsz`.

**1. Set the OSD:**

| Item | Setting | Why |
|---|---|---|
| **Serial at $82** (Settings page) | **HPS Port** | The commands below are for this setting |
| **Serial Escape** (SSP Monitor page) | **Off** | Otherwise the first `^]` in a file from the MiSTer stops the Z80 and enters the monitor |
| **Flow Control** (Settings page) | **None** | Right for both ports, unless the User port's RTS and CTS wires are connected |

**2. Start CP/M** on the screen and keyboard: press the space bar twice at the boot-loader prompt, then type the unit and slice,
for example `2.0`.

**3. Transfer.** Start the MrZ80's side first. Nothing else in Linux may have the port open, so leave `screen` or `tio` before:
a second program takes some of the characters away.

*With the MiSTer's Linux*, logged in over SSH. The option `-0` selects the HPS port. Files get there from your PC with `scp`.

| | On the MrZ80 | On the MiSTer |
|---|---|---|
| To the MrZ80 | `RZ -0` | `(stty 115200 raw -echo crtscts; sz FILE.TXT) <>/dev/ttyS1 >&0` |
| From the MrZ80 | `SZ -0 FILE.TXT` | `(stty 115200 raw -echo crtscts; rz -y) <>/dev/ttyS1 >&0` |

*With a Linux PC on the User port*, without RTS and CTS wires. The option `-2` selects the User port, and `-l 1024` makes `sz` wait for an answer after every
1,024 bytes, so that `RZ` has time to write to the disk:

| | On the MrZ80 | On the PC |
|---|---|---|
| To the MrZ80 | `RZ -2` | `(stty 115200 raw -echo; sz -l 1024 FILE.TXT) <>/dev/ttyUSB0 >&0` |
| From the MrZ80 | `SZ -2 FILE.TXT` | `(stty 115200 raw -echo; rz -y) <>/dev/ttyUSB0 >&0` |

*With a terminal program that has ZModem*, on the port that is the console: type `RZ` or `SZ FILE.TXT` without a
number, then start the upload or download in the terminal program. `RZ` and `SZ` show nothing meanwhile.

Good to know:

- `RZ` puts the files in the current drive and user area, and replaces a file of the same name. So does `rz -y`,
  in the current directory; `rz` without `-y` does not replace files.
- Several files at once: `SZ -0 *.TXT` on the MrZ80, `sz *.TXT` in Linux. Use names of at most 8 characters and an extension of
  3.
- Files arrive unchanged. CP/M wants CR and LF at the end of each line: convert Linux text with `unix2dos` first. CP/M counts files
  in units of 128 bytes, so a file that comes back can be a little longer than it was.
- To check a transfer, send the file there and back, and compare the two with `md5sum`. This works for a file
  whose length is a multiple of 128 bytes.
- **To stop a transfer**, press `Esc` on the MrZ80's keyboard and `Ctrl-C` in Linux. If `Esc` does nothing and **Serial
  Escape** was On, the Z80 is stopped in the monitor: turn the item Off and choose **Reset**.

**Forth without a disk.** `F` at the loader prompt starts CamelFORTH from the ROM,
with its library: see [CamelFORTH in the RomWBW ROM](#camelforth-in-the-romwbw-rom).

### 9.2 The MrZ80 utilities disk: MZINFO, graphics, ringtones and music

RomWBW brings plenty of software of its own. On top of that, there is a disk of
programs written for (or tuned to) this machine. The highlights:

- **`MZINFO`** shows you what the hardware is doing, and lets you play with the
  front panel and the sound chips from the CP/M prompt;
- **`MZSHOW`** shows full-color images, and **`GFXDEMO`** and **`TMSDEMO`** show what the graphics
  can do;
- **`TEKDEMO`** draws on the Tektronix 4014 screen of the video terminal, computes curves while you watch, shows
  plots from files, and lets you draw there, too;
- **`WASTENOT`** is a game that plays itself, and lets you try if it must;
- **`CAMELF`** is CamelFORTH for CP/M (§9.3), with its block library in `FORTH.BLK`;
- **`FPBASIC`** is North Star's BASIC, and calculates with the floating point unit; **`NSBASIC`** does without it. Both use
  North Star disks. **`CFPBASIC`** and **`CNSBASIC`** keep their programs in ordinary CP/M files;
- **`RTTTL`** plays Nokia-style ringtones, and comes with 38 of them;
- **VibeTune** plays PT2/PT3 chip music, on both sound chips at once.

#### Getting to the disk

Everything is in **user area 5** of an 8 MB RomWBW disk slice. The slice is a
bootable Z-System on CP/M 3 in its own right, with the usual RomWBW utilities. It
comes two ways:

- **On `hd1k_all.img`**, as the last slice, number 22. The `MrZ80` launcher
  mounts this image for you.
- **On its own, as `hd_mrz80.img`**, as slice 0. Mount it with **SD card image**.

Give the slice a drive letter, then go to user area 5:

```
A>ASSIGN D:=MRZ80SD0:22        (hd1k_all.img; use :0 for hd_mrz80.img)
A>D:
D>USER 5
D>DIR
```

If you booted the slice itself, you are in Z-System, which has no `USER` command:
type `A5:` instead.

The slice's `README.TXT` has the same information as this section, handy when the
manual is on another screen.

#### `MZINFO`: what is this machine doing?

Type `MZINFO` by itself and it tells you where it is running:

```
A>MZINFO
...
This program runs at 0100h in frame 0:
  physical 0270100  RAM bank BEh +0100h  (user bank)
To break on it from the SSP monitor (^] or OSD Enter SSP Monitor):
  PHY
  B 0 0270100 X
```

That is worth more than it looks. The SSP monitor's breakpoints (§12) compare
*physical* addresses, and `MZINFO` works out the right one and even writes the
commands for you.

The first line that `MZINFO` prints, whatever the command, has its version number.

There is much more to it:

| Command | What it does |
|---------|--------------|
| `MZINFO` (or `WHERE`) | The MMU's four frames, RomWBW's bank numbers, and this program's physical address |
| `MZINFO ADDR hhhh` | The physical address of any logical address |
| `MZINFO BANK bb oooo` | The physical address of offset `oooo` in RomWBW bank `bb` |
| `MZINFO SYS` | HBIOS version, platform, CPU clock (what HBIOS believes and what it is), memory and bank counts |
| `MZINFO SPEED` | The CPU speed, and whether the OSD or a program chose it |
| `MZINFO SPEED n` | Run at 10, 16.7 or 25 MHz; `+` and `-` go one step, `OSD` goes back to the menu's **CPU Speed**. RomWBW's own `CPUSPD` does the same with `HALF` (10 MHz), `FULL` (16.7) and `DOUBLE` (25) |
| `MZINFO TIMER` | Time since the core was loaded, and the interval timer's state |
| `MZINFO RTC` | The real-time clock |
| `MZINFO PANEL` | The front panel's switches, encoder, brightness, mode, lamp model and profile |
| `MZINFO PSG` | Every register of both sound chips and the stereo mixers |
| `MZINFO ALL` | Everything above in one go |
| `MZINFO DZOFF` | Turns the Dazzler, the bitmap graphics and the TMS9918A off (§14) and returns to the normal screen, if a program left its display up |
| `MZINFO HELP` | The command summary |

You can shorten the words: `S` is `SYS`, `SP` is `SPEED`, `P` is `PANEL`, `PS` is `PSG`. Addresses
are in hex.

**Adjusting the front panel.** Each of these shows the current setting if you
leave the value off, and takes `+` or `-` to nudge it:

| Command | What it does |
|---------|--------------|
| `MZINFO PANEL BRIGHTNESS n` | LED brightness, 0–255 (`+`/`-` step by 20). Your eyes will thank you |
| `MZINFO PANEL PROFILE n` | Which profile the LEDs show, 0–7 |
| `MZINFO PANEL LAMP m` | The lamp model: `SNAPSHOT`, `LED` or `INCANDESCENT` (§11) |

**Making noise.** `d` is the sound chip, 1 or 2, and `ch` is its channel, `A`,
`B` or `C`:

| Command | What it does |
|---------|--------------|
| `MZINFO PSG TONE d ch hz [vol]` | Play a tone, 28–20000 Hz; volume 0–15, normally 12 |
| `MZINFO PSG OFF [d [ch]]` | Silence everything, one chip, or one channel |
| `MZINFO PSG MIX d ch mode` | Make the channel a `TONE`, `NOISE`, `BOTH` or `OFF` |
| `MZINFO PSG PAN d ch pos` | Place it `LEFT`, `CENTRE` or `RIGHT`, or give two gains, 0–255 |
| `MZINFO PSG MASTER n [n]` | Master volume, 0–255 (128 is 100 %), for both sides or left and right |
| `MZINFO PSG PLAY …` | Play a ringtone, with the same arguments as `RTTTL` below |
| `MZINFO PSG ?` | A reminder of all this |

For example, `MZINFO PSG TONE 1 A 440` sounds a concert A until you type
`MZINFO PSG OFF`.

`MZINFO` runs only on the MrZ80. Apart from `DZOFF` and the `PANEL` and `PSG`
settings you ask it to change, it only looks.

#### `RTTTL`: ringtones!

Remember when choosing a ringtone was a serious matter? `RTTTL` plays the same
text format those phones used, on the machine's own sound chips. Give it the name
of a tune:

```
D>RTTTL NOKIA
D>RTTTL 2 C /9 MARIO
```

Any key stops the music. The full form is `RTTTL [d] [ch] [/vol] [/H] source`:

| Part | Meaning |
|------|---------|
| `d` | sound chip 1 or 2 (normally 1) |
| `ch` | channel `A`, `B` or `C` (normally `A`) |
| `/vol` | volume 0–15 (normally 12) |
| `/H` | play through RomWBW's sound driver and clock instead of the hardware directly. It then works on any RomWBW machine with an AY sound driver, and `d` is the sound unit |
| `source` | a file (`.RTX` unless you say otherwise), or the tune itself |

**38 sample tunes are included**, next to the program in user area 5:

| Kind | Files |
|------|-------|
| Phones | `NOKIA` `PHONE` `PAGER` |
| Film, TV and games | `AIRWOLF` `BOND` `CE3K` (*Close Encounters*) `MARIO` `MISSION` `SIMPSONS` `STARWARS` |
| Pop and rock | `DANCEOFT` `FUNKY` `MORNING` `POPCORN` `SMOKE` `SWEETCHI` `TAKEONME` `WEARETHE` `YESTERDA` |
| Classical and traditional | `BOLERO` `CANOND` `CIRCUS` `ENTRTNR` `FRERE` `FURELISE` `MEXICANH` `NUTCRAKR` `ODE2JOY` `VALKRS` |
| Holidays and birthdays | `AULD` `HAPPYBDA` `SILENTN` `XMASTRE` |
| Test sounds | `LONG` `SCALE` `SCALEUP` `SIREN` `TWOSHORT` |

Try `RTTTL FRERE` and `RTTTL CANOND` (Pachelbel's Canon, about three minutes long):
they are in three parts, played on three channels at once.

**Adding your own.** A `.RTX` file is just a line of text in RTTTL format, and the
web is full of them. You can also type one straight in:

```
D>RTTTL Nokia:d=4,o=5,b=225:8e6,8d6,f#,g#,8c#6,8b,d,e,8b,8a,c#,e,2a
```

The three parts, separated by colons, are the name, the defaults (note length
`d`, octave `o`, beats per minute `b`) and the notes. A file of two or three lines
plays them together as separate voices; when typing tunes in, put `|` between them.

#### `MZSHOW`: PNG images

`MZSHOW` shows a full-color image in place of the terminal until you press a key.
By itself it shows the MrZ80 front panel, which is built into the program; give it
the name of a file to see that instead:

```
D>MZSHOW
D>MZSHOW DIE
```

The core must have the bitmap graphics page; on one without it, `MZSHOW` says so.
Four sample images are next to the program: `CHIP`, `DIE`, `PANEL` and `STRIPES`.

**Your own images** are ordinary PNG files (`.PNG` unless you say otherwise) that
are 320×200 or 320×180 pixels, with an 8-bit palette and not interlaced. A 320×180
image fills the whole screen. The display has 256 fixed colors, 8 levels each of
red and green and 4 of blue, and `MZSHOW` uses the nearest one for each color in
the file. [`doc/GRAPHICS.md`](doc/GRAPHICS.md), section 8, has the commands that make such
a file from a JPEG on Linux.

#### `GFXDEMO`: test patterns

`GFXDEMO` shows all 256 colors, a frame and a grid in both display sizes, and two
scrolling images. Any key goes on to the next one, Esc ends it (§14.1).

#### `TMSDEMO`: the TMS9918A

`TMSDEMO` shows the colors and sprites of the TMS9918A video chip: bars with a checkerboard at the
bottom, and eight balls moving in front of them. Any key ends it (§14.3).

#### `TEKDEMO`: the Tektronix 4014

`TEKDEMO` shows what the 4014 screen of the video terminal can do (§6.4). Run it at the machine's own
screen and keyboard, not over a serial port. Choose from its menu:

| Key | |
|---|---|
| `1` | a plot, with all types of lines and all sizes of letters |
| `2` | bold strokes, and a cube that turns in front of a grid without being stored. The space bar stops it, `S` stores it, `R` begins again |
| `3` | a sketch pad. Move the crosshair with the mouse or the cursor keys. Left button, `L` or space: a line to here. Middle button or `M`: a new line begins. Right button or `R`: erase. Enter writes the position |
| `4` | three battle computer displays, in the style of a television series of 1978. Any key switches to full speed while one is being drawn, and shows the next one after that. They are in the files `BATTLE1.TEK` to `BATTLE3.TEK`, which have to be in the current drive and user area. Ship drawings by Monty McGraw |
| `5` | a gallery: the Earth, a torus knot and a sea shell, without the lines that are hidden behind others. The keys are as for `4`, here and in the next two |
| `6` | equations. The Z-80 computes these plots with the floating point unit while you watch: a Maurer rose, another one each time; the Lorenz attractor; and two waves that meet. Without the unit there is only a message |
| `7` | plot files: all `.TEK` files of the current drive and user area, in alphabetical order |
| Space bar | all of them but the sketch pad, one after the other |
| `Esc` | back to the menu, and from there to CP/M |

With **Tektronix Speed** at **Original** you can watch the lines grow.

**Your own files.** A `.TEK` file has the bytes that a program would send to a 4014. Ten come with `TEKDEMO`, three of them for the battle computer. You can
make more with `gnuplot` on another computer, and copy them to the disk:

```
gnuplot -e 'set terminal xterm; plot [-10:10] sin(x)/x' > sinc.tek
```

(With this terminal type, `gnuplot` does not follow `set output`.) `TEKDEMO` can begin with the files, and goes on to
its menu after the last one:

| Command | Shows |
|---|---|
| `TEKDEMO SINC` | `SINC.TEK` |
| `TEKDEMO S*` | the `.TEK` files that begin with S |
| `TEKDEMO B:` | all `.TEK` files of drive B |

If a file has several pages, each one stays for two seconds. `TEKDEMO` takes up to 64 files at a time.

#### `WASTENOT`: a game that plays itself

Unused logic gates fall out of the FPGA, and a Z-80 on foot has to catch them before they go to
waste. Every gate fills a bit of the chip. The round is won when the chip is full, and lost with the
tenth wasted gate.

- **Bugs** are worth catching, too: they become features.
- **Light bulbs** are sensible ideas. Stay away from them: they undo your progress.

**Leave it alone** and it goes on for ever: the title page, a round played by the Z-80, a review of its
performance, and two more scenes. Together they use all four display modes of the
TMS9918A (§14.3). The first sound chip plays along: a tune for every scene, from *Daisy Bell* to
*Also sprach Zarathustra*, and a sound for every gate. In the game the music gets faster with the gates.

**To play,** press a key on the title page.

| Key | |
|---|---|
| Left and right arrow, or `A` and `D` | run that way, until you press another key |
| Space bar | stop |
| `M` | sound off and on |
| `Esc` | end the program, from anywhere |
| Any other key in the scenes between the rounds | go on to the next scene |

After five seconds without a key the Z-80 takes over again. At a **CPU Speed** below 25 MHz one of
the scenes moves more slowly, and so does its music.

#### `BNKTEST`: memory banks

`BNKTEST` tests how RomWBW copies, reads and writes memory in other banks, and measures the time. It
overwrites the first two of RomWBW's application banks.

#### `FPBASIC` and `NSBASIC`: North Star BASIC

North Star's own BASIC, release 5.5, calculates in decimal: `.1+.2` is `.3`. The FP versions use the machine's
[floating point unit](doc/FLOATING_POINT.md), and are 3 to 15 times faster in calculations.

| Digits | With the floating point unit | Without |
|---|---|---|
| 8 | `FPBASIC` | `NSBASIC` |
| 14 | `FPBAS14` | `NSBAS14` |

All of them keep their files on a North Star disk (below). Put a `C` before the name, `CFPBASIC` or `CNSBAS14`, for the version
that works with files of CP/M: programs are `.NSB` files, and `CFPBASIC DEMO` runs `DEMO.NSB` at once. Take this one unless you
have North Star disks.

North Star Computers no longer exists, and its BASIC is part of the MrZ80 to preserve it: the whole source,
disassembled and with comments, is in [`nsbasic/`](nsbasic/README.md).

Without the `C`, BASIC keeps its files on a North Star disk, and that is one file of CP/M: `NSBASIC.NSI`. The first time, answer `Y` to have
it made; it takes 350 KB. Other disks go on the command line, and images of original disks work, too:

```
D>FPBASIC GAMES WORK           GAMES.NSI is drive 1, WORK.NSI is drive 2
```

| Command | |
|---|---|
| `CAT`, `CAT 2` | the files on drive 1, on drive 2 |
| `NSAVE NAME`, `SAVE NAME` | save the program: as a new file, over an old one |
| `LOAD NAME`, `LOAD NAME,2` | load it, from drive 1 or 2 |
| `SCR` | clear the program |
| Control C | stop a program |
| `BYE` | back to CP/M |

With the `C`, `CAT` also takes a name, as in `CAT *.NSB`, and a drive goes before the name, as everywhere in CP/M. Data files grow
as far as a program writes. `NSCOPY` copies files from a North Star disk: `NSCOPY GAMES` shows what is on `GAMES.NSI`, and
`NSCOPY GAMES *` copies all of it. [`nsbasic/README.md`](nsbasic/README.md) has the other differences.

If a condition is false, `IF` skips the rest of the line, also what comes after `\`.

#### VibeTune and `TUNE.COM`: chip music

- **VibeTune** (`VTUNE.COM`) plays PT2 and PT3 music files, and the disk has a
  selection. `VTUNE -list` plays everything on the drive, with a display; `VTUNE
  VICTORY.PT3` plays one file. Space pauses, `N` and `P` move through the list and
  Escape quits. It is already set up to use both sound chips. If you change the
  settings with `VTUNECFG`, keep the second AY card set to **EB**, and avoid the
  Coleco card and the `-coleco` switch: they swap the chip's two ports.
- **`TUNE.COM`**, one of the standard RomWBW utilities, plays PT3 files on the
  first sound chip: `TUNE VICTORY.PT3`.

### 9.3 CamelFORTH (standalone and under CP/M)

The core ships a port of the classic **CamelFORTH** for the Z-80. It runs three
ways from the same dictionary:

- **Standalone, bare metal** — a bootable `.BIN` with no OS: direct console
  I/O, direct memory, and *you* own the machine. Two kernels:
  - `camel80.bin` — stock-Z80 kernel;
  - `camelf.bin` — the same kernel using this core's custom CPU instructions
    (§15), which make Forth a good deal faster. It checks at startup that the
    CPU has them.

  > **Upgrading?** Take `camelf.bin` and the core from the same distribution. The
  > kernel and the CPU have to agree about the custom instructions; if they don't,
  > the kernel says so and stops.
- **Under CP/M** — `CAMELF`, a CP/M 2.2 or CP/M 3 program that uses the custom
  instructions too. It is on the MrZ80 utilities disk with `FORTH.BLK`, the block library
  (§9.2). Its blocks are a file: `CAMELF B:WORK.BLK` uses
  `WORK.BLK` on drive B, and with no name it opens `FORTH.BLK` on the current drive.
  [`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md#common-jobs-camelforth-under-cpm) shows
  how to make that file. `bye` returns to CP/M.
- **From RomWBW's boot menu** — `F` at the loader prompt. It is in the ROM with its
  library, so there is nothing to mount or load:
  [CamelFORTH in the RomWBW ROM](#camelforth-in-the-romwbw-rom).

The easy way into the standalone one is the `MrZ80-CamelFORTH` launcher, which loads
everything. To do it by hand, load the block library, `forth.ram`, with **8MB Disk Image**, then pick
a kernel with **Boot Rom Image**.

The standalone kernel starts by asking which console to use, on the serial port and
on the video terminal at once:

```
Press SPACE or ENTER on the terminal to use as the console.
With no answer in 10 seconds it is the serial port.
```

The one you press the key on becomes the console, and the other shows a line saying
which was chosen. Other keys are ignored. To change over later, type `1 CONSOLE` for
the video terminal or `0 CONSOLE` for the serial port. `bye` restarts the kernel and
asks again. (Under CP/M, Forth uses CP/M's console and does not ask. RomWBW's Forth
is described [below](#camelforth-in-the-romwbw-rom).)

You are now at the Forth prompt. Type:

```forth
INIT
```

That loads the basic utilities, the block system and a simple line editor. The
bigger tools load only when you ask for them, so they don't take up memory you may
want for yourself:

| Type | To get |
|------|--------|
| `disasm` | **`DISASM`**, a full Z-80 disassembler: `HEX 0 2 DISASM` decodes the first two instructions in memory. It knows the custom instructions and the undocumented ones, and is the same program as the SSP monitor's `U` command (§12) |
| `see` | **`SEE`**, which turns a compiled word back into source: `SEE SQUARE` |
| `screen` | the full-screen **block editor**: `n EDIT` |
| `27 LOAD` | benchmarks: `timed`, `utimed`, `times`, `bench` |
| `50 55 THRU` | Conway's Game of **LIFE** on the Dazzler: `200 1234 LIFE!` starts it, any key stops it, and `DZOFF` returns from the Dazzler to the normal screen |
| `144 151 THRU` | **Life in color** on the bitmap graphics page, with 160×100 cells: `4000 1234 GLIFE!` starts it, any key stops it (§14.1). After `152 156 THRU` as well, `4000 1234 FLIFE!` is the same without machine code, and `5 GCOMPARE` times both |
| `lander` | **LUNAR LANDER**, a game for the joystick or the keyboard: `LANDER` starts it (§14.5) |
| `fp` | **floating point**, calculated by the hardware: `F# 1.5 F# 3 F/ F.` prints 0.5 ([`forth/fpp/README.md`](forth/fpp/README.md)) |
| `128 LOAD` | the CPU speed: `.CPU` shows it, `0 CPU!`, `1 CPU!` and `2 CPU!` select 10, 16.7 and 25 MHz, `CPU-OSD` goes back to the menu's |
| `perf` | words for the **performance counters**: `PERF-START` and `PERF-STOP` around a piece of code print its cache hits and misses, T-states, instructions and I/O operations; `PERF-LAP` and `.PERF-LAPS` average many runs |
| `50 63 THRU 128 131 THRU` | the **Life benchmark** at all three speeds: `100 LIFE3` takes about two minutes and prints a table |

These names are lowercase, and CamelFORTH cares: `disasm` loads the tool, `DISASM`
uses it. The ones with a name load whichever disk you are working on. The ones with
block numbers need the block library to be the current volume (`0 0 VOLUME`, below).

A few words worth knowing from the start: `DUMP` and `DUMPW` show memory in hex;
`PC@` and `PC!` read and write I/O ports (try writing to `$FF` and watch the LEDs);
`MS@` and `US@` read the hardware's millisecond and microsecond counters. All three versions
have them, along with words for physical memory and, on RomWBW and under CP/M, `SVC` to call
RomWBW's HBIOS. `PLATFORM` tells a program which version it runs on and whether that uses the custom
instructions:
[`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md#platform-words).

#### Keeping your work: blocks on disk

> This section is the short version. [`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md)
> starts from the beginning and explains it step by step, with worked examples for every
> version of Forth on the machine: getting files from your PC onto it, writing code on it,
> and preparing an SD card.

After `INIT`, `BLOCK`, `LOAD`, `LIST` and the editor work on the current
**volume**, and `FLUSH` writes changed blocks back. On the standalone kernel
the storage units are:

| Unit | Device | |
|------|--------|---|
| 0 | the RAM disk (`forth.ram`) | a single volume, 8192 blocks; lost at power-off unless saved |
| 1 | the disk image mounted as the image block device | a disk; the CamelFORTH launcher mounts `forth.img` |
| 2 | the SD card | a disk |

Under CP/M, unit 0 is the block file and unit 1 is the RAM disk. RomWBW's Forth numbers its units
differently; see [below](#camelforth-in-the-romwbw-rom).

A disk keeps Forth data in a partition of its own, so the same card or image
can also carry RomWBW and CP/M. The partition is divided into **slices** of
8 MB (8192 blocks); each slice is one volume and has a 16-character label:

```forth
.UNITS               \ the units, by name, and what each holds
1 MOUNT              \ read unit 1's partition table and header
3 1 VOLUME .SLICES   \ use slice 3 of unit 1; list unit 1's slices
0 LIST  0 LOAD       \ list and load its block 0
0 0 VOLUME           \ back to the RAM disk
```

Before you mount another image in the OSD, or change the card, type `FLUSH` and
`0 0 VOLUME`; afterwards type `1 MOUNT` (or `2 MOUNT` for the card). Forth can't tell
that the disk was changed, and could otherwise write to the wrong place on the new one.

To set up a disk: `2 1 MKPART` adds a 2-slice Forth partition to unit 1 in
free space after its existing partitions, and `1 FORMAT` prepares it. A disk
with no partition table at all must first be given one with `1 NEWMBR`; this
erases nothing, but it is a separate step so that a disk in some other format
is not taken over by mistake. `u .PARTS` shows a unit's partition table:
slot, type in hex (2E RomWBW, C FAT, 2F Forth), start sector and size.
`.SLICES` lists the slices of the disk the current volume is on, and
`S" PROJECT" 0 LABEL! FLUSH` names slice 0 of that disk.

Blocks 3 and 4 of the RAM disk are a quick reference to these words: `3 LIST`
and `4 LIST`.

Besides 16 × 64 screens, `LOADT` loads ordinary text: lines of any length up
to 255 characters, ending at the first NUL byte or Ctrl-Z. `n LOADT` starts at block n
and carries on through the following blocks.

On a PC or on the MiSTer itself, `forthdisk.py` (it comes with the distribution,
and needs Python 3) creates images, partitions and formats cards and
images, labels slices, and copies text files and blocks in and out:

```sh
python3 forthdisk.py create forth.img --slices 4
python3 forthdisk.py put forth.img 0 0 mycode.fth --text   # then: 0 1 VOLUME 0 LOADT
python3 forthdisk.py list forth.img
```

For a whole set of text files, `mkforthlib.py` packs them into one library with an
index you can read from Forth
([`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md#a-library-many-files-in-one)).

The full word list is [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md). For
the language itself,
*Starting Forth* is the classic introduction: <https://www.forth.com/starting-forth/>.

With the blocks loaded as described above, a first session looks like this:

```forth
5 3 2 .S        \ print the stack:  5 3 2
DUP . SWAP .    \ stack manipulation
: SQUARE ( n -- n^2 ) DUP * ;
5 SQUARE .      \ 25
VARIABLE HITS  0 HITS !
HITS @ .        \ 0
disasm          \ load the disassembler
HEX 0 4 DISASM  \ disassemble four instructions from 0
```

#### CamelFORTH in the RomWBW ROM

`MRZ80_std.rom` contains CamelFORTH and its library, so it needs no disk and no
`forth.ram`. Press `F` at RomWBW's `Boot [H=Help]:` prompt. It uses the console the
boot loader is on, and takes ten to fifteen seconds to compile the library:

```
Loading Forth...
Z80 CamelForth v1.02, MrZ80 RomWBW, custom instructions
Loading FORTH.LIB .. done (help lists what is in it)
```

The utility words, `CASE` and the block system are then ready; there is no `INIT` to
type. `bye` returns to the boot loader. The other tools
load by name, as above, from the ROM: `see`, `disasm`, `screen`, and also `editor`
(the line editor), `timing` (`timed`, `utimed`, `times`),
`perf` (performance counters) and `mmu`.
`help` shows this list. Benchmarks, `LIFE`, floating point and the game (§14.5) are not in the ROM; they load
from the RAM disk.

The storage units are:

| Unit | Device | |
|------|--------|---|
| 0 | `FORTH.LIB`, a file on RomWBW's ROM disk | text, read only; `0 LISTT` shows what is in it |
| 1 | the disk image mounted as the image block device | a disk |
| 2 | the SD card | a disk |
| 3 | the RAM disk (`forth.ram`) | a single volume, 8192 blocks |

So `0 3 VOLUME` selects the block library in the RAM disk, if you have loaded one, and
`0 0 VOLUME` goes back to the ROM.

The words that RomWBW's own Forth adds are there as well: `SVC` to call HBIOS (`API` is
the same word), `P@`, `P!`, `D+`, `D.`, `M*/`, `2>R` and `2R>`.

To make room for the library, the ROM disk of the MrZ80 ROM leaves out `FDU.COM` and
`FLASH.COM`, which test floppy drives and program flash chips: hardware the MrZ80
does not have.

### 9.4 Legacy BASIC (basmon)

> **Deprecated.** This image is included for historical reasons only and is not
> maintained. Its monitor can also boot a CP/M from disk (the `X` command), but that
> CP/M's BIOS was written for an older I/O configuration and probably no longer works on
> this machine. For CP/M use RomWBW (§9.1), and for BASIC the ones in its ROM or North Star's (§9.2).

Grant Searle's classic **BASIC/monitor** is the software that used to live in
the old MultiComp boot ROM:

- `CPMBOOT.BIN` (8 KB) is the image: pick it with **Boot Rom Image** and you
  get the monitor + BASIC prompt on the console.
- The **keyword reference** (Z80 BASIC 4.7b, including the `HEX$`/`BIN$`/
  `&H`/`&B` extensions) and example programs are archived in
  [`doc/BASIC.md`](doc/BASIC.md). A BASIC is also available inside the RomWBW
  environment.
- The 6502 and 6809 BASIC variants belonged to the original multi-CPU
  MultiComp; those CPUs no longer exist in this core (the reference columns in
  `doc/BASIC.md` are historical).

### 9.5 Bundled test and diagnostic programs

The distribution carries these programs for exploring and testing the
machine. The `.BIN` boot images in `diags/` are selected with **Boot Rom
Image**. The programs for CP/M are on the MrZ80 utilities disk (§9.2).

| File | What it does |
|------|--------------|
| `CPMBOOT.BIN` | Grant Searle BASIC/monitor (basmon) — deprecated, kept for historical reasons (§9.4) |
| `camel80.bin` | standalone CamelFORTH kernel, stock Z-80 (§9.3) |
| `camelf.bin` | standalone CamelFORTH kernel with the custom CPU instructions (§9.3) |
| `forth.ram` | the Forth block library — load with **8MB Disk Image** (§9.3) |
| `diags/psgtest.bin` | probes both PSGs, prints the mixer settings and OSD mode, plays the *Close Encounters* motif on each chip (under ABC panning: left, then right) |
| `diags/timertest.bin` | benchmark-timer snapshot channels and the interval timer, including interrupt modes 0 and 1 |
| `diags/sdcardtest.bin` | end-to-end SPI SD-card test + the controller's diagnostics (§8.2) |
| `diags/blockdevtest.bin` | end-to-end test of the mounted-image drive (read, then write/read-back on the top 100 sectors, backed up and restored) — mount an image first |
| `diags/dazzldemo.bin` | Cromemco Dazzler graphics demo (§14.2) |
| `diags/gfxdemo.bin` | bitmap graphics demo (§14.1): all 256 colors, frames and grids in both sizes, and two scrolling images. Any key goes on to the next one, Esc ends it. `GFXDEMO` on the utilities disk is the same |
| `diags/tmsdemo.bin` | TMS9918A demo (§14.3): all its colors, single pixels and sprites. Any key ends it. `TMSDEMO` on the utilities disk is the same |
| `diags/wastenot.bin` | `WASTENOT`, the game that plays itself (§9.2), as a boot image |
| `diags/termlink.bin` | connects the video terminal to the serial port at `$82`, which makes the machine a terminal for a Linux host at the other end (for example `sudo agetty -L 115200 ttyUSB0 vt220` there, then `stty rows 25 cols 80` after logging in) |
| `diags/textmem.bin` | tests the memory of the video terminal's text, which is in the MiSTer board's DDR3: scrolling, inserting and erasing at full speed, at 80 and 132 columns. The menu says what a right screen looks like |
| `diags/tektest.bin` | shows a plot on the video terminal's Tektronix 4014 screen, then echoes what you type. Shift-Home switches between text and plot |
| `diags/tekgin.bin` | a sketch pad on the 4014 screen: the mouse or the cursor keys move the crosshair, mouse buttons draw and erase, Enter writes the position |
| `diags/tekthru.bin` | the 4014's beams: normal and defocused strokes, and a cube that turns in front of a stored grid without being stored itself. The keys are on the page |
| `diags/galactica.bin` | battle computer displays on the 4014 screen. Any key shows the next one; while one is being drawn, it switches to full speed and back. Ship drawings by Monty McGraw, CC BY-NC 4.0 ([`README.md`](README.md#third-party-code-and-sources)) |
| `diags/fptest.bin` | front-panel register pattern test: loads each exposed CPU register with a distinctive AA/55 pattern and holds it ~2 s so you can check the LEDs |
| `diags/sdramtest.bin` | SDRAM memory test |
| `diags/sdramsum.bin`, `sdramexec.bin`, `sdramret.bin`, `sdramstress.bin`, `backtoback.bin` | page-0 checksum / execution-from-SDRAM / refresh-retention / soak-and-speed / sustained-access tests |

## 10. Sound

Two **YM2149 / AY-3-8910** PSGs — the chips of the ZX Spectrum 128, Amstrad
CPC and countless arcades — give the machine six tone/noise voices mixed to
**stereo** on the MiSTer audio output (HDMI and the analog jack). The chips
run at the MSX clock (1.789772 MHz), so pitch does not depend on CPU speed.

- **Device 1** (`$50` select / `$51` data) is the one RomWBW's stock AY driver
  finds (Coleco port layout): `TUNE.COM` and HBIOS sound work out of the box.
- **Device 2** (`$68` select / `$60` data) is for two-chip players — VibeTune's
  TurboSound "EB" card (§9.2).
- **OSD → PSG Stereo** picks the panning, live:
  - **Mono** — every channel centred (MSX convention, the default);
  - **ABC** — A left, B centre, C right (ZX Spectrum 128 / Amstrad CPC);
  - **ACB** — A left, C centre, B right (Pentagon / demoscene).

  Side channels are mixed 3:1 rather than hard-panned, so nothing disappears
  from one ear; loudness is identical between modes. An OSD change rewrites
  the panning gains only — software-set master volume, bass/treble and phase
  survive; software gain changes are overwritten.
- Both chips start **silent** after any reset: the core holds the mixers muted
  for 200 ms (to let the DC filter settle), then applies the OSD panning.
  Software may write the PSG registers at any time.
- From CP/M, `MZINFO PSG` shows every register of both chips and plays tones and
  noise, `RTTTL` plays ringtones, with 38 supplied to get you started, and `WASTENOT` is a game
  with music and sound effects (§9.2).
- Bit-level register and mixer detail: `HARDWARE.md`, "PSG sound".

## 11. Front panel — Maximum Blinkenlights

The IMSAI 8080 front-panel idea, taken to its FPGA conclusion: because every
internal signal of the CPU is observable, the core shows the *whole machine*.
A strip of **256 WS2812/SK6812 RGB LEDs, driven from a single FPGA pin**
(`USER_IO[6]`, USER connector pin 9), mirrors live CPU state, refreshed 75
times a second:

- the **address bus** (16 bits) and **data bus** (8 bits);
- **every T80 register — all of it**: `A F B C D E H L`, the entire shadow
  bank, `IX`, `IY`, `PC`, `SP`. You can watch `EXX` flip banks and `SP`
  breathe as calls and returns run;
- the MMU's **28-bit physical address** — logical banking made visible;
- CPU **control signals** (`/WR` `/RD` `/INT` `/NMI` `/M1` `/HALT` …);
- bus strobes and interrupt lines, **stretched** (~50 ms per pulse) so a
  microsecond-wide `/RD` is visible to the eye;
- eight IMSAI-style **8-bit output latches** you drive yourself, at ports `$F8` to
  `$FF`: `OUT ($FF),A` and the lights show your byte. The seven at `$F8`–`$FE` appear
  where a panel profile or a title line indicator is set to show them (capture-chain bits
  304–359). They cannot be read back: `IN` from these ports reads the panel's switches.

**Wiring the strip.** Connect the strip's data input to USER pin 9
(`USER_IO[6]`) and its ground to USER pin 4. Power the strip from its **own
5 V supply**, not the USER connector's 5 V pin: 256 LEDs at full white draw
several amps. The two supplies need a common ground. The FPGA drives the data
line at 3.3 V, which most SK6812 and many WS2812B strips accept. If yours
flickers or shows wrong colors, add a 3.3 V → 5 V level shifter (e.g. a
74AHCT125) in the data line.

### Lamp models

How signal activity becomes light is selectable — from software (port `$A4`
bits 3:2; from CP/M, `MZINFO PANEL LAMP LED|INCANDESCENT|SNAPSHOT`, §9.2) or
live from the OSD item **Panel Lamps**. Any OSD setting other than
*Software* overrides what the software chose, and the override is invisible
to the Z80: `MZINFO PANEL LAMP` still reports the software's choice.

- **LED** (default): brightness follows the signal's duty cycle, like an LED
  wired to the wire — busy address lines sit at a steady half-glow.
- **Incandescent**: the same duty cycle drives a little thermal model of a
  filament — lamps warm up over tens of milliseconds and fade slowly, the look
  of a vintage bulb panel.
- **Snapshot**: each lamp is fully on or off from one sample per frame — the
  crisp register-dump look.

### Profiles

The subsystem holds **8 profiles**: each maps every LED to any bit of a
384-bit internal "capture chain" and gives it independent ON/OFF colors. One
profile can paint the registers, another the buses, another your telemetry.

- **Load:** pick a `.FPP` file with **Front Panel Profiles**; the
  distribution has `profile.fpp` and the annotated example set
  `example_profiles.fpp`. The core resets after the download so the file
  takes effect immediately.
- **Make your own:** write profiles in YAML and compile them with the
  `fpprofile.py` script into a 16,400-byte `.FPP` file (Python ≥ 3.9 with
  PyYAML). The script, its guide
  [`fpprofile.md`](Components/FRONTPANEL/tools/fpprofile.md) and the YAML
  source of the examples, `example_profiles.yaml`, are in
  `Components/FRONTPANEL/tools/`.
- **Switch live:** **Panel Profile** (Software/0–7) overrides the
  displayed profile instantly, without resetting or stalling the CPU — and
  invisibly: software still reads back its own selection.
- **Defaults:** with no profile file loaded, all 8 profiles are the identity
  map (LED *n* shows capture-chain bit *n*) with red-on/dim-red-off colors.
- **Bitmap mode:** software can paint the LEDs itself (framebuffer mode, port
  `$A4` bit 0). That mode has its own colors, yellow on black unless the
  program changes them, so it leaves the profiles as they were.
- **Brightness:** global, port `$A0` (0–255, `scale8` dimming — these LEDs can
  be *blinding*), or via `MZINFO PANEL BRIGHTNESS`.
- The exact capture-chain bit layout (which LED number is which signal) is in
  [`doc/SIGNAL-CAPTURES.md`](doc/SIGNAL-CAPTURES.md); the subsystem
  datasheet, including the Z80 register interface at `$A0`–`$A7`, is
  [`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md).
- Profile RAM re-initialises on every reset from the loaded file (or the
  defaults) — Z80-side edits to profiles do not survive a reset.

### Switches, levers and the panel board

The core side of the *switch* half of an IMSAI panel is built: a 32-toggle
interface (readable by your Z80 code at `$FC`–`$FF`), two-way function levers
(EXAMINE/DEPOSIT/RUN/STOP/STEP …), a rotary encoder, and a hardware **panel
engine** that executes those functions in the FPGA itself. What does not exist
yet is the **board** that carries the switches and connects to the USER header
(its schematic is in `Hardware/`; the board itself is not available yet). Until then:

- the sense ports `$F8`–`$FF` read 0 (no panel present), and
- the SSP monitor's **virtual front panel** (the `PANEL` command, §12) stands
  in for the board: it is scanned by the real switch interface, so you can
  flick levers and set toggles from the console and watch the panel engine and
  your Z80 programs react.

## 12. The SSP debug monitor

The **System Support Processor** is a second, complete soft CPU in the FPGA
alongside the Z-80 — a FemtoRV32 RISC-V core running Mecrisp-Quintus Forth —
whose whole job is to know everything the Z-80 is doing and let you
interrogate it. It is the PDP-11/ODT experience: type a letter and an address,
the machine shows you memory; poke bytes; land the CPU wherever you like.

**[`doc/SSP_MANUAL.md`](doc/SSP_MANUAL.md) is the manual for it**: working beside a running
program, breakpoints and hooks, the profiler, and writing your own tools. This chapter is the short
introduction, with the table of commands.

It never disturbs the machine when you are not using it: with **SSP Enable**
Off it is electrically indistinguishable from absent and claims no Z80 I/O
ports; while it watches you, the Z80's state, ports and MMU come back
bit-identical when you type `G`.

### 12.1 Enabling and entering

1. OSD → **SSP Monitor** page → **SSP Enable: On**. (Optionally **Serial Escape: On** for the
   keyboard hatch below.)
2. While any software runs, enter the monitor either:
   - by typing the escape character **`^]`** on the serial console — the
     escape is recognised in hardware and consumed, so the running software
     never sees the byte (with **Serial Escape** Off, no byte value has
     any special meaning — WordStar `^K` sequences and binary uploads are
     safe); or
   - by choosing **Enter SSP Monitor** in the OSD (no escape needed). With
     **SSP Console = Video**, the monitor comes up on its own green-on-black
     80×25 screen with the keyboard; the Z80's screen is put aside untouched
     until `G`, and the serial port stays the Z80's.
3. On its own screen the monitor lets the **Z80 run on**, and says so; `STOP` parks it. On the
   serial port, which the two have to share, the Z80 is parked **at an instruction boundary** —
   never mid-instruction — and the console hands over:

   ```
   MrZ80 SSP MONITOR  ? = HELP
   .R
   PC=00E9 SP=FFFE AF=0044 BC=0000 DE=0000 HL=00C3
   IX=0000 IY=0000 AF'=0000 BC'=0000 DE'=0000 HL'=0000
   I=00 R=07 IM=1 IFF=3
   .
   ```

### 12.2 Commands

Numbers are hex (1–8 digits, any case). Routine commands are one letter, and
every command also answers to any **unique prefix** of its name (`EX`, `STEP`,
`PHYSICAL`); an ambiguous prefix lists the candidates instead of guessing. A
letter glued straight to hex digits works (`E100`, `DA00`, `S10`). Only `S` and
`R name value` need the Z80 parked, and say so otherwise. The others also work beside the running
Z80, which they hold for some microseconds at a time.

| Command | Function |
|---------|----------|
| `E [aaaa [n]]` | **Examine** — `n` bytes (default `$80`) at `aaaa`, hex + ASCII, 16 per line. A bare `E` continues where the last examine/deposit stopped. |
| `D [aaaa]` | **Deposit** — prompts with each address and its current byte; type a value to replace it, a bare CR to skip, `.` to end. |
| `RUN` / `STOP` | Let the Z80 run and stay in the monitor / park it. |
| `G [aaaa]` | **Go** — bare `G` gives the console back to the Z80, and resumes it if it is parked; `G aaaa` restarts it at `aaaa`. |
| `R [name value]` | **Registers** — bare `R` shows PC, SP, AF, BC, DE, HL, IX, IY, the whole shadow bank, I, R, interrupt mode and flip-flops (`*HALT*` when the CPU is halted). `R name value` **sets one** and shows them again: `A F B C D E H L I R`, the pairs `AF BC DE HL IX IY SP PC`, the shadow set with a `'` (`AF'`, `HL'`, `B'` …), `IM` (0–2) and `IFF` (bit 0 IFF1, bit 1 IFF2, as `R` shows it). Setting `PC` also takes a halted CPU out of HALT, so `G` carries on from the new address with everything else intact. |
| `S [n]` | **Single-step** — `n` instructions (default 1), one line each: the next instruction (PC, bytes, mnemonic) and the registers after the step. Interrupts are held off for the whole sequence so a 50 Hz tick cannot hijack your trace; bare CR repeats; any key breaks out. |
| `U [aaaa [n]]` | **Unassemble** — `n` instructions (default 16): address, bytes, Z-80 mnemonic; `JR`/`DJNZ` show their target; knows the custom instructions by name; any key breaks out. |
| `T [n] [R]` | **Instruction history** — the last `n` (hex, default 16) instructions the Z-80 executed, oldest first: back-count, logical and physical address, bytes, mnemonic. A loop that repeats in place (`JR $`, `DJNZ $`, `LDIR`) is one line with its count (`X1023`). `R` adds a line per entry with `A F BC DE HL SP IX IY` as they were when that instruction started (newest 1024 entries). `T CLEAR` / `T OFF` / `T ON` empty / stop / resume recording. Recorded in hardware at zero CPU cost; survives `RESET CPU`. |
| `I aaaa` / `O aaaa dd` | Read / write a Z80 I/O port. |
| `MAP` | The four MMU frames: logical range → physical page. |
| `PHY` / `LOG` | Switch examine/deposit between the Z80's **logical** 64 KB view (default) and the **28-bit physical** SDRAM view (`0000000`–`7FFFFFF`, bypassing the MMU). The 64 KB block-RAM page at physical `0x8000000` is reachable through the logical view only. |
| `B [n aaaa [t] [word]]` | **Breakpoints** — four hardware slots. Bare `B` lists them. `B n aaaa` sets slot `n` (0–3) at a logical address (translated through the current MMU map; physical after `PHY`), type `X` (stop *before* executing it, the default), `R` or `W` (stop *after* the instruction that read/wrote it; the Z-80 runs at 10 MHz while an `R` or `W` slot is set). The hardware compares **physical** addresses, so the same logical address in another bank never matches. A hit parks the Z80 and prints `BREAK n T @ppppppp PC=aaaa`; `RUN` or `G` steps off and carries on. Naming a Forth **hook word** last makes a hit call that word instead of stopping (see below). |
| `BC [n]` | Clear breakpoint slot `n`, or all four. |
| `PANEL …` | **Virtual front panel** — a stand-in for the (not-yet-built) panel board: `PANEL ON`/`OFF`, `PANEL SW xxxxxxxx` (32 toggles), levers by name (`PANEL EXAMINE`, `RUN`, `STOP`, `STEP`, `RESET CPU` …) or number (`F1+` … `F9-`), `PANEL ENC` / `PUSH` / `ESC` (encoder and escape toggle). Each lever shows the panel engine's result line. |
| `RESET CPU` | Reset the **Z80 only** (its own `/RESET`: restarts at `$0000`; the MMU map, peripherals and memory keep their state). |
| `RESET SYSTEM` | Reset the **whole core** for ~1.3 ms, monitor included — the same depth as the OSD **Reset** item. The boot image and SDRAM contents survive, so the loaded image restarts; type the escape again to get the monitor back. |
| `F` | Leave to the raw Mecrisp **Forth** the monitor is written in (`mon` re-enters the monitor). |
| `?` / `H` | Help. |

Changing a register is exact: the first change after a stop lets the Z-80 finish
the instruction it stopped after (the T80 writes some results during the next
opcode fetch) by stepping one `NOP` it never sees, with PC and R put back, then
every register is loaded at once. The one side effect: changing a register on the
instruction right after an `EI` ends the `EI`'s one-instruction grace, so an
interrupt can come before that instruction.

The two `RESET` commands are deliberately wordy: `RESET` must be spelled out
(`RES` prints `? RES: RESET`) and always takes a target — `RESET C` / `RESET S`
are the shortest forms, there is no default, and a typo gets a `?`, never a
reset.

### 12.3 Breakpoint hooks: counting without stopping

Name a Forth word as the last argument of `B` and a hit calls that word
instead of stopping you; the Z80 then carries on and its console is never
touched. The classic use is a counter — define the word at the `F` prompt,
then set the breakpoint:

```
F
0 variable hits
: tally  2drop 2drop drop  1 hits +! ;
mon
PHY
B 0 0270100 X tally
RUN
```

`F` and `hits @ .` read the count while the machine runs; `B` lists the slot as `HOOK tally`, and `BC 0`
ends it. Under RomWBW, run `MZINFO` (§9.2) to get the physical address to put after `B 0`.
A hit parks the Z80 for about 80 µs, so a hook belongs at a place that is reached
hundreds of times a second, not a hundred thousand.

Ready-made hooks measure a piece of a program with the performance counters (§13):
`BP-PERF-START` where it begins and `BP-PERF-LAP` where it ends; `.PERF-LAPS` shows the result.
[The manual](doc/SSP_MANUAL.md#5-breakpoint-hooks) explains hooks in full, with examples: counting the BDOS calls a program makes,
stopping when a byte gets a certain value, and more.

### 12.4 A taste of it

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
meant.

### 12.5 Loading Forth source from a file

The monitor's Forth can compile source from a file on the MiSTer, so tools can
be kept on the PC and loaded when needed.

1. OSD → **SSP Source File** → pick the file. Nothing is reset; words you have
   already defined stay.
2. Enter the monitor, type `F`, and load it:

   ```
   F
   file-info          \ SIZE 1152 BLOCKS 2 GEN 1
   0 loadt            \ compile the text from block 0
   ```

The file may be up to 8 MB. **Block `n` is the 1 KB at offset `n`×1024**, and
there are two ways to lay text out from there:

- **Lines** ending in LF or CR LF, as many as you like. This is an ordinary text file; a line may be up to 255 characters.
- **Classic blocks**: 16 rows of 64 characters with no line ends.

| Word | Function |
|------|----------|
| `n LOADT` | Compile lines from block `n` up to a NUL byte, a Ctrl-Z (the end of a CP/M text file) or the end of the file. |
| `n LISTT` | Show those lines, numbered, without compiling. Any key stops. |
| `n LOAD`, `first last THRU` | Compile classic blocks. |
| `n LIST` | Show a classic block. |
| `n BLOCK ( -- addr )` | The block's 1 KB in memory, read only. |
| `FILE-INFO` | Size, block count and load count of the current file. |

[`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md) compares the two layouts, and shows how
to write a file that also loads in CamelFORTH.

Loaded text may itself use these words (four levels deep). An error stops the
load and says where: `STOPPED IN BLOCK 2 LINE 14`. A comment `( … )` or a
string cannot cross a line, and a block number is read in the current number
base like any other number.

**Try it: the Life benchmark.** The distribution has a ready-made file,
`ssp/lifebench.fs`: Conway's Game of Life, computed by the monitor's own processor
and drawn on the Dazzler screen and the front-panel LEDs. Pick it with **SSP Source
File**, enter the monitor, and type:

```
F
0 loadt
lb-all
```

It runs four boards and prints the time per generation for each. The words
`lb-dzsoup`, `lb-dzrp`, `lb-fpsoup` and `lb-fprp` run them one at a time. It draws by
writing to the Dazzler's window at `$A200` in the Z80's memory and changes the panel's
colors, so expect to restart whatever the Z80 was running.

**Several tools in one file.** `mkforthlib.py`, in the distribution, packs source
files into a library: each starts on a block boundary, and block 0 is an index in
comments. It makes libraries for CamelFORTH too
([`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md#a-library-many-files-in-one)).

```sh
python3 mkforthlib.py -o tools.fth --load util.fs  util.fs probes.fs
```

`0 LISTT` shows the index, `n LOADT` loads the file starting at block `n`, and
`--load` makes block 0 load the named files itself.

**Autoload.** With OSD **SSP Autoload: On**, the monitor compiles block 0 of
each new file on its own, and again after a monitor reset or an OSD **Reset**.
Block 0 is read as lines; it is taken as a classic block only if it holds
neither a line feed nor a NUL. Autoload happens while the monitor is waiting:
with the Z80 running, or at the `.` prompt before you start typing. It does not
happen at the Forth `F` prompt (type `mon`, or load by hand). Output printed
while the Z80 owns the console is not seen; if the load fails, the next
monitor banner says `AUTOLOAD FAILED`, and `0 LOADT` shows why.

Loading needs a Z80 boot image to have been loaded. The Z80 may run meanwhile; it is
paused for a fraction of a millisecond at a time.

### 12.6 Profiling a running program

`ssp/profile.fs` in the distribution is a profiler: it shows, live, where a Z80
program spends its time and what kinds of instructions it runs. The program keeps
running at full speed, with its console on the serial port, while the profile is on the video terminal.

1. Start the program with its console on the **serial port**.
2. OSD → **SSP Console: Video**, and **SSP Source File** → `ssp/profile.fs`.
3. OSD → **Enter SSP Monitor**, and type:

   ```
   F
   0 loadt
   profile
   ```

After some seconds of loading, the screen is redrawn every second:

```
 Z80 PROFILE  SAMPLING  12 s  48210 time samples  192840 instructions

TIME% instr%  addr  physical instruction        |MIX              instr%  time%
 37.8   33.4  0600  0270600  LD A, (1234h)      |Call, RST           0.0    0.0
 35.3   33.7  0603  0270603  LD (1235h), A      |Conditional call    0.0    0.0
 26.8   32.7  0606  0270606  JP 0600h           |Return              0.0    0.0
```

`T` and `I` order the list by time or by instructions, `P` pauses, `C` starts again from zero. `Q` closes the
view, and the sampling goes on in the background, also after `G`; `prof-view` opens the view again and `prof-off`
ends the sampling. [The manual](doc/SSP_MANUAL.md#6-the-profiler) tells how to read the figures, how to profile one part of a
program, and how the profiler works.

The profiler stays loaded until a **Reset SSP**.

### 12.7 Monitor firmware and housekeeping

- The monitor is a file, `mrz80-ssp.mrz`. Pick it (or a newer one) once with
  **SSP Monitor ROM**, and the MiSTer loads it every time the core starts; both
  launchers load it as well. The monitor restarts on the new file and the Z80
  keeps running throughout.
- The core also has a monitor built in, which runs when no file is loaded. It may
  be older than the file, so load the `mrz80-ssp.mrz` that came with your core.
- **A hung monitor?** The OSD's **Reset SSP** restarts the monitor processor
  and leaves the Z80 and its memory untouched. A hardware watchdog also caps
  the monitor's *transient* holds of the Z80 at ~4 ms, but a Z80 parked at a
  hung prompt is only released by **Reset SSP**.
- The monitor *is* Forth: the ODT command layer is a skin over a live,
  extensible RISC-V Forth dictionary — you can define new commands on the
  console itself at the `F` prompt. See [the manual](doc/SSP_MANUAL.md#8-writing-tools).

## 13. Clock, calendar and timers

- **Real-time clock (DS12887, ports `$70`/`$71`, AT-style index/data).** The
  MiSTer seeds the host's local time when the core loads and once a minute
  thereafter, so the clock is always valid with no setup; once software writes
  the time/calendar registers the periodic refresh stops overriding them. The
  time is re-read from the host on each core reset. The chip's 112 bytes of
  general-purpose RAM are volatile (not battery-backed, and not preserved
  across FPGA reconfiguration). Deviations from the real part: no square-wave
  output, DST stored but inert, and **no RTC interrupt** — the Z80 `INT` line
  belongs to the interval timer and the three ACIAs; software polls the RTC's
  register C. RomWBW's stock DS12RTC driver handles all of this.
- **Benchmark timers (ports `$C0`–`$CF`).** Four 32-bit snapshot channels over
  two free-running counters: channels 0/1 tick at 1 ms (wrap ~49.7 days),
  channels 2/3 at 1 µs (wrap ~71.6 min). They start at zero when the FPGA is
  configured and are **never reset** — not by CPU reset, OSD reset or software
  — so they are monotonic from the moment of power-up: real timing
  measurements, not a software tick. A write to any port of a channel latches
  it; reads are side-effect-free and little-endian; elapsed time is
  `end − start` mod 2³². Four independent channels let your program and a
  monitor time things simultaneously. CamelFORTH exposes channels 0 and 2 as
  `MS@` / `US@`.
- **Interval timer (ports `$D0`–`$D7`).** A programmable millisecond timer
  (1–65535 ms, periodic or one-shot) and one of the four sources of the Z80
  `INT` pin (with the three ACIAs; use interrupt mode 1). `$D4` latches and
  reads a 32-bit count of elapsed ticks; `$D5`–`$D7` are reserved. RomWBW
  uses it as its 50 Hz system tick. While the SSP single-step sequencer is
  armed, `INT` is masked at the CPU (the timer keeps counting), so a tick
  cannot hijack your trace.
- **Performance counters (port `$D9`).** Twelve 64-bit counters of what the Z80 does:
  cache hits and misses, T-states, instructions, I/O operations, wait states, time and
  interrupts. They cost the program nothing and survive a reset. In CamelFORTH, load the
  words with `perf` and put `PERF-START` and `PERF-STOP` around the code to be measured;
  from the SSP monitor you can measure any program between two breakpoints (§12.3). The
  words are in [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md), "Performance counters".
- Bit-level register maps and programming examples for all four:
  [`HARDWARE.md`](HARDWARE.md).

## 14. Color graphics

For line graphics in the style of a Tektronix 4014, in one color, see §6.4.

Three kinds of graphics display can take the place of the terminal on the screen. The terminal goes
on underneath and keeps the keyboard, and it comes back as it was. **Enter SSP Monitor** shows
the monitor whatever is on the screen.

**If a program leaves its display up,** either of these brings the terminal back:

- `MZINFO DZOFF` at the CP/M prompt, which you may have to type without seeing it;
- **OSD → Settings → Graphics Device → Off**, which does not stop the program. Then set it
  back to **Auto**: the terminal stays.

### 14.1 Bitmap graphics

Full-color graphics with 256 colors: 320×200 pixels in the middle of the screen, or 320×180
filling it. They are in the 64 KB of on-chip RAM, which programs read and write like
other memory. The Dazzler (§14.2) draws bitmaps too, much coarser ones; in this guide and in the
OSD, "bitmap" on its own means the full-color graphics described here.

- **`MZSHOW`** (§9.2) shows a PNG image from CP/M.
- **`GFXDEMO`** shows all the colors, test grids and smooth scrolling. Any key goes on to
  the next one, Esc ends it. Start `diags/gfxdemo.bin` with **Boot Rom Image** (and
  **Boot Load Target** at SDRAM), or run `GFXDEMO` from the MrZ80 utilities disk (§9.2).
- **`GLIFE!`** is Conway's Game of Life in color. In CamelFORTH (§9.3), standalone or under
  CP/M, type `INIT`, then
  `144 151 THRU` to load it, then `4000 1234 GLIFE!`: 4,000 cells at random places, and
  1234 stands for one particular start. A cell is green when it has just been born and gray
  while it lives on; red shows where one has just died. Any key ends the game and brings
  the terminal back. At 25 MHz it does about 5 generations a second at first, and 10 when the
  board has calmed down. How to place your own cells and choose the colors is in
  [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md), "Life in color".
- **Your own programs** use ports `$DC`–`$DE`: see
  [`doc/GRAPHICS.md`](doc/GRAPHICS.md), which has a complete example and routines for
  scrolling.

While a bitmap is on the screen the Dazzler's display is hidden. Bitmaps share memory with the
TMS9918A (§14.3): a program for one draws over the display of the other.

### 14.2 The Dazzler

The core emulates the **Cromemco TV Dazzler** (1976, the first commercial
S-100 color graphics card) at ports `$0E`/`$0F`, drawn **over** the
text screen. A program chooses between detail and color: 32×32 or 64×64 squares, each in any
of 16 colors (or 16 shades of gray), or up to 128×128 that are only on or off, in one color for the
whole display. Three differences from the original board, all in your favour:

- **No DMA, no wait states** — the peripheral snoops the CPU's writes into a
  frame buffer window, so drawing costs the CPU nothing (the original cost ~15 %).
- **Digital color** at the terminal's 960×540 resolution, not NTSC composite.
- **A page, not a mode switch** — the Dazzler display replaces the terminal
  while enabled (port `$0E` bit 7) and gives it straight back when disabled.
  The terminal keeps running underneath and keeps the keyboard: you can type
  "blind" behind the graphics and it appears when the page switches back. The
  SSP monitor outranks the Dazzler, so **Enter SSP Monitor** is always an
  escape hatch from a hung graphics program.

The frame buffer is a 512-byte or 2 KB window of logical memory whose base
you program into `$0E`; element coding follows the original manual (each cell
a 4-bit intensity/color nybble, or 1 bit per cell in ×4 resolution; 2 KB
displays are four quadrants). One deliberate limitation of the snoop
architecture: **bytes already in memory before the Dazzler was enabled never
reach the screen** — a program must write the window once (which all classic
Dazzler software does).

Try `diags/dazzldemo.bin` as a boot image. Full port/element detail:
[`doc/DAZZLER.md`](doc/DAZZLER.md).

### 14.3 The TMS9918A

The video chip of the MSX, the ColecoVision and the TI-99/4A: 256×192 pixels in 15 colors,
built from tiles, with 32 sprites. It is at ports `$98` and `$99`, the same as in the MSX and in
RCBus and RC2014 systems with such a video board. So CP/M programs written for the chip
there can use it here without a change, and so can your own.

- **Programs for the ColecoVision's ports**, `$BE` and `$BF`, must be changed. Do not try them as they
  are: those ports belong to the memory management here.
- **Games for the MSX and the others** do not run: they need the rest of the machine as well.

There is nothing to set up: it appears when a program turns its display on. To try
it, run `TMSDEMO` from the utilities disk (§9.2), or load `diags/tmsdemo.bin` with **Boot Rom Image**: 16 bars, one for each color, with eight balls
moving in front of them. The two bars on the left are black, and the bottom third of the bars is
a fine checkerboard of single pixels. Any key ends it.

Changing **OSD → Settings → Graphics Device** to **Bitmap** or **Off**, even only on the way to
another setting, resets the TMS9918A. Its display does not come back until a program turns the
display on again: restart the program.

`WASTENOT` (§9.2) shows more of what the chip can do: all four display modes, scrolling text, and all
32 sprites at once.

Ports, memory and the differences from the original chip: [`HARDWARE.md`](HARDWARE.md), "TMS9918A".

### 14.4 Joysticks

Two game controllers connected to the MiSTer work as Cromemco's JS-1 joystick consoles, the ones made for the
Dazzler, at ports `$18` to `$1C`. Each has a stick and four buttons. Both the left stick and the
direction pad work.

There is nothing to set up for a controller the MiSTer already knows: buttons 1 to 4 are its A, B, X and
Y. To choose others, use the item for defining buttons in the MiSTer's own part of the OSD while the
MrZ80 core runs. Programs for the original read them without a change, except that they make no sound
through the consoles' loudspeakers. To see them from Forth, `HEX 18 PC@ .` shows the buttons (a pressed
one is a 0 bit). Ports: [`HARDWARE.md`](HARDWARE.md), "Joysticks".

### 14.5 LUNAR LANDER

A game in CamelFORTH that puts the machine's parts to work: the TMS9918A draws the Moon, the stars and
the lander, the floating point unit calculates the flight, the millisecond timer keeps it true to the
clock, and the first sound chip roars.

1. Load the block library: **8MB Disk Image** for standalone Forth and RomWBW's, or `FORTH.BLK` on the disk
   for CP/M (§9.3).
2. Check that **OSD → Settings → Graphics Device** is **Auto** or **TMS9918A**.
3. At the Forth prompt type `INIT` and then `lander`, in lower case. It takes some seconds. In RomWBW's Forth
   type `0 3 VOLUME 160 215 THRU` instead.
4. Type `LANDER`, in capitals. The first time it draws the lander at all its angles, for about four seconds.

Bring the lander down on one of the four pads, which are yellow. The number above a pad multiplies its 100
points; the small pads are worth more. Fuel you have left counts, and so does a soft touch. You have three
landers. Each landing leads to the next level, with less fuel and more speed at the start.

| | Joystick | Keyboard |
|---|---|---|
| Turn left, right | stick left, right | `A` `D`, or the arrow keys |
| Engine | stick up: the further, the more; button 1: full | `W` `S` or up and down, 10% each; space: full or off |
| Autopilot on or off | button 2 | `P` |
| Dots that show where you would fall | button 3 | `T` |
| End the game, then the program | button 4 | `Q` or Esc |

It is a landing when both feet are on a pad, and you come down at 3 m/s or less, move sideways at 2 m/s or
less, and stand within one step of upright. A speed is red while it is too high. Close to
the ground the view changes to a closer one.

The Moon pulls with 1.622 m/s², and the lander has the thrust and the fuel consumption of the Apollo one,
so it gets lighter and livelier as it burns fuel. The lander keeps its speed until the engine
changes it: to stop, turn the other way and burn. If nobody plays, the autopilot flies a demonstration;
any button or key ends it.

The versions of CamelFORTH that use the core's custom instructions (§9.3) draw 60 frames a second, the others
about 45. The flight takes the same time in both. How it works: [`forth/lander/README.md`](forth/lander/README.md).

## 15. Custom Z-80 instructions (for programmers)

The T80 core implements a few extra instructions in previously-undefined
`ED`-prefixed slots — on a stock Z-80 (and any other software) they are
harmless 2-byte NOPs. None of them affect the flags. They exist to speed up
threaded Forth, and the disassemblers in this project (§9.3, §12) print them
by name. Apart from these the CPU is a Z-80, including the undocumented
instructions software relies on (the `IXH`/`IXL` halves, `SLL`, and the
`DD CB`/`FD CB` forms that copy the result into a register); `HARDWARE.md`
§"Undocumented Z-80 instructions" has the details. The machine passes every
test of the `ZEXDOC` and `ZEXALL` instruction exercisers; that section also
lists the other test results and the two small flag differences that remain.
The extra instructions are:

| Mnemonic | Encoding | Operation | T-states | Stock-Z80 equivalent |
|----------|----------|-----------|---------:|----------------------|
| `F_NEXT` | `ED 92` | `PC ← (DE)`; `DE ← DE+2` | 14 | the Forth `NEXT` primitive: 7 instructions, 38 T |
| `PUSHIX rr` | `ED C5/D5/E5` | store BC/DE/HL at `IX−1,IX−2`; `IX ← IX−2` | 14 | 4 instructions, 58 T |
| `POPIX rr` | `ED C1/D1/E1` | load BC/DE/HL from `(IX)`; `IX ← IX+2` | 14 | 4 instructions, 58 T |
| `F_ENTER` | `ED 90 xx` | push DE on the `IX` stack; `DE ←` the word's body; then `F_NEXT` | 20 | a colon definition's code field and `ENTER`: 55 T |
| `F_DOVAR` | `ED 91 xx` | push BC; `BC ←` the word's body; then `F_NEXT` | 21 | a VARIABLE's code field and `DOVAR`: 60 T |

`PUSHIX`/`POPIX` treat `IX` as a downward-growing stack pointer (CamelFORTH's
return-stack layout); the register pair comes from the currently selected
(`EXX`) bank. No *assembler* knows these mnemonics — emit them as
`DB 0EDh,092h`, exactly as you would have coded undocumented opcodes in 1979.
`F_ENTER` and `F_DOVAR` are code fields — the start of a Forth word, whose
body begins three bytes after the start of the instruction (the CPU does not
read the byte `xx`) — so every colon definition and VARIABLE starts with one
instruction instead of a `CALL` to a routine.
CamelFORTH wraps them in macros, switched on together by the build define `CUSTOM`, so one source builds
for a stock Z-80 or for this core, and the custom kernels verify at startup
that the CPU really implements them. The gain depends on the program: `F_NEXT` and
the `IX` stack instructions made a simple Forth loop about 30 % faster on the
board, and `F_ENTER` and `F_DOVAR` took a further 12–13 % off the time of a Game
of Life benchmark. These gains were measured with the CPU at 10 MHz; it now runs at
25 MHz by default, which speeds up both sides of the comparison. Details and
cycle-level comparison:
`HARDWARE.md`, "Custom CPU instructions", and
`doc/custom-forth-instructions.md`.

## 16. Troubleshooting

**The machine looks dead — no video activity, no serial output.**
Normal on a cold start: there is no boot ROM, so the Z-80 is held in reset
until a Boot Rom Image is loaded (the OSD says *Load a Boot ROM to
start*). Pick one (§4).

**It boots into a bad image / hangs at power-up.**
The sticky selection auto-loads before anything else. Open **Boot Rom Image**
and press **Backspace** in the file picker to clear it, then choose a working
image. (A hard reset also discards the loaded image, but the sticky name
survives until cleared and is loaded again the next time the core starts.)

**The video terminal is black, and its title line says `DDR3 memory does not answer`.**
The terminal keeps its text in the MiSTer board's DDR3 memory, and that has stopped answering the core. Programs go on
running; the serial consoles and the SSP monitor still work. Reset the machine. If the message comes back, turn the
MiSTer off and on.

**Nothing on a VGA monitor.**
The shipped build has no analog video (§8.2); connect an HDMI display.

**No response when typing on the serial console.**
Check the OSD **Baud Rate** matches your terminal (default 115200 8N1), that
**Serial at $82** names the port you actually connected (HPS Port or User Port), and
try **Flow Control: None**. On the MiSTer's Linux the device is `/dev/ttyS1`. For the USER port, recheck the pinout
(§6.3) — and remember the signals are 3.3 V.

**RomWBW lists two ACIAs, not three.**
**Flow Control** is RTS/CTS, and nothing drives the CTS pin of the USER connector: the cable has no CTS wire, or
nothing is connected. RomWBW then takes the User port for absent (§6.2). Set **Flow Control: None**, save the
settings (§5), and choose **Reset**. If it was None before, loading the core again has brought back the saved setting.

**The video terminal shows nothing but the OSD works.**
The console software drives may be on the serial port (RomWBW's boot console
is unit 0 by default); connect there, or press the space bar twice on the keyboard at the
boot-loader prompt to take the video console (RomWBW's `AUTOCON`).
Standalone CamelFORTH asks at start-up and settles on the serial port after ten
seconds; restart it and press the space bar on the keyboard (§9.3).

**A graphics display stays on the screen, and typing shows nothing.**
A program ended without turning its graphics off. The terminal is still working underneath:
type `MZINFO DZOFF` at the CP/M prompt, even though you can't see it, or choose **Reset** in
the OSD (§14).

**The title line says `Tektronix 4014`, and the text is gone.**
Press **Shift-Home**: it shows the text again. If what you type still does not appear there, a program has ended
without leaving the 4014 (§6.4). Choose **Reset** in the OSD.

**`MZSHOW` or `GLIFE!` says there are no bitmap graphics.**
**OSD → Settings → Graphics Device** is set to TMS9918A or Off: set it to Auto. If it is not there
or is set to Auto, the core is older than the program: install the core from the same
distribution, then load the core again.

**CP/M cannot access storage.**
For the mounted image: is one mounted (**SD card image**)? Try **Reset after
Mount = Yes**, or re-mount. For the physical socket: is a card inserted and
seen? Run `diags/sdcardtest.bin` for the controller diagnostics, and check
`HARDWARE.md`'s board-configuration table for your I/O board. A mounted image
can be swapped at any time; an in-flight transfer aborts.

**Pasted text loses characters.**
On the HPS port, the terminal program must use hardware flow control: `screen /dev/ttyS1 115200,crtscts`. On the User port without
flow control, paste at most about 4,000 characters at a time (§6.2).

**Characters drop during a serial file transfer.**
Known `DOWNLOAD.COM` limitation at high baud (§6.2): use 2400 or 9600, which
have proven reliable.

**`^]` does not enter the SSP monitor.**
Check **SSP Enable** and **Serial Escape** are On. Note `^]` is *not*
recognised while the Z80 is already parked; use the OSD **Enter SSP Monitor**
item instead (it needs no escape). If the monitor itself seems hung, **Reset
SSP**.

**The front-panel LEDs are dark.**
Check global brightness (port `$A0`; `MZINFO PANEL BRIGHTNESS +`), the OSD
**Panel Profile** (must be Software or a profile that maps LEDs) and
that a `.FPP` file with a valid header is loaded. The LED data line is
`USER_IO[6]` (USER pin 9); the strip needs its own 5 V supply and a common
ground, and some strips need a level shifter on the 3.3 V data line (§11).
With no profile file the defaults are the identity map — dim red OFF, bright
red ON.

**No sound.**
The chips are muted for 200 ms after every reset (DC-filter settle) — wait a
moment. Check the OSD **PSG Stereo** setting and the software's volume/mixer
registers (`MZINFO PSG` dumps them and can play a tone). RomWBW's `TUNE.COM`
has its own chip probe if you suspect the driver.

**The machine is unresponsive in general.**
OSD **Reset** (restarts the loaded image, keeps SDRAM), then power-cycle the
MiSTer if needed. Remember: a *hard* reset discards the boot image — re-select
it afterwards.

## 17. Known limitations

- **No analog VGA.** The SD socket uses the pins the analog video output
  shares with it (§8.2); use HDMI.
- **Serial file transfers** with `DOWNLOAD.COM` can drop characters at high
  baud rates; 2400 and 9600 are reliable (§6.2).
- **The physical front-panel board** (switches, levers, encoder) is not
  available yet. The LED strip works today; the SSP monitor's `PANEL` command
  stands in for the switches (§11).
- **ESP Link** does nothing useful yet: leave it Off (§5).

## 18. License and credits

**Origin.** A port of Grant Searle's
[MULTICOMP](http://searle.x10host.com/Multicomp/) pick-and-mix computer to the
MiSTer by Louis Mamakos; earlier MiSTer ports by Cyril Venditti, Fred VanEijk,
Mario Smit, honupata and S0urceror (who connected the MiSTer UART and made the
core remotely usable). The full third-party component list — T80, the Sowerbutts
MMU, the Sorgelig/Stan Hodge SDRAM controller, the Searle ACIA/terminal, the
YM2149 system, CamelFORTH, Mecrisp-Quintus, RomWBW and more — with authors,
sources and licences, is in [`README.md`](README.md), "Credits & origin".

**License (from the README).** By downloading the software and VHDL project
you agree to the following: the original copyright owners of the ROM contents
are respectfully acknowledged. Use of the contents of any file within your own
projects is permitted freely, but any publishing of material containing whole
or part of any file distributed here, or derived from the work done here, will
contain an acknowledgment back to Grant Searle and a link back to his page. Any
file published or distributed that contains all or part of any file from here
must be made available free of charge.

## 19. Where to read more

| Document | Contents |
|----------|----------|
| [`README.md`](README.md) | project overview, credits, full third-party list |
| [`doc/OVERVIEW.md`](doc/OVERVIEW.md) | the narrative technical tour: the machine, the CP/M environment, the OSD, blinkenlights, CamelFORTH, the SSP |
| [`HARDWARE.md`](HARDWARE.md) | authoritative memory map, bit-level I/O port maps, boot/reset semantics, SD board options, custom instructions |
| [`doc/ARCHITECTURE.md`](doc/ARCHITECTURE.md) | the whole machine in one block diagram, with the port map and file-load targets |
| [`Components/FRONTPANEL/README.md`](Components/FRONTPANEL/README.md) | front-panel datasheet: registers, profile file format, capture chain |
| [`doc/SIGNAL-CAPTURES.md`](doc/SIGNAL-CAPTURES.md) | the capture-chain bit map (which LED is which signal) |
| [`Components/FRONTPANEL/tools/fpprofile.md`](Components/FRONTPANEL/tools/fpprofile.md) | authoring front-panel profiles (YAML → `.FPP`) |
| [`doc/SSP_MANUAL.md`](doc/SSP_MANUAL.md) | the SSP monitor in use: running and stopped Z80, breakpoint hooks, the profiler, writing your own tools |
| [`doc/FORTH-STORAGE.md`](doc/FORTH-STORAGE.md) | Forth source and data: blocks, text files, slices, volumes and partitions, in CamelFORTH and the monitor |
| [`doc/FORTH-GLOSSARY.md`](doc/FORTH-GLOSSARY.md) | the CamelFORTH word glossary |
| [`doc/custom-forth-instructions.md`](doc/custom-forth-instructions.md) | the custom Z-80 instructions and what they do for Forth |
| [`nsbasic/README.md`](nsbasic/README.md) | North Star BASIC for CP/M: the programs, their files, and the source |
| [`doc/BASIC.md`](doc/BASIC.md) | legacy BASIC keyword reference and example programs |
| [`doc/GRAPHICS.md`](doc/GRAPHICS.md) | bitmap graphics: memory, ports, drawing, scrolling |
| [`doc/DAZZLER.md`](doc/DAZZLER.md) | the Cromemco Dazzler page: ports, element coding, page model |
| [`doc/FLOATING_POINT.md`](doc/FLOATING_POINT.md) | the floating point unit: commands, number formats, examples |
| [`doc/BUILDING.md`](doc/BUILDING.md) | building the distribution from source and copying it to a MiSTer |
