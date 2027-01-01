# MrZ80 hardware reference

This is the reference for people writing software for the MrZ80, or setting up
an unusual board: every I/O port, the memory map, what each kind of reset does,
and the build options. If you just want to use the machine, start with the
[user guide](USER.md) instead.

* [I/O port map (summary)](#io-port-map-summary)
* [Memory map](#memory-map)
* [DDR3 memory](#ddr3-memory): what the video terminal keeps in the MiSTer board's own memory
* [Boot, reset and image loading](#boot-reset-and-image-loading)
* [Build configuration](#build-configuration-conditional-compilation)
* [I/O port map (reference)](#io-port-map-reference): storage, SD card board
  options, terminal and serial, MMU, timers, clock, sound, front panel
* [System Support Processor (SSP) monitor](#system-support-processor-ssp-monitor)
* [Undocumented Z-80 instructions](#undocumented-z-80-instructions)
* [Custom CPU instructions](#custom-cpu-instructions)

## I/O port map (summary)

One row per device; ranges are inclusive.  Port ranges are not contiguous —
everything not listed here is unmapped.  Register-level detail for each device
is in the [I/O port map (reference)](#io-port-map-reference) section below.

| Port range       | Device                                                            |
|------------------|-------------------------------------------------------------------|
| `0x0E`-`0x0F`    | Cromemco "TV Dazzler" color graphics                             |
| `0x18`-`0x1F`    | Joysticks (Cromemco D+7A with two JS-1 consoles)                   |
| `0x50`-`0x51`    | PSG device 1 (YM2149 / AY-3-8910)                                |
| `0x60`, `0x68`   | PSG device 2 (YM2149 / AY-3-8910; non-contiguous DATA/SELECT)    |
| `0x70`-`0x71`    | DS12887 real-time clock                                           |
| `0x80`-`0x81`    | Video terminal, Tektronix 4014 and keyboard (6850 ACIA model; RomWBW ACIA unit 1) |
| `0x82`-`0x83`    | Serial port, buffered UART (6850 ACIA model; RomWBW ACIA unit 0) |
| `0x84`-`0x85`    | The other serial port (6850 ACIA model; RomWBW ACIA unit 2)       |
| `0x88`-`0x8F`    | SPI SD card controller (physical SD socket)                        |
| `0x90`-`0x97`    | HPS image block device (mounted image file)                        |
| `0x98`-`0x99`    | TMS9918A video display processor                                   |
| `0xA0`-`0xA7`    | Front-panel subsystem control                                      |
| `0xA8`-`0xAF`    | Indicators of the screen's title line                              |
| `0xB0`-`0xBF`    | MMU register window                                                |
| `0xC0`-`0xCF`    | Benchmark timers                                                   |
| `0xD0`-`0xD7`    | Interval timer (interrupt source + tick counter)                   |
| `0xD8`           | CPU speed                                                          |
| `0xD9`           | Performance counters                                               |
| `0xDA`-`0xDB`    | Floating point unit                                                |
| `0xDC`-`0xDF`    | Bitmap graphics                                                    |
| `0xF8`-`0xFF`    | Front-panel sense ports (read) and output latches (write)          |

Note: `0x38`, the ROM-disable port on some other machines, is unmapped here. Writes
to it do nothing.

## Memory Map

Pages are 16K each (14 bits). The physical address is 28 bits, or 256 MB: the
lower 128 MB is SDRAM, and the first 64 KB of the upper half is on-FPGA block RAM,
which also holds the frame buffer of the bitmap graphics page (`0xDC`-`0xDF`) or the video
memory of the TMS9918A (`0x98`-`0x99`).

```
1MB    =  0x10 0000
8MB    =  0x80 0000
120MB  = 0x780 0000
128MB  = 0x800 0000

Physical address:
27 26 25 24.23 22 21 20.19 18 17 16.15 14 13 12.11 10 09 08.07 06 05 04.03 02 01 00
\--- high pg# --/ \-- low order page # -/ \---- In-page low order address bits ---/

Logical (Z-80) address:
                                    15 14 13 12.11 10 09 08.07 06 05 04.03 02 01 00
                                    \pg#/ \---------- offset in 16K page ---------/
```

When bit 27 is zero, the address is in SDRAM. When bit 27 is one, it is in the
block RAM.

| Memory Address  | 16K Page #  |  High MMU   |   Low MMU   | Physical   |
|-----------------|-------------|-------------|-------------|------------|
| SDRAM Start     |     0       |     0 /  0  |    0 / 0    | 0x000 0000 |
| SSP source file |    7168     |  0x1C / 28  | 0x00 / 0    | 0x700 0000 |
| SDRAM Disk Img  |    7680     |  0x1E / 30  | 0x00 / 0    | 0x780 0000 |
| SDRAM Disk End  |    8191     |  0x1F / 31  | 0xFF / 255  | 0x7FF FFFF |
| SDRAM End       |    8191     |  0x1F / 31  | 0xFF / 255  | 0x7FF FFFF |
| Block RAM Start |    8192     |  0x20 / 32  | 0x00 / 0    | 0x800 0000 |
| Block RAM End   |    8195     |  0x20 / 32  | 0x03 / 3    | 0x800 FFFF |


After a reset the MMU maps the four 16K frames like this. Frame 0 depends on
where the boot image is: SDRAM page 0 normally, or block RAM when the image was
loaded with **Boot Load Target = Block RAM**.

| 16K Page Frame  |  Page Number | Upper | Lower |
|-----------------|--------------|-------|-------|
| 0 (0000-3FFF), boot image in SDRAM     |      0       | 0x00  | 0x00  |
| 0 (0000-3FFF), boot image in block RAM |    8192      | 0x20  | 0x00  |
| 1 (4000-7FFF)   |      1       | 0x00  | 0x01  |
| 2 (8000-BFFF)   |      2       | 0x00  | 0x02  |
| 3 (C000-FFFF)   |      3       | 0x00  | 0x03  |


So the SDRAM Disk Image is at page 7680 (0x1E00), i.e. page# 7680 x 16K
(0x4000) = physical byte address 0x07800000:

```
 0  1  1  1  1  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0  0
27 26 25 24.23 22 21 20.19 18 17 16.15 14 13 12.11 10 09 08.07 06 05 04.03 02 01 00
\--- high pg# --/ \-- low order page # -/ \---- In-page low order address bits ---/
       0x1E                 0x00
```

This matches the download path in `MrZ80.sv`:
`dl_dsk_base = SDRAM_TOP - (slot+1)*8MB` with `SDRAM_TOP = 0x8000000` and
`DSK_IMAGE_SIZE = 0x0800000`, so the first RAM disk (slot 0) lands in the
top 8 MB at `0x7800000`. The slot is `ioctl_index[15:8]`, 0 for every load
today; bits 7:6 say which of the item's extensions the file matched (0 for
`.DSK`, 1 for `.RAM`), so both land in the same place.

OSD file indices (`ioctl_index[5:0]`): 1 = `.BIN` boot image (SDRAM at 0, or
block RAM), 2 = `.RAM` or `.DSK` RAM disk, 3 and 4 = reserved for larger RAM-disk
images (SDRAM, same slot/base scheme as index 2), 5 = front-panel profile
file (`FC5`; goes to `FrontPanel_Subsystem`, never to SDRAM), 6 = SSP monitor
ROM (`FC6`, `.MRZ`; goes to the SSP's 128 KB ROM, never to SDRAM, and does not
reset the Z-80), 7 = SSP source file (`FC7`, any name; SDRAM at
`0x7000000`, 8 MB; resets nothing, the Z-80 is held off the bus while it is
written).

The source-file window, pages 7168-7679 (`0x1C00`-`0x1DFF`), is ordinary SDRAM
to the Z-80: software that maps those pages through the MMU and writes them
overwrites the loaded file. It is also where the second RAM-disk slot would
fall.

## DDR3 memory

The MiSTer's main board, the DE10-Nano, has 1 GB of DDR3 memory of its own. It belongs to the ARM processors,
which run Linux, but the FPGA can use it as well. The MrZ80 keeps the contents of its video terminal there:
the text with its scrollback, and the Tektronix 4014's frame buffer.

**The Z-80 cannot reach it.** It is not in the 256 MB of the memory map above, no MMU page leads to it, and
the SSP does not use it either. The Z-80's memory is the SDRAM module and the block RAM. A
program sees the DDR3 only through what the terminal does at ports `0x80` and `0x81`, and gives up
neither memory nor time for it.

### Who has which part

Addresses in this section are those of the ARM processors, in hexadecimal. They have nothing to do with the
Z-80's physical addresses.

| Address | Size | Used by |
|---|---|---|
| `00000000`–`1FEFFFFF` | 511 MB | Linux and the MiSTer's software |
| `1FF00000`–`1FFFFFFF` | 1 MB | not given to Linux; the MrZ80 leaves it alone |
| `20000000`–`217FFFFF` | 24 MB | the MiSTer's scaler: three frames of 8 MB each, on their way to the HDMI output |
| `21800000`–`237BAFFF` | 32 MB | kept free for the MiSTer's own displays, such as its menu |
| `237BB000`–`2FFFFFFF` | 200 MB | not used by the MrZ80 |
| `30000000`–`3FFFFFFF` | 256 MB | **the MrZ80**; it can reach no other part |

The MrZ80 uses 3 MB of its 256:

| Address | Size | Contents |
|---|---|---|
| `30000000`–`30185FFF` | 1.5 MB | the Tektronix 4014's frame buffer |
| `30186000`–`301FFFFF` | 0.5 MB | free, the rest of the 4014's 2 MB |
| `30200000`–`302FFFFF` | 1 MB | the video terminal's text: both screens and the scrollback |
| `30300000`–`3FFFFFFF` | 253 MB | free |

Everything else that drives the display has its memory on the FPGA: the bitmap graphics and the TMS9918A in the
block RAM at `0x8000000`, the Dazzler and the SSP monitor's screen in small memories of their own.

### The terminal's text

- **512 rows of 256 cells,** and 8 bytes for a cell. Row *r*, column *c* is at `30200000` + *r* × 2048 + *c* × 8.
- **A cell** uses 40 of its 64 bits: the character (10 bits), the two colors (8 bits each, and a bit each for
  "the default color"), and the attributes. The others are 0.
- **The rows** are two screens of 27, the normal one and the one for editors, and 458 for the scrollback. That
  is where its length comes from. The rows have room for 256 cells, so 80 and 132 columns make no difference.
- **Scrolling copies nothing.** A table in the FPGA says which row of the memory is at which place on the
  screen, so the order of the rows in the memory says nothing about the order on the screen.

### The 4014's frame buffer

- **780 rows of 1,040 bytes,** one byte for a dot. Only 1,024 of each row can be addressed by a program.
  A row begins every 2,048 bytes, the top one first: dot (*x*, *y*) is at `30000000` + (779 − *y*) × 2048 + *x*.
- **A byte tells the age of its dot,** which is how new strokes can glow and settle:

| Byte | Dot |
|---|---|
| `00` | dark |
| `01` | stored, and settled |
| `80`–`FF` | stored, and struck in the frame with this number, modulo 128 |
| `40`–`7F` | written through, and struck in the frame with this number, modulo 64 |

### Speed

The MrZ80 has a port to the DDR3 that is 64 bits wide and runs at 50 MHz: 400 MB/s at the most. Linux and the
scaler use the same memory at the same time, through ports of their own.

| Use | MB/s |
|---|---|
| The terminal's text, read for the screen | 1.0 at 80×25, 1.7 at 132×27 |
| The 4014's frame buffer, read for the screen | 49 on average, 62 while its rows are drawn |
| The 4014's dots growing older | 1.6 read, less written |
| Drawing and erasing on the 4014 | what is left: 245, and 184 at the worst |

- The text is read all the time, also while another display is shown. The 4014 uses the memory only
  after a program has switched to it.
- **The wait for an answer** varies, because others use the memory, too. In an hour of writing at full speed, with Linux
  reading memory on both of its processors for most of it, the longest was 1.9 µs. So rows are read ahead into small
  buffers on the FPGA, and the screen does not depend on a quick answer: a row of text may take 500 µs, and one of the
  4014 about 14.
- **Who comes first,** when several want the memory: the rows of text for the screen, the 4014's rows, the 4014's other
  reads, then writing text, and last writing to the 4014.

### Reset, and when it does not answer

- **Loading the core** does not clear the DDR3, and other cores use the same addresses. So the terminal clears
  both of its screens before it shows them, and the 4014 erases its display before it is first used.
- **A machine reset** clears the terminal's screens and forgets the scrollback. The 4014's display is
  erased, too.
- **If there is no answer** for 0.1 s, the terminal goes on without this memory: it takes what programs send,
  so they keep running, and keys and replies work. The title line says `DDR3 memory does not answer`, and the screen below it is
  black, until a machine reset. The serial ports and the SSP monitor's screen do not need the DDR3. `diags/textmem.bin` tests
  the part with the text ([`USER.md`](USER.md) §9.5).

### For those who change the core

All of it goes through one module, [`Components/DDR3/ddr3_port.vhd`](Components/DDR3/ddr3_port.vhd), which `MrZ80.sv`
sets up for three readers and two writers. A new user is another reader or writer there, with an
address from `30300000` on. The rules at the top of that file matter: a transfer that is broken off can block the port
until the MiSTer is switched off. The designs, with all measurements:
[`doc/TERMINAL_DDR3_DESIGN.md`](doc/TERMINAL_DDR3_DESIGN.md) and [`doc/TEK4014_DESIGN.md`](doc/TEK4014_DESIGN.md).

## Boot, reset and image loading

### No ROM in the FPGA load

The FPGA core contains **no boot ROM**. Everything the Z-80 runs at power-on
comes from a boot image (`.BIN`) that the HPS (the ARM side of the MiSTer)
streams into memory through the `ioctl` download path. Selecting which bootable
software runs is therefore done entirely in the OSD with the
**Boot Rom Image** item (`FC1`, file index 1); nothing about any particular
image is compiled into the core.

Until a boot image has been loaded, the internal flag `bin_loaded` (in
`MrZ80.sv`) is clear and the Z-80 is **held in reset**. The core will then
look dead: no video activity from the CPU, no serial output. This is expected;
select a Boot Rom Image in the OSD.

Once a `.BIN` download finishes, `bin_loaded` is set, the CPU is released
once nothing more has been loaded for 3 s, and the MMU reset map
points logical frame 0 at SDRAM page 0 so the image starts at `0x0000`
(see the memory map above). With the debug option
**Boot Load Target = Block RAM** the image goes to the on-chip block RAM
instead and frame 0 maps to the block RAM page; `bin_loaded` is still set so
the CPU runs.

### When the HPS loads a file

The HPS writes to the core in exactly these situations:

1. **You pick a file in the OSD** (any of Boot Rom Image, 8MB Disk Image,
   Front Panel Profiles, SSP Monitor ROM, SSP Source File). The file is streamed in immediately. The HPS also
   remembers the file name for that menu item (see "Sticky" below).
2. **The core is started** (power-up, or the core is (re)loaded by the
   MiSTer menu / FPGA reconfiguration). For each `FC` item that has a
   remembered file name, the HPS loads that file automatically, before the
   Z-80 runs. The HPS holds `status[0]` (OSD Reset) high while it does this
   and restores the saved OSD settings only afterwards.

The HPS does **not** reload files on any reset that happens while the core
stays running (OSD Reset, the user button, mount reset, the framework `RESET`
described below). Those only reset the CPU/state in the core; whether the
image is still there afterwards is decided by the table below.

Consequences of the "files are loaded before the settings are restored" ordering:

- An auto-loaded Boot Rom Image **always goes to SDRAM**, even if
  *Boot Load Target = Block RAM* is saved. Block RAM loading only works for a
  file you pick manually in the OSD.
- A `.RAM`/`.DSK` image is written into the top of SDRAM (slot base as in the memory
  map) and a `.FPP` profile into the front-panel subsystem; neither one starts
  the CPU. Only a `.BIN` sets `bin_loaded`.
- A `.BIN`, `.RAM`/`.DSK` or `.FPP` download holds the CPU in reset while it is
  in progress and until 3 s have passed without another load
  (`BOOT_HOLD_MS` in `MrZ80.sv`, `rtl/boot_hold.v`), so that a menu launcher
  (`.mgl`), which loads its files one after another, starts the CPU once, with
  everything in place. Any other download or an image mount during those 3 s
  extends the wait, but does not start one. The SSP is held only for the
  download itself and 65536 `clk_sys` cycles after it.
- The exception is an **SSP Monitor ROM** (`.MRZ`): the Z-80 keeps running and
  keeps the SDRAM. Only the SSP is held in reset while the file streams in; its
  ROM is first cleared, and the monitor restarts on the new image when the
  download ends. The SSP does not need a Boot Rom Image: it runs from its
  own ROM even while the Z-80 is held in reset.
- An **SSP Source File** resets nothing either. The Z-80 pauses while the file is
  written to SDRAM and then carries on; the monitor reads the file from there
  (see `USER.md` §12.5).

### "Sticky" `FC` selections and how to clear one

The `C` in `FC1`, `FC2`, `FC5`, `FC6`, `FC7` means the HPS stores the chosen file name per
menu item in the core's configuration area on the SD card and re-selects it at
every core start. That is what makes a Boot Rom Image "sticky": after you have
chosen it once, the core boots into it at power-up with no further action.

The stored name is not removed by any reset. **To delete a saved file specification,
open the item's file picker in the OSD and press the Backspace key.** (This is
a MiSTer OSD feature and is not advertised on screen.) After clearing:

- Nothing is unloaded from the running core: a currently running image keeps
  running, and its bytes stay in SDRAM.
- At the next core start, no file is loaded for that item. (A hard reset never
  reloads files, whether they are remembered or not.) With no Boot Rom Image saved the CPU stays held in reset until you
  select one.

Use Backspace to get out of a bad sticky boot image (for example one that
hangs the system) if you cannot otherwise get a working one selected, or to
return to the "nothing loaded" state.

### The different (re)start cases

| Case | How it happens | Z-80 | `bin_loaded` / loaded boot image | Files from HPS |
|------|----------------|------|----------------------------------|----------------|
| **Power-up / core (re)load** | FPGA configured, core loaded from the MiSTer menu | Held in reset until a `.BIN` has loaded | Starts clear | Every `FC` item with a saved file name is auto-loaded. A saved Boot Rom Image therefore boots by itself; with none saved, the CPU stays in reset |
| **Hard reset** | Framework `RESET` from the HPS; rising edge (the user button, `buttons[1]`, only resets the CPU, like OSD Reset: image and SDRAM kept) | Reset | **Cleared**: the image is discarded and the CPU is held in reset | **Not reloaded.** You must pick the Boot Rom Image in the OSD again. The front-panel profile (`.FPP`) is also cleared |
| **OSD Reset** | OSD item *Reset* (`R0`, `status[0]`) | Reset while asserted | **Kept**: the loaded image is restarted from `0x0000`. SDRAM is not re-initialised, so the image is intact | None |
| **Manual file load** | You pick a file in the OSD | Reset during the download and for 3 s after. An SSP Monitor ROM or SSP Source File does not reset it | `.BIN` sets it, `.RAM`/`.DSK`/`.FPP` leave it unchanged | The picked file only |
| **Post-download restart** | Automatic, end of a `.BIN`, `.RAM`/`.DSK` or `.FPP` download | Reset until nothing has been loaded or mounted for 3 s | Unchanged (a `.BIN` sets it) | None |

Rules of thumb:

- **OSD Reset restarts the software; hard reset removes it.** Use OSD Reset
  to restart a loaded image, and re-select the Boot Rom Image after a hard reset
  (or after a core reload with no saved Boot Rom Image).
- The SDRAM controller is initialised at power-up and on a hard reset
  (core reload), but never by OSD Reset, the user button or while a download is in
  progress (that would stall the HPS in the middle of a transfer).
- There is no ROM to switch off, so writes to port `0x38` are ignored.

## Build configuration: conditional compilation

Every macro the sources test — this project's, plus the framework macros in `sys/`
that bear on this core's configuration — and its state in this build.  Synthesis
macros are set in `MrZ80.qsf` as `VERILOG_MACRO` unless the table says otherwise.
VHDL has no preprocessor: everything tunable in the VHDL components is a
*generic*, listed with the block it belongs to (`HS_DIVIDER`, `CLKEDGE_DIVIDER`,
the MMU geometry, `NUM_LEDS`, and so on).

### Active

| Macro | Set in | What it selects |
|-------|--------|-----------------|
| `USE_STEREO` | `MrZ80.qsf` | the right-hand `BHG_audio_filter_mixer` in the vendored `YM2149_PSG_system` — stereo output (see the PSG section) |
| `USE_DUAL_PSG` | `MrZ80.qsf` | the second `BHG_jt49` — channels D, E, F, i.e. two PSGs |
| `MRZ80_SD_IGNORE_CD` | `MrZ80.qsf` | card-detect stops gating the secondary SD pins in `sys/sys_top.v` |
| `MRZ80_SD_FORCE` | `MrZ80.qsf` | SD signals always routed to the SDIO pins, at the cost of analog video on those pins |
| ``` `define SDRAM_CLK_100 ``` | `MrZ80.sv` (source-level, not the `.qsf`) | the SDRAM controller runs on the PLL's 100 MHz tap instead of 112 MHz |

Not a macro, but a build switch of the same kind: **`localparam FP_LIVE`** in
`MrZ80.sv`, **0** in this build.  0 = no front-panel board: `USER_IO[5]`
carries the free-running 500 kHz clock and the data pin is ignored (no board:
every panel input -- toggles, levers, encoder, escape toggle -- reads inactive, so
the sense ports `0xF8`-`0xFF` read 0 and the panel engine sits idle).  1 =
`fp_capture` drives `USER_IO[5]` with framed shift-clock bursts and reads the
board's 74HC165 chain on `USER_IO[4]`.  In either build the SSP can plug in a
**virtual board** (bridge registers `FP_VCTRL` / `FP_VFRAME0-2`, the monitor's
`PANEL` command): `fp_capture` scans those registers on the same schedule and
through the same checks, debounce and encoder logic, so the panel engine and the
sense ports behave exactly as they will with the board.
Set it to 1 only once the board's latch one-shot has been checked against the
framing described in `ssp/rtl/fp_capture.v`.

The net clocking, as built: `clk_sys` = 50 MHz for the whole computer (CPU, MMU,
peripherals, sound, SSP and `hps_io`), `clk_ram` = 100 MHz for the SDRAM
controller alone, and the Z-80 enabled one `clk_sys` cycle in two, three or five:
25 MHz by default, 16.7 or 10 MHz, chosen by the OSD's **CPU Speed** or by software (see
"CPU speed" below).

#### CPU speed

The T80 is clocked by `clk_sys` and advances one T-state at each clock at which its
enable is high. The length of every T-state is decided while it runs, so the speed can
change at any time. Two kinds of T-state are five clocks (100 ns) long at every speed:

- the one in which an I/O strobe (`IORQ` with `RD` or `WR`) is active, and the one of
  an interrupt acknowledge. A device sees the same strobes as at 10 MHz; the address
  is valid for one T-state, at least 40 ns, before and after them;
- all of them while the SSP has the Z-80 parked, steps it, loads its registers or
  starts a program through the reset vector, and while a read or write breakpoint is
  armed.

Memory strobes get shorter with the T-state. A read that has to go to the SDRAM holds
the CPU with `WAIT` until the data is there, about 200 ns: rarely one wait state at
10 MHz, one or two at 16.7 MHz, three or four at 25 MHz, and a few more when the
SDRAM is refreshing or still writing. Writes are completed in the background and
seldom wait. Block RAM needs no wait states at any speed.

#### SDRAM cache

Above 10 MHz most SDRAM reads are answered without wait states by a cache in the FPGA
(`Components/CACHE/sdram_cache.vhd`): 8 KB, direct-mapped, 2048 lines of 4 bytes, on
physical addresses. So changing the MMU map never makes it wrong, and two logical
addresses of the same byte always agree. Bytes whose physical addresses differ by a multiple of
8 KB share a line and displace each other.

- A read that misses fetches the whole line; the SDRAM delivers 4 bytes in the
  time of one.
- Every write goes to the SDRAM at once, and to the cache if the byte is there. The
  SDRAM is never out of date.
- Reads and writes through the MMU's direct-access port use it like any other.
- While something other than the Z-80's bus writes to SDRAM (the SSP's physical
  deposits, files loaded from the OSD), and during a reset, it is off. It then clears
  itself, which takes 41 us, before it is used again.
- At 10 MHz it is off: the SDRAM is fast enough there.

Software selects the speed with port `0xD8`:

| Bits | Read | Write |
|------|------|-------|
| 7 | 1 = the speed was selected by software, 0 = by the OSD | 1 = select the speed in bits 1:0, 0 = go back to the OSD's |
| 6 | 1 = running at 10 MHz because of an SSP data breakpoint | ignored |
| 5:2 | 0 | ignored |
| 1:0 | the speed set: 0 = 10 MHz, 1 = 16.7 MHz, 2 = 25 MHz | the same; 3 selects 25 MHz |

- The new speed holds from the instruction after the `OUT`.
- The latest choice counts: changing **CPU Speed** in the OSD ends the software's, and
  so does a reset. The OSD goes on showing its own setting, not the software's.
- Writing back a value that was read restores the setting it stood for.
- A core without this port reads `0xFF` there. Bits 5:2 tell the two apart.

The smallest divider is the constant `CPU_DIV_MIN` in `MicrocomputerZ80CPM.vhd`.
`MrZ80.sdc` reads it from there for the timing constraints, so no speed may use a
smaller one. `make -C sim cpu-speed` tests all this on the whole machine.

`sim/run_psg.sh` defines the same two sound macros as the `.qsf`, which is what
keeps the simulation lane testing the configuration the hardware is built with.

### Present but off

| Macro | Where | Effect if switched on |
|-------|-------|-----------------------|
| `MISTER_DUAL_SDRAM` | `sys/sys_dual_sdram.tcl`, which `MrZ80.qsf` never sources (it sources `sys/sys.tcl` and `sys/sys_analog.tcl`) | second SDRAM device wiring in `sys/sys_top.v`; also changes how the SD pins are routed |
| `MISTER_FB`, `MISTER_FB_PALETTE`, `MISTER_DOWNSCALE_NN`, `MISTER_SMALL_VBUF`, `MISTER_DISABLE_ADAPTIVE`, `MISTER_DISABLE_ALSA`, `MISTER_DISABLE_YC`, `MISTER_DEBUG_NOHDMI` | the MiSTer build system, not this repository | the framework's framebuffer, scaling, ALSA/YC and no-HDMI variants.  `MrZ80.sv` and `sys/` test these names; nothing here defines them, so the ports they guard are simply absent |
| `OSD_HEADER` | `sys/osd.v`, set by the MiSTer build system | the framework OSD reserves 24 header rows instead of 0 |
| `USE_I2S` | tested by the vendored `YM2149_PSG_system.sv`; not set here | the core would drive an I2S DAC interface itself; MiSTer's `audio_out` does that conversion, so it stays off |
| `ARCADE_SYS`, `USE_FB`, `USE_SDRAM`, `USE_DDRAM`, `DEBUG_NOHDMI` | commented out in `MrZ80.qsf` | **nothing at all in this tree** — these are stock MiSTer `.qsf` boilerplate, and no source here (this core or `sys/`) tests those names.  The framework's equivalents are the `MISTER_*` names above.  Keep them commented; deleting them is also harmless |

### Off in synthesis, and only meaningful in simulation

| Macro | Where |
|-------|-------|
| `SIMULATION` | `Components/YM2149/jt49_hdl/filter/jt49_dly.v` — zero-initialises the delay RAM so simulators start from a known state |
| `BENCH` | `Components/RISCV/femtorv32_gracilis_mrz80.v` (compiled; the local derivative of the vendored `femtorv32_gracilis.v`) and `utils.v` (not compiled) — benchmark/trace hooks kept from the vendored core |
| `verilator`, `QUIET`, `VERBOSE` | `Components/RISCV/utils.v`, which is not in the synthesis file list |
| `DEBUG`, `DEBUGNETS`, `DEBUGREGS`, `DEBUGASM`, `FORMAL`, `RISCV_FORMAL*` | `Components/RISCV/picorv32.v`, which is **not compiled** into this build (the SSP runs `femtorv32_gracilis_mrz80.v`); the file is kept for the CPU bakeoffs |
| `use_legacy_jt49` | `Components/YM2149/YM2149_PSG_system_tb.sv`, the vendored testbench, which is not in the synthesis file list |
| `SSP_REGS_VH` | include guard of the generated `ssp/rtl/ssp_regs.vh` |

Nothing else in the compiled sources is conditional.

## I/O port map (reference)

Every I/O port the machine decodes. The names in parentheses are the chip
selects in the "CHIP SELECTS" section of `MicrocomputerZ80CPM.vhd`, and the
source file for each device.

| Port(s)       | Width | Function                                                                                                  |
|---------------|-------|-----------------------------------------------------------------------------------------------------------|
| `0x0E`-`0x0F` | 2     | Cromemco "TV Dazzler" color graphics (`n_dazzlerCS`, `Components/DAZZLER/dazzler.vhd`). `0x0E` = enable + display base (A15..A9); `0x0F` = format (×4, 512 B/2 K, color/B&W, 4-bit word). Writes into the enabled display window are snooped from the memory bus (no DMA, no wait states); reads are status only. See `doc/DAZZLER.md`. |
| `0x18`-`0x1F` | 8     | Joysticks (`n_joyCS`, `Components/JOYSTICK/cromemco_d7a.vhd`): the MiSTer's first two controllers as a Cromemco D+7A board with two JS-1 consoles. `0x18` = buttons, `0x19`-`0x1C` = axes, `0x1D`-`0x1F` read 0. Read only. See below. |
| `0x38`        | 1     | Unmapped. There is no boot ROM to disable, so writes are ignored.        |
| `0x50`-`0x51` | 2     | PSG device 1, YM2149/AY-3-8910 (`n_psg1SelCS`/`n_psg1DatCS`, `Components/PSG/MrZ80_PSG.sv`). `0x50` = register SELECT, `0x51` = DATA; both read the selected register. RomWBW `AYMODE_COLECO`. Also reaches the stereo mixers. See PSG sound below. |
| `0x60`, `0x68` | 2    | PSG device 2 (`n_psg2DatCS`/`n_psg2SelCS`). `0x68` = register SELECT, `0x60` = DATA; both read the selected register (vibetune's "EB" second card). See PSG sound below. |
| `0x70`-`0x71` | 2     | DS12887 real-time clock (`n_rtcCS`, `Components/RTC/ds12887.vhd`). AT-style index/data pair: `0x70` = register index, `0x71` = selected register. See below. |
| `0x80`-`0x81` | 2     | Video terminal and keyboard (`n_interface1CS`, `Components/VT220/`), 6850 ACIA programming model. RomWBW video console (ACIA unit 1). See Serial-like devices below. |
| `0x82`-`0x83` | 2     | bufferedUART (`n_ser82CS`). Serial console, 6850 ACIA programming model. RomWBW boot console (ACIA unit 0). See Serial-like devices below. |
| `0x84`-`0x85` | 2     | The other bufferedUART (`n_ser84CS`). The OSD's **Serial at $82** exchanges the chip selects of the two serial ports. RomWBW ACIA unit 2. |
| `0x88`-`0x8F` | 8     | SPI SD card controller (`n_sdCardCS`, `sd_controller.vhd`). Talks only to the physical SD socket. Register offset via `cpuAddress(2 downto 0)`. See SD storage below. |
| `0x90`-`0x97` | 8     | HPS image block device (`n_blockDevCS`, `Components/SDCARD/hps_blockdev.vhd`). Same register layout as the SD controller plus image-size registers; storage is an image file on the MiSTer Linux side, mounted from the OSD. See SD storage below. |
| `0x98`-`0x99` | 2     | TMS9918A video display processor (`n_tmsCS`, `Components/VDP18/tms9918.vhd`). Unmapped while the OSD's **Graphics Device** is Bitmap or Off. `0x98` = data, `0x99` = control and status. See below. |
| `0xA0`-`0xA7` | 8     | Front-panel subsystem control window (`n_fpSubsysCS`). See Front-panel I/O register map below.            |
| `0xA8`-`0xAF` | 8     | Which signals the title line's 16 indicators show (`n_fpIndCS`, in the same block). `0xAB`-`0xAF` reserved, read 0. See Title line below. |
| `0xB0`-`0xBF` | 16    | MMU register window (`n_mmuCS`). 4 frame-mapping low bytes at `+0..+3` (Z2-compatible), 4 high bytes at `+4..+7`, direct-access pointer at `+8..+11` (little-endian), direct-access data port at `+12`. |
| `0xC0`-`0xCF` | 16    | Benchmark timers (`n_timerCS`, `BenchTimer`). Four 32-bit snapshot channels: ch0/ch1 1 ms/tick, ch2/ch3 1 µs/tick. See below. |
| `0xD0`-`0xD7` | 8     | Interval timer and interrupt source (`n_itimerCS`, `Components/TIMER/IntervalTimer.vhd`). One of five sources driving the Z80 `INT` pin (interrupt mode 1; with the ACIAs of the terminal and the two serial ports, and the TMS9918A). `0xD4` is the tick-counter latch; `0xD5`-`0xD7` reserved. See below. |
| `0xD8`        | 1     | CPU speed: selects 10, 16.7 or 25 MHz (`n_speedCS`; see "CPU speed" above) |
| `0xD9`        | 1     | Performance counters: cache, T-states, instructions, I/O (`n_perfCS`, `Components/TIMER/PerfCounters.vhd`). See below. |
| `0xDA`-`0xDB` | 2     | Floating point unit: IEEE single precision, and decimal with the commands of the North Star FPB-A (`n_fppCS`, `Components/FPP/fpp_io.vhd`). `0xDA` = bytes to and from it, `0xDB` = start and state. See below. |
| `0xDC`-`0xDF` | 4     | Bitmap graphics page, 320×200 or 320×180 in the block RAM (`n_bitmapCS`, `Components/BITMAP/bitmap.vhd`). Unmapped while the OSD's **Graphics Device** is TMS9918A or Off. See below. |
| `0xF8`-`0xFF` | 8     | Front-panel sense ports, **read** (`n_fpSenseCS`): `0xFF` = S31..S24 (bit 7 = S31, the panel's PHYS switch), `0xFE` = S23..S16, `0xFD` = S15..S8, `0xFC` = S7..S0, `0xFB` = the encoder cursor (8-bit, wraps), `0xF8`-`0xFA` read 0.  The debounced toggles of the panel board (`ssp/rtl/fp_capture.v`); **all read 0 while no board is present**, which is the case in today's build (`FP_LIVE` = 0, see Build configuration). |
| `0xF8`-`0xFF` | 8     | Eight output latches, **write** (`n_fpLatchCS`): each byte appears on the front panel's capture chain, `0xF8` at positions 304-311 up to `0xFF` at 360-367, bit 7 first.  `0xFF` is also at positions 0-7, and lights the title line's indicators 0 to 7 after a reset.  A machine reset clears them all.  They cannot be read back: a read gives the sense port above. |

### Storage: SPI SD card (`0x88`) and HPS image block device (`0x90`)

The core has two independent block storage devices that can be used at the
same time. Both transfer 512-byte blocks addressed by a 24-bit block number
(SDHC-style: the block number, not a byte address) and have the same
register layout, so one driver can serve both with only a different base
port.

| Device | Base | Backing store | Module |
|--------|------|---------------|--------|
| SPI SD card | `0x88` | a physical SD card in the SD-card socket (SPI wires `SD_CS`/`SD_SCK`/`SD_MOSI`/`SD_MISO` are connected directly to it) | `Components/SDCARD/sd_controller.vhd` |
| HPS image block device | `0x90` | an image file on the MiSTer Linux host, mounted with the OSD **SD card image** entry (`S,IMG`) | `Components/SDCARD/hps_blockdev.vhd` |

The SPI controller never touches the HPS image interface and the block
device never touches the SD pins, so neither can disturb the other. With no
physical card inserted `sd_controller` stays in its initialisation state
(`STATUS` bit 4 stays set), which is how software sees an absent card.

#### Register map (offsets from the base port: `0x88` or `0x90`)

| Offset | Read | Write | Notes |
|--------|------|-------|-------|
| 0 | DATA | DATA | Sequential byte stream of the current block |
| 1 | STATUS | CONTROL | Control: `0x00` = read block, `0x01` = write block, `0x02` = read capacity |
| 2 | - | LBA0 | block number bits 7:0 |
| 3 | - | LBA1 | block number bits 15:8 |
| 4 | - | LBA2 | block number bits 23:16 |
| 5 | SIZE0 | LBA3 | write: block number bits 31:24, 0 after reset (32-bit block numbers = 2 TB). Read: **HPS block device only**, image size in 512-byte blocks, bits 7:0 |
| 6 | SIZE1 | - | bits 15:8 |
| 7 | SIZE2 | - | bits 23:16 |

The SPI controller has no size registers; use the read-capacity command,
which works the same on both devices. Its registers 5-7 are read-only
diagnostics that show where an initialisation that does not finish is stuck:

| Offset | Read (SPI SD card only) |
|--------|-------------------------|
| 5 | current FSM state number (`state_code` in `sd_controller.vhd`; `09h` = idle, `10h` = waiting for a response) |
| 6 | the step that follows the current command/response: while waiting for a response this names the command (`03h` = response to CMD0, `04h` = CMD8, `05h` = CMD55, `06h` = ACMD41, `07h` = CMD58 response) |
| 7 | b7 `SD_MISO` (live level), b6 `SD_CS`, b5 `SD_SCK`, b4 card is SDHC, b3 `SD_CD` (the MiSTer framework's card detect, 1 = **no card seen**), b2:0 number of init restarts since reset (saturates at 7) |

FPGA builds from before the diagnostics read 0 in registers 5-7.

The card is initialised at about 250 kHz SPI clock after reset (80 clocks with
CS high, CMD0, CMD8, CMD55/ACMD41 until ready, CMD58), then the controller runs
at 6.25 MHz (`HS_DIVIDER` = 4 in `sd_controller.vhd`: SPI clock = 50 MHz / (2 * HS_DIVIDER);
1 = 25 MHz, 2 = 12.5 MHz). 25 MHz returned corrupt data on a MiSTer I/O board, see HISTORY.md. While initialising, a response that does not arrive within about
65 ms restarts the sequence from the beginning (init restarts, register 7), so a
card that is inserted after the core was loaded, or that was left in an odd
state, is picked up without a reset. STATUS bit 4 stays set until the card is
ready. Note that the MiSTer framework (`sys/sys_top.v`) forces `SD_MISO` high
and tri-states the SPI pins when it believes there is no card in the secondary
SD socket (`SD_CD` high); that looks exactly like a card that never answers.

STATUS bits:

| Bit | SPI SD card (`0x88`) | HPS block device (`0x90`) |
|-----|----------------------|---------------------------|
| 7 | write byte can be accepted | same |
| 6 | read byte available | same |
| 5 | block busy | block busy (command in progress / waiting for the HPS) |
| 4 | **init busy** (card being initialised, or absent) | **no image mounted** |
| 3 | 0 | image is **read-only** |
| 2 | last command **failed**: the card rejected it, sent an error code instead of the data, or did not answer within a second; cleared by the next command | last command was **rejected** (no image, LBA >= size, which includes any nonzero LBA3, or a write to a read-only image); cleared by the next accepted command |
| 1:0 | 0 | 0 |

Typical HPS block device status values: `0x90` no image, `0x80` idle (`0x88`
if the image is read-only), `0x20` command accepted and waiting for the HPS,
`0xE0` read data ready, `0xA0` ready for write data, `0x84`/`0x8C` idle with
the "rejected" flag set.

SIZE0..2 read 0 when no image is mounted and saturate at `0xFFFFFF` blocks
(8 GB). A mounted size that is not a multiple of 512 is rounded down.

LBA3 reads back as nothing (reads at offset 5 are SIZE0 or the SD
diagnostics). Reset clears it, so a driver that writes only LBA0-2 sees the
first 8 GB exactly as before; one that writes LBA3 reaches the whole of an
SDHC/SDXC card. An SDSC card ignores it. Image files are at most 8 GB, so
the HPS block device rejects any command with LBA3 nonzero.

#### Programming sequence

```
read block N:    wait STATUS = 0x80 (mask 0xF0)    ; previous command done
                 OUT LBA0, LBA1, LBA2 (, LBA3)
                 OUT CONTROL, 0x00
                 512 times: wait STATUS = 0xE0 ; IN DATA
write block N:   wait STATUS = 0x80 (mask 0xF0)
                 OUT LBA0, LBA1, LBA2 (, LBA3)
                 OUT CONTROL, 0x01
                 512 times: wait STATUS = 0xA0 ; OUT DATA
                 wait STATUS = 0x80 (mask 0xF0)    ; 0x20 while the block is written
                 check STATUS bit 2                ; set = not written
read capacity:   wait STATUS = 0x80 (mask 0xF0)
                 OUT CONTROL, 0x02
                 4 times: wait STATUS = 0xE0 (mask 0xE0) ; IN DATA
```

**Read capacity** returns the number of 512-byte blocks as four bytes, least
significant first. The SPI controller works it out from the card's CSD
register, for SDSC and SDHC/SDXC cards alike. The HPS block device returns the
size of the mounted image, which saturates at `0xFFFFFF` blocks like
`SIZE0..2`. Read all four bytes: the device stays busy until the last one is
taken. FPGA builds without this command ignore it and stay at STATUS `0x80`,
so software that sees bit 5 clear and bit 2 clear right after the command
should treat the size as unknown.

**A card that stops answering.** If the card gives no response, no data, or
never finishes a write within one second, the SPI controller sets STATUS bit 2
and initialises the card again. STATUS is `0x94` until a card is ready and
`0x84` after that, so a card that was pulled out and put back is picked up
without a reset.

**Blocks the card cannot deliver.** A card can refuse a read or write command
outright, or accept a read and then send an error code instead of the data,
for an unreadable block or one past the end of the card. Either way the
controller stops and sets STATUS bit 2 (`0x84`). The controller does not check
block numbers itself, and what a card does past its end varies, so drivers
must check the block number against the capacity.

**Blocks the card cannot write.** The card only says whether it has stored a
block after it has received all the data and finished programming, so a write
is not over when the last byte is sent. Wait for the controller to be idle
again, then check STATUS bit 2: `0x80` means the card has stored the block,
`0x84` that it has not (it saw a data error, could not program the block, or
the block is write protected). The controller checks both the card's response
to the data and its status register (CMD13). FPGA builds that do not do this
report `0x80` either way.

The HPS block device waits for the MiSTer to take the block, but the MiSTer
gives it no result to report.

The HPS block device keeps the STATUS read/write-ready bits set for the
whole block, so after the first status check the 512 bytes can be moved
with `INIR` / `OTIR` (the SPI controller needs a status check per byte). On
either device a rejected command leaves the device idle with bit 2 set, so after issuing a
command wait for `0xE0`/`0xA0` *or* for bit 2 to get set; do not wait for
`0xE0` alone. Completed transfers with bit 2 clear show STATUS `0x80`.

#### HPS block device details

- **Mounting.** Choose an image with the OSD *SD card image* entry. The HPS
  reports the mount once; the device remembers the image presence, the
  read-only flag and the size across a CPU reset or an OSD Reset, and
  forgets them only if the image is un-mounted (size 0) or the core is
  reloaded. A mount (or un-mount) aborts a transfer that is in progress.
  Mounting never resets the Z80.
- **Writes.** STATUS returns to idle only after the HPS has taken the block
  from the device's buffer, so a following read of the same block sees the
  new data.
- **Block addressing** is the same for any image size; there is no
  partitioning or file system in the hardware.
- **Activity LEDs.** The disk LED (`LED_DISK`) is lit by activity on either
  device. The user LED (`LED_USER`) shows SD-socket SPI line activity OR
  block device activity. The block device stretches its activity signal
  by 20 ms so that short transfers are visible.
- **Clocking.** `hps_io` runs on `clk_sys` (the core PLL clock), not on
  `CLK_50M`, so the mount, block-transfer and file-download signals are
  synchronous with this device and with the boot-source latch. (`sys_top.sdc`
  treats `CLK_50M` as an asynchronous clock group, so clocking `hps_io` from it
  would leave the crossing unsynchronised and untimed.)
- **Test program.** `testing/blockdevtest.asm` (read tests, then optional
  write/read-back tests on the 100 sectors at the top of the image, which
  are backed up and restored).
  Simulated end to end in GHDL by `sim/run_blockdev_prog.sh`; unit testbench `sim/tb_hps_blockdev.vhd`
  (`sim/run_blockdev.sh`).

### FPGA build options for the SPI SD card socket (board configuration)

Whether the SPI SD controller (`0x88`-`0x8F`) can reach a card depends on how
the board's SD socket is wired and on how the MiSTer framework (`sys/sys_top.v`)
routes it, which differs between I/O boards. The options below are set when the
FPGA image is built (`MrZ80.qsf`, `sys/sys_top.v`, `Components/SDCARD/sd_controller.vhd`);
rebuild with `tools/build.sh` after changing them. `testing/sdcardtest.asm` prints
the card's capacity and the controller's diagnostics (`MISO`, `CS`, `SCLK`, `SDHC`, `CD`, init restarts)
and is the way to check a configuration.

#### Which configuration do I need?

The framework looks for an **MCP23009** I2C I/O-expander chip (address `0x20`) on
the I/O board at power-up. When it is present the I/O board's buttons, LEDs,
digital/analog mode and the SD socket's card-detect all go through that chip and
the SD socket is wired to the `SD_SPI_*` pins. When it is absent the framework
uses the older scheme: card detect is the `SDCD_SPDIF` pin (a bare FPGA pin with
a weak pull-up), the SD signals share the `SDIO_*` pins with the analog video,
and the four DE10-Nano slide switches select modes (see below).

| Your hardware | `MRZ80_SD_IGNORE_CD` | `MRZ80_SD_FORCE` | Notes |
|---------------|----------------------|------------------|-------|
| I/O board **with** an MCP23009 and a working card-detect switch | off | off (no effect) | Stock framework behaviour. |
| I/O board **with** an MCP23009 but the socket's card-detect pin not wired or not working | **on** | off (no effect) | `SD_CD` reads 1 (no card), which makes the framework tri-state the SPI pins and force `SD_MISO` high. |
| I/O board **without** an MCP23009, socket card-detect not connected | **on** | **on** | The configuration tested on a QMTech DE10-Nano clone and its I/O board (micro SD socket pin 9 unconnected, no MCP23009). The slide switches do not affect the SD socket. Analog video on the shared `SDIO` pins is lost. |
| I/O board **without** an MCP23009, card-detect wired so it pulls `SDCD_SPDIF` low with a card, and the analog video is wanted | off | off | Stock framework: needs `SW[3]` = 0, the `VGA_EN` pin low (the analog I/O board pulls it low), and either the card-detect pin low or `SW[2]` = 1. |

How to tell which case you are in: with the diagnostics, register `8Fh` bit 3
(`CD`) reads 1 and the controller never leaves init (`STATUS` stays `90h`, init
restarts count up to 7) when the framework hides the card. `CD` reading 1 with a
card inserted means the card-detect is not wired, or no MCP23009 exists and
`SDCD_SPDIF` is floating high. `CD` is the framework's own signal; with
`MRZ80_SD_IGNORE_CD` set it is still reported but no longer used for gating, so
`CD=1` is normal on a board without a working card-detect.

#### Build parameters

| Parameter | Where | Default | Meaning |
|-----------|-------|---------|---------|
| `MRZ80_SD_IGNORE_CD` | `MrZ80.qsf`, `VERILOG_MACRO` | defined | The card detect no longer gates `SD_MISO` and the `SD_SPI_CS/CLK/MOSI` pins in `sys/sys_top.v` (`sd_cd_g` forced to 0). The core still receives the real `SD_CD`. For boards whose card-detect is not connected. Delete the line to restore the stock behaviour. |
| `MRZ80_SD_FORCE` | `MrZ80.qsf`, `VERILOG_MACRO` | defined | Only affects boards without an MCP23009. Always routes `SD_SCK`, `SD_MOSI` and `SD_CS` to `SDIO_CLK`, `SDIO_CMD` and `SDIO_DAT[3]`, and reads `SD_MISO` from `SDIO_DAT[0]`, ignoring `SW[2]`, `SW[3]`, `VGA_EN` and the card detect. The analog video outputs that share these pins stop working. Delete the line for the stock routing. |
| `HS_DIVIDER` | generic of `sd_controller` (`Components/SDCARD/sd_controller.vhd`) | 4 | SPI clock after init = 50 MHz / (2 * `HS_DIVIDER`): 1 = 25 MHz, 2 = 12.5 MHz, 4 = 6.25 MHz, 8 = 3.1 MHz. 25 MHz returned corrupt data on the QMTech clone (see below); 6.25 MHz passed all read and write tests. Raise it if reads are unreliable, lower it (2) to try for speed on short, clean wiring. Change the default in the entity, or add a `generic map` on the `sd1` instance in `MicrocomputerZ80CPM.vhd`, then run `sim/check_sync.sh` and refresh the `sim/*_sim.vhd` copies (see `sim/STATUS.md`). |
| `CLKEDGE_DIVIDER` | generic of `sd_controller` | 100 | Clock divider during card initialisation: 50 MHz / (2 * 100) = 250 kHz (the SD specification allows up to 400 kHz). Leave unchanged. |

Why the data-phase clock is slow: the controller samples `SD_MISO` just before
the rising edge of `SD_SCK`. The clock leaving the FPGA, the card's output delay
(up to 14 ns) and the data coming back through the pins and boards have to fit in
half a clock period, 20 ns at 25 MHz. Reads were then corrupt and unrepeatable
(a block read differently each time); initialisation, which runs at 250 kHz, was
fine. At 6.25 MHz (80 ns) there is plenty of margin.

Two more macros matter to this socket, in a different category from the two
above:

- **`SDRAM_CLK_100` is defined**, so the SDRAM controller runs on the PLL's
  100 MHz tap (`outclk_2`) and not on the 112 MHz `outclk_1` the CoCo3
  `sdram_32r8w` controller was ported for. It is a source-level
  ``` `define ``` in `MrZ80.sv` rather than a `.qsf` `VERILOG_MACRO`, so only the
  source controls it. The controller itself is correct at either frequency (its
  refresh constant is derived for 112 MHz and is therefore conservative at
  100 MHz). This is the timing-closure fallback, and it is the state the machine
  runs in today; raising it back to 112 MHz is deliberately deferred.
- **`MISTER_DUAL_SDRAM` is not defined** (its home, `sys_dual_sdram.tcl`, is
  never sourced). If it were, `sys/sys_top.v` would use a different SD wiring
  (`SD_SPI_*` pins only, MCP23009 card-detect required) and the two options above
  would not apply.

#### The slide switches (boards without an MCP23009)

The framework reads the four DE10-Nano slide switches as plain FPGA inputs
(`SW[0]`..`SW[3]`, pins Y24, W24, W21 and W20 as assigned in `sys/sys.tcl`); a
switch is "on" when its input is at 3.3 V (logic 1). Which way the lever moves
for 3.3 V, and which silkscreen label is which pin, depend on the board: check the
schematic (on the QMTech DE10-Nano clone, `SW[2]` was traced to W21) or measure
the pin with a multimeter. When an MCP23009 is present the framework ignores
most of them (the chip supplies the mode and buttons).

| Switch | Function in the framework (no MCP23009) | Setting for this core |
|--------|------------------------------------------|-----------------------|
| `SW[0]` | Audio output pins on the I/O board (`AUDIO_L`, `AUDIO_R`, `AUDIO_SPDIF`): on = digital audio (HDMI I2S/SCLK/LRCLK), off = analog audio and S/PDIF. | Not used by the SD card or the serial ports. Leave off. |
| `SW[1]` | User port (USB 3.0 connector) pins `USER_IO[2]`, `[4]`, `[5]`: on = they carry HDMI I2S digital audio (for an I2S DAC on the user port) and the core's `USER_IN[2]`, `[4]`, `[5]` read 1; off = normal user I/O. | **Leave off** — the core uses `USER_IO[5]` as its 500 kHz front-panel clock output and `USER_IO[4]` as the front-panel switch-shift-register input (`SW[1]` on would hijack both, and the `USER_IN[4]` read would be stuck at 1). It would also take over serial RTS (`USER_IO[2]`), so RTS/CTS flow control on the user port would not work. Serial TX, RX and CTS (`[1]`, `[0]`, `[3]`) are unaffected. |
| `SW[2]` | SD socket routing: when the card-detect pin (`SDCD_SPDIF`) is high (no card seen), on forces the SD signals onto the `SDIO_*` pins (otherwise those pins carry analog video). A manual override for boards whose card-detect does not work. | **Ignored** with `MRZ80_SD_FORCE`. Without it, turn on if the card-detect is not wired. |
| `SW[3]` | I/O board type: off = analog I/O board (its analog video, audio and LED pins are driven and its `BTN_RESET`/`BTN_OSD`/`BTN_USER` buttons are used); on = digital I/O board (analog pins tri-stated, buttons expected from the MCP23009, so none work on a board without it). | Leave **off** on an I/O board without an MCP23009. With `MRZ80_SD_FORCE` it does not affect the SD socket. |

The five small DIP switches on the QMTech clone are not read by the framework or
by this core; consult the board documentation (they are normally FPGA/HPS
configuration or boot-select switches) before changing them.

#### A configuration known to work

QMTech DE10-Nano clone with 128 MB SDRAM and its I/O board (no MCP23009,
micro SD socket card-detect pin not connected, socket wired to `SDIO_CLK`
(AH26), `SDIO_CMD` (AF27), `SDIO_DAT[3]` (AF28) and `SDIO_DAT[0]` (AF25)):
`MRZ80_SD_IGNORE_CD` and `MRZ80_SD_FORCE` defined, `HS_DIVIDER` = 4. A micro SD
card (SDHC) initialised with `STATUS` `80h`, and `testing/sdcardtest.asm`
passed the read tests and the write tests (backup, two write patterns, restore)
on two consecutive runs.

### USER port pins

The core's use of the USER connector (USB 3.1-A style). `USER.md` §6.3 has the
connector pin numbers and cable wiring. All signals are 3.3 V: the FPGA is not
5 V tolerant. The outputs are open-drain, so a 1 is a released pin held up by the
FPGA's weak internal pull-up (about 30 kΩ); fit a stiffer pull-up for long cables.

| Pin | Direction | Use |
|-----|-----------|-----|
| `USER_IO[0]` | input | serial RX |
| `USER_IO[1]` | output | serial TX |
| `USER_IO[2]` | output | serial RTS |
| `USER_IO[3]` | input | serial CTS |
| `USER_IO[4]` | input | switch data from a front-panel board. Ignored while `FP_LIVE` = 0. A frame counts only if it carries the board's signature bits (frame bits 71:68 = 0101) and no lever reads both ways, so a missing board reads as no panel |
| `USER_IO[5]` | output | 500 kHz clock for a front-panel board. A free-running square wave with `FP_LIVE` = 0; bursts of 72 pulses, each followed by a 40 µs gap, with `FP_LIVE` = 1 |
| `USER_IO[6]` | output | WS2812 LED string |

Slide switch `SW[1]` must be off for pins 2, 4 and 5 to work (see above). The OSD
item **ESP Link** borrows pins 2 and 3 for a loopback test.

### Serial-like devices

There are three devices, occupying 6 total I/O ports between `0x80` and `0x85`.  All of these
emulate the programming interface of an 6850 ACIA device, including its
**master reset**: writing a control byte with bits 1:0 = `11` makes the status
read `0x00` (no RDRF, no TDRE) and discards buffered input (video terminal),
until the next control write.  RomWBW's ACIA driver detects the devices this way
(write `03`, expect status `00`; write `02`, expect TDRE with DCD and CTS low).
Software that never writes the control register is unaffected.

#### Video Terminal Display Device

A color text terminal with a keyboard, in the class of the DEC VT220, with the
common ANSI and xterm additions.  It is drawn at 960x540 pixels, 60 Hz.

The screen has 80 columns (12x20 pixels a character) or 132 (7x20), and 25, 24 or
27 rows, in any combination; with the title line on (below), 26 rows take the place of 27.
The OSD's Terminal page sets the size, and a program
can change it.  Any change of size, even to the same width with `CSI ? 3`, clears the
screen, homes the cursor and removes the scroll region.

##### I/O Ports

| Port       | Function                                                |
|------------|---------------------------------------------------------|
| `80`       | Read: Status Register, Write: Control register          |
| `81`       | Read: Keyboard input character, Write: Display terminal emulator |

##### Status register
|  7   |  6 |  5  |  4  |  3  |  2  |  1  |  0  |
|-----------------------------------------------|
| INT  |  0  |  0  |  0  |  0  |  0  | TXRDY | RXRDY |

##### Status Register Signal Descriptions

| Signal | Description                              |
|--------|------------------------------------------|
| INT    | 1 = this device requests an interrupt |
| TXRDY  | 1 = the display can take a byte.  It buffers 1,024; a byte written while this is 0 is dropped |
| RXRDY  | 1 = a byte from the keyboard, or a reply to a request, is waiting |

Bits 2 and 3 are a 6850's DCD and CTS; they read 0, i.e. always ready.

Control register: bit 7 enables the receive interrupt, bits 6:5 = `01` the
transmit interrupt (requested whenever TXRDY is 1), and bits 1:0 = `11` is the
master reset.

While the device is in 6850 **master reset** (control write `03`: bits 1:0 =
`11`) the whole status reads `0x00` and display writes are ignored, until the
next control write.

##### Keyboard Input

Keys and replies share a 63-byte buffer.  Each enters it whole or, if there is no
room, not at all.  Letters, digits and symbols send their ASCII codes in the US
layout (Caps Lock starts on), and Ctrl with `@`, a letter, `[ \ ] ^ _` or Space
sends `00`-`1F`.

| Key | Sends |
|---|---|
| Esc | `1B` |
| Enter / Tab / Shift-Tab | `0D` / `09` / `ESC [ Z` |
| Backspace | `08` or `7F`: OSD **Backspace Key**, or `ESC [ ? 67 h`, `l` |
| Delete | `7F` |
| Up / Down / Right / Left | `ESC [ A` / `ESC [ B` / `ESC [ C` / `ESC [ D` |
| Home / End | `ESC [ H` / `ESC [ F` |
| Insert / Page Up / Page Down | `ESC [ 2 ~` / `ESC [ 5 ~` / `ESC [ 6 ~` |
| F1–F4 | `ESC O P` … `ESC O S` |
| F5–F12 | `ESC [ 15 ~`, `17`, `18`, `19`, `20`, `21`, `23`, `24 ~` |
| Alt + key | `ESC`, then what the key sends |
| Keypad, Num Lock on (as it starts) | digits and symbols |
| Keypad, Num Lock off | as the cursor, page, Insert and Delete keys |

- Shift, Alt and Ctrl on cursor, editing and function keys send the xterm form:
  `ESC [ 1 ; m A`, `ESC [ 5 ; m ~`, `ESC [ 1 ; m P`, with *m* = 1 + Shift 1 +
  Alt 2 + Ctrl 4.
- After `ESC [ ? 1 h` the arrows, Home and End send `ESC O` instead of `ESC [`.
  After `ESC =` the keypad sends `ESC O` sequences, as on a VT220.
- Shift with Page Up, Page Down, Up or Down scrolls back and sends nothing, and neither does
  Ctrl-Shift with Page Up or Page Down; see Scrollback below.  Shift-Home sends nothing either once the Tektronix 4014 has been used.
- While the SSP monitor has its own screen up (see the SSP section), this terminal
  keeps no keys.
- The keys come from the MiSTer's USB keyboard.  The MiSTer keeps some for itself,
  such as F12, which opens the OSD.

##### Control sequences

The OSD item **Terminal Type** chooses between two behaviours:

| | PC ANSI (default) | VT220 |
|---|---|---|
| `0C` (FF) | clears the screen, cursor home | line feed |
| `7F` (DEL) | backs up one position and erases it | ignored |
| `CSI 2 J` | also homes the cursor | leaves the cursor |
| `80`-`9F` | CP437 characters | control codes: `9B` is `CSI` |
| `A0`-`FF` | CP437 characters | the character set in GR: DEC Supplemental unless changed |

A program selects the VT220 with `CSI 62 " p`; `ESC c` returns to the OSD's choice.

`CSI` stands for `ESC [`.  A missing number counts as 1 for movements and 0
elsewhere.  Unknown sequences have no effect.

| Control character | Action |
|---|---|
| `07` | bell: 800 Hz for 100 ms, mixed with the PSG sound; OSD **Terminal Bell** turns it off |
| `08` | cursor left, not past column 1 |
| `09` | next tab stop |
| `0A`, `0B` | line feed |
| `0C` | see above |
| `0D` | column 1 |
| `0E` (SO), `0F` (SI) | use character set G1, G0 |
| `18`, `1A` | abandon a sequence |
| `7F` | see above |
| other codes below `20` | ignored |

| Cursor, scrolling, tabs | Action |
|---|---|
| `CSI n A` `B` `C` `D` | up, down, right, left |
| `CSI n E` `F` | down, up *n* lines, to column 1 |
| `CSI n G`, `` CSI n ` ``; `CSI n d` | to column *n*; to row *n* |
| `CSI n a`; `CSI n e` | *n* columns right; *n* rows down |
| `CSI r ; c H`, `f` | to row *r*, column *c* |
| `ESC D` `E` `M` | down, next line, up; scroll at the margin |
| `ESC 7` `8`, `CSI s` `u` | save, restore the cursor position, attributes and character sets |
| `CSI t ; b r` | scroll region: rows *t* to *b* |
| `CSI n S` `T` | scroll the region up, down |
| `ESC H`; `CSI g`, `CSI 3 g` | set a tab stop; clear this one, all |
| `CSI n I` `Z` | forward, back *n* tab stops |
| `CSI n SP q` | cursor shape: 1-2 block, 3-4 underline, 5-6 bar; odd blinks |

| Erasing and editing | Action |
|---|---|
| `CSI n J`; `CSI n K` | erase the screen; the line: 0 to the end, 1 from the start, 2 all |
| `CSI ? n J`, `K` | the same, except protected characters |
| `CSI 1 " q`, `CSI 0 " q` | write protected, normal characters |
| `CSI n X` | erase *n* characters |
| `CSI n @` `P` | insert, delete *n* characters |
| `CSI n L` `M` | insert, delete *n* lines, within the scroll region; the cursor goes to column 1 |
| `CSI n b` | repeat the last character *n* times |
| `ESC # 8` | fill the screen with `E` |
| `ESC # 6` | make the cursor's line double-width |
| `ESC # 3`, `ESC # 4` | make it the top, bottom half of a double-height line |
| `ESC # 5` | make it a normal line |

A double-size line holds 40 characters (66 of 132): changing a line to double size
erases its right half, and the cursor stays within the left half.  For double height,
write the same text on two lines, one of each half.  The size moves with the line
when the screen scrolls, and returns to normal when `CSI J` erases the whole line.

| `CSI ... m` parameter | Effect |
|---|---|
| 0 | all attributes off |
| 1, 2, 22 | bold, dim, neither |
| 3, 4, 21 | italic, underline, double underline; 23, 24 off |
| 5, 7, 8, 9 | blink, reverse, conceal, strikethrough; 25, 27, 28, 29 off |
| 30-37, 90-97, 39 | text color 0-7, 8-15, default |
| 40-47, 100-107, 49 | background 0-7, 8-15, default |
| `38;5;n`, `48;5;n` | text, background color *n* of 256 |
| `38;2;r;g;b`, `48;2;r;g;b` | the nearest of the 216 cube colors |

| `CSI ... h` sets, `CSI ... l` resets | At reset |
|---|---|
| `4` insert mode | off |
| `20` line feed also returns to column 1 | off |
| `? 1` application cursor keys | off |
| `? 5` reverse screen | off |
| `? 6` rows counted from the scroll region | off |
| `? 7` wrap at the end of a line | on |
| `? 8` key repeat | on |
| `? 12`; `? 25` cursor blinks; is shown | on |
| `? 66` application keypad (`ESC =`, `ESC >`) | off |
| `? 67` Backspace sends `08`, not `7F` | from the OSD |
| `? 3` 132 columns, not 80 | from the OSD |
| `? 38` Tektronix 4014: see below | off |
| `? 40` programs may change the width | on |
| `? 47` show the alternate page | off |
| `? 1047` the same; clears that page when it is left | off |
| `? 1048` save, restore the cursor | |
| `? 1049` save the cursor and show a cleared alternate page; return and restore | off |

The alternate page is a second screen.  Programs such as editors draw on it, and the
first screen is back when they end.

| Character sets | Action |
|---|---|
| `ESC % G` | the bytes that follow are UTF-8 |
| `ESC % @` | back to the Terminal Type's `80`-`FF` |
| `ESC (` `)` `*` `+`, then a letter | choose the set in G0, G1, G2, G3: `B` ASCII, `0` DEC line drawing, `<` DEC Supplemental, `A` UK; others give ASCII |
| `ESC n`, `ESC o` | use G2, G3 for `20`-`7F` |
| `ESC ~`, `ESC }`, `ESC \|` | use G1, G2, G3 for `A0`-`FF` (VT220 only) |
| `ESC N`, `ESC O` | use G2, G3 for one character |

G0 and G1 start as ASCII, G2 and G3 as DEC Supplemental.  In UTF-8:

- The terminal can show Latin-1, the characters of CP437 and of the DEC sets, all
  line drawing and block characters (U+2500 to U+259F), and common typographic
  ones such as dashes, quotes and the euro sign.  Others appear as `�`.
- East Asian wide characters and emoji take two positions, `�` and a space, so the
  rest of the line stays in place.  Combining marks are dropped.
- Bytes that are not valid UTF-8 appear as `�`.
- Replies and keys never use 8-bit control codes.

| Size | Action |
|---|---|
| `CSI 24 t`, `CSI 25 t`, `CSI 27 t` | set the rows; with the title line on, 27 gives 26, and `CSI 26 t` works too |
| `CSI 8 ; r ; c t` | set rows and columns; 0 or missing keeps the present number |

Other sizes are ignored.

| Request | Reply |
|---|---|
| `CSI c`, `ESC Z` | `CSI ? 62 ; 1 ; 6 ; 22 c` |
| `CSI > c` | `CSI > 1 ; 10 ; 0 c` |
| `CSI 5 n` | `CSI 0 n` |
| `CSI 6 n` | `CSI r ; c R`, the cursor position |
| `CSI 18 t` | `CSI 8 ; r ; c t`, the size of the screen |

`CSI ! p` returns the modes, attributes, character sets and scroll region to their defaults and
keeps the screen.  `ESC c` and a machine reset clear the screen too, and take the
size, type and Backspace code from the OSD; they also end UTF-8 and return to the
first page.

##### Title line

The top 20 lines of the screen show a title on the left and 16 indicators on the right,
for the terminal, the bitmap graphics, the Dazzler and the SSP monitor alike.  Text cannot
reach it.  The OSD item **Title Line** turns it off, and it is hidden while a 320×180
bitmap is on the screen.

| Sequence | Sets the title of |
|---|---|
| `ESC ] 2 ; text BEL`, `ESC ] 0 ; text BEL` | the screen it is sent to: the terminal's, or the SSP monitor's from the monitor |
| `ESC ] 1976 ; text BEL` | the Dazzler page; send it to the terminal |

The title of the bitmap page is always `Graphics`, and that of the 4014 `Tektronix 4014`.

`ESC \` may stand in place of BEL (`07`).  Up to 60 characters are shown.  An empty text
brings back the page's name, as do `ESC c` and a machine reset.  The characters from `80`
are CP437, DEC Supplemental in VT220 mode, or UTF-8 when that is on.  The sequences go to
the terminal at `80`/`81`; sent to the serial port, they reach whatever is connected there.

The indicators are numbered 0 to 15 **from the right**.  Each shows one of the signals of the
front panel's capture chain, by its position in
[`doc/SIGNAL-CAPTURES.md`](doc/SIGNAL-CAPTURES.md).  After a reset, 0 to 7 show bits 0 to 7 of
the latch at `0xFF`; 8 to 11 show the cache's write misses, write hits, read misses and
read hits, so from left to right: read hit, read miss, write hit, write miss.  Each such
event is a pulse of the same length, so the brighter of two lamps marks the more frequent
event.  12 to 15 are blank.

| Port | R/W | Function |
|---|---|---|
| `0xA8` | R/W | Indicator number, 0 to 15 |
| `0xA9` | R/W | Position of the signal it shows, bits 7:0 |
| `0xAA` | R/W | The same, bits 9:8.  A write then selects the next indicator (0 after 15); a read does not |

A position of 384 or more blanks the indicator.  For example, indicator 12 shows whether
interrupts are enabled (`IFF1`, position 268 = `10Ch`) after:

```
        LD   A,12
        OUT  (0A8h),A
        LD   A,0Ch
        OUT  (0A9h),A
        LD   A,1
        OUT  (0AAh),A
```

The brightness of an indicator is the share of the time its signal is on, through the
panel's lamp model (`0xA4` bits 3:2, or OSD **Panel Lamps**).  Panel profiles, brightness and
framebuffer mode do not affect it.

##### Scrollback

The terminal keeps the last 458 lines that left the top of its screen, at 80 and at 132 columns, with
their attributes, colors and sizes.  The SSP monitor's own screen has 48 of its own.

| Key | Moves the view |
|---|---|
| Shift-Page Up / Shift-Page Down | half a screen back / forward |
| Shift-Up / Shift-Down | one line back / forward |
| Ctrl-Shift-Page Up | to the oldest line |
| Ctrl-Shift-Page Down | to the live screen |
| any other key that sends something | to the live screen; the key is sent as usual |

- While the view is back, the title line says `Scrolled back  12 lines` in place of the
  title, and the cursor is not drawn.  The title line itself never scrolls.
- Programs go on running and writing meanwhile, and the view stays on the lines it shows
  until they are the oldest ones and are dropped.
- Lines are kept when the whole screen scrolls up, or a scroll region that starts at the
  top row.  The second screen that editors use (`ESC [ ? 1049 h`) keeps none and cannot
  be scrolled back.
- `ESC [ 3 J`, `ESC c`, a change of the terminal's size and a reset forget the kept lines;
  clearing the screen with `ESC [ 2 J` does not.

The characters on the screen and the kept lines are in the MiSTer board's [DDR3 memory](#ddr3-memory),
not in the Z-80's address space.  Should that memory not answer, the title line
says `DDR3 memory does not answer` and the screen below it is black.  Programs go on running, and keys and
replies work.  A machine reset tries again.  The SSP monitor's own screen and the serial ports do not
need that memory.

##### Tektronix 4014 graphics

After `CSI ? 38 h` the bytes written to `81` go to a Tektronix 4014 with the Enhanced Graphics Module, and its
display replaces the text.  `CSI ? 38 l` or `ESC 03` returns to the text, which is as it was.  The
4014's display, position and settings are kept as well: a program that wants an empty screen sends
`ESC FF`.  A machine reset erases the display and returns to the text.

**From the keyboard,** Shift-Home shows the other of the two displays, and does not change where the
bytes go.  Shift-Page Down erases the 4014's display while it is shown.

**Coordinates** are 0 to 4095 in both directions, from the bottom left.  The screen has 1024×780 dots of 4×4
units, so it shows Y from 0 to 3119.  Most software uses the 4010's 10-bit coordinates, which count
dots: the same bytes, without the Extra byte.

| Byte of an address | Bits 6:5 | Bits 4:0 | |
|---|---|---|---|
| High Y | `01` | Y 11:7 | |
| Extra | `11` | 0, Y 1:0, X 1:0 | may be left out |
| Low Y | `11` | Y 6:2 | needed before an Extra byte or a High X |
| High X | `01` | X 11:7 | |
| Low X | `10` | X 6:2 | always sent: it ends the address |

Bytes that are the same as in the last address may be left out.

| Code | Effect |
|---|---|
| `1D` (GS) | Graph mode: the first address moves the beam, and each one after it draws a line to it |
| `1F` (US) | Alpha mode: characters, from where the beam is |
| `0D` (CR) | Alpha mode, at the margin |
| `1C` (FS) | Point Plot: each address draws a dot |
| `1E` (RS) | Incremental Plot: `P` pen down, space pen up; `D E A I H J B F` move one unit N, NE, E, SE, S, SW, W, NW |
| `ESC FF` (`1B 0C`) | erases the screen; Alpha mode, at the top left |
| `ESC 8` `9` `:` `;` | character size: 74×35, 81×38, 121×58, 133×64 on the screen |
| `` ESC ` `` `a` `b` `c` `d` | solid, dotted, dot-dashed, short-dashed and long-dashed lines |
| `ESC h` `i` `j` `k` `l` | the same, defocused: two dots wide |
| `ESC p` `q` `r` `s` `t` | the same, written through: gone after 0.2 s and not stored.  A program that draws it again 30 times a second gets a steady, moving image |
| `ESC SUB` (`1B 1A`) | shows the crosshair, for graphic input |
| `ESC ENQ` (`1B 05`) | asks for the status and the position |
| `ESC CAN` (`1B 18`) | characters are not shown until the next CR, LF, BEL or US, `ESC FF`, `ESC ETB` or line |

In Alpha mode BS, HT, LF and VT (`08`–`0B`) move one character left, right, down and up, and BEL sounds the bell.
Text that reaches the bottom goes on at the top, with the margin in the middle of the screen.

| Reply to | Bytes |
|---|---|
| a key while the crosshair is shown | the key, High X, Low X, High Y, Low Y, CR |
| `ESC ENQ` while the crosshair is shown | High X, Low X, High Y, Low Y, CR |
| `ESC ENQ` otherwise | status, High X, Low X, High Y, Low Y, CR |

- In replies each address byte is `20h` plus five bits of a position in dots: 0 to 1023 and 0 to 779.
- **The status** is `35h` in Alpha mode and `39h` in the others, plus 2 while the margin is in the middle.
- **The crosshair** is moved by the mouse, by a dot for each count, and by the cursor keys, by 1 dot or 10
  with Shift.  The left, middle and right mouse buttons answer like the keys `l`, `m` and `r`.  A reply
  ends graphic input; so does a CR from the program, without one.
- After a reply the terminal shows no characters until it gets a CR, so that an echo of the reply does no harm.

**Speed.** With OSD **Tektronix Speed** at **Original** a line takes 2.5 µs for each dot, a character 1 ms and an erase
one second; at **Full** a line takes 20 ns or more for each dot, and an erase about 4 ms.  While the 4014 is busy
the display's buffer fills, and TXRDY goes to 0 as always.

**Differences from a real 4014:** dots are not placed more finely than 1024×780; Special Point Plot
(`ESC FS`) reads its intensity bytes, but all dots are equally bright; a line feed in Graph mode does nothing;
there is no hard copy.

The 4014's frame buffer is in the MiSTer board's [DDR3 memory](#ddr3-memory), not in the Z-80's address space.

This program draws a line from dot (100, 100) to (900, 700), writes a word at its end, and returns to
the text.  Shift-Home then shows the 4014.

```
START:  LD   HL,TEXT
NEXT:   LD   A,(HL)
        OR   A
        RET  Z
        LD   B,A
WAIT:   IN   A,(80h)        ; until the display can take a byte
        AND  2
        JR   Z,WAIT
        LD   A,B
        OUT  (81h),A
        INC  HL
        JR   NEXT
TEXT:   DB   1Bh,'[?38h'    ; to the 4014
        DB   1Bh,0Ch        ; erase
        DB   1Dh            ; Graph mode
        DB   '#d#D'         ; High Y 3, Low Y 4, High X 3, Low X 4: (100, 100)
        DB   '5|<D'         ; 21, 28, 28, 4: (900, 700)
        DB   1Fh,'Hello'    ; Alpha mode
        DB   1Bh,'[?38l',0  ; back to the text
```

#### ACIA UART

There are two serial ports, each with a UART of its own.  The
programming model for Z80 programs is a 6850 ACIA serial controller.

1. The **HPS port** is connected to a serial device of the MiSTer's Linux
host, `/dev/ttyS1`.
You can SSH into the Linux host, and talk to the Z80 there with
`screen /dev/ttyS1 115200,crtscts`.  Without the flow control, long text
can overrun the receive buffer (see below).

2. The **user port** has hardware serial in and out pins on
the USER connector on the side of the MiSTer I/O board.  Inexplicably,
the designers chose to use a USB3 **A** connector.. because it had enough
pins?  Here there are 3.3V TTL level signals that you can connect to
a USB/serial adapter or other device.  **It is important to recognize
that these are 3.3V logic signals, and you should not connect 5V
TTL level signals to these FPGA pins.**  The FPGA is _not_ 5V tolerant
and it is easy to damage those I/O pins.

##### I/O Ports

| Port       | Function                                                |
|------------|---------------------------------------------------------|
| `82`       | Read: Status Register, Write: Control register          |
| `83`       | Read: received character, Write: character to transmit  |
| `84`, `85` | The same for the other serial port                      |

The OSD item **Serial at $82** (`status[12]`) says which of the two answers at `82`/`83`: the HPS port
(0) or the user port (1).  It exchanges the chip selects and nothing else, so each UART keeps its pins,
its settings and the characters it holds.  A change takes effect between two I/O accesses.  The SSP
monitor's serial console is always the port at `82`.  The routing of the pins is in `rtl/serial_route.v`.

##### Status register
|  7   |  6 |  5  |  4  |  3  |  2  |  1  |  0  |
|-----------------------------------------------|
| nInt |  -  |  -  |  -  | nCTS | nDCD | TXDONE | RXRDY |

##### Status Register Signal Descriptions

| Signal | Description                              |
|--------|------------------------------------------|
| nInt   | active low Interrupt - interrupt pending if interrupts enabled. |
| nCTS   | active low CTS signal: the CTS input while it is obeyed (see below), otherwise 0 (clear to send). While it is 1 a character waits in the transmitter and TXDONE stays 0, so software need only test TXDONE |
| nDCD   | active low DCD signal, tied low (carrier always present) |
| TXDONE | Transmit holding register empty — ready for the next character |
| RXRDY  | Received character ready                 |

The same 6850 **master reset** applies (control write `03` -> status `0x00`
until the next control write). Note that a master reset also resets the
transmitter state machine, so a character in flight or queued at that moment may
be truncated or lost — as on a real 6850.

##### Receive buffer and RTS flow control

Received characters are buffered in a RAM `RX_BUFFER_SIZE` bytes deep: **4096** for the user port
and **1024** for the HPS port, whose far end has buffers of its own and stops when it is told to
(`RX_BUFFER_SIZE` and `RX_BUFFER_SIZE2` of `MicrocomputerZ80CPM`; `bufferedUART`'s own default is
64). One slot is always kept empty to tell full from empty, so the
usable capacity is `RX_BUFFER_SIZE`-1 bytes and a further character arriving
when full is dropped (no overrun is reported, as elsewhere in this core).

`n_rts` is driven from the buffer fill level, not from the 6850 control
register, with hysteresis scaled to the buffer depth:

| Port | RTS off above (1/8) | RTS on again below (1/16) |
|---|---|---|
| User port, 4096 | 512 | 256 |
| HPS port, 1024 | 128 | 64 |

The room left above the stop point (about 7/8 of the buffer) absorbs characters already in flight when RTS is
raised.

| Signal | User port | HPS port |
|---|---|---|
| RTS | on its pin when **Flow Control** is RTS/CTS, otherwise released | always driven |
| CTS | obeyed when **Flow Control** is RTS/CTS, except while **ESP Link** has the pin | the same, but only while a program in Linux has the device open (its DTR) |

While the SSP monitor reads the serial port at `82`, that port's RTS stays on whatever its buffer
holds. CTS is ignored for the first millisecond after a reset.

`RX_BUFFER_SIZE` must be at least 16, so both thresholds stay meaningful;
any depth above that is legal, as the pointers wrap by comparison rather than
by masking. **The assertion that checks it is simulation-only:** Quartus
17.0 ignores VHDL `assert ... severity failure` statements during synthesis
(a build carrying it reported nothing), so an illegal depth would compile
without a word and leave an `n_rts` that never releases. The GHDL lanes do
enforce it — `make -C sim terminal`.

### MMU I/O register window detail
16 consecutive ports, decoded relative to `io_cs` on the low 4 address bits, `0xB0` - `0xBF`:

| Port       | Function                                                |
|------------|---------------------------------------------------------|
| `B0`..`B3` | Frame 0..3 mapping register, bits 7:0 (Z2-compatible)   |
| `B4`..`B7` | Frame 0..3 mapping register, bits 15:8 (extension;      |
| `B8`..`BB` | Direct-access pointer bytes, little-endian (LSB at `B8`)|
| `BC`       | Direct-access data port (R/W triggers a physical memory cycle at the pointer; pointer post-increments after the access) |
| `BD`..`BF` | Reserved (reads 0, writes ignored)                     |

### Benchmark timer window detail (`0xC0`-`0xCF`)

`Components/TIMER/BenchTimer.vhd`. Two free-running 32-bit counters, derived
from the 50 MHz system clock, count microseconds (wraps after ~71.6 min) and
milliseconds (wraps after ~49.7 days). They start at 0 when the FPGA is
configured (core loaded) and are **never reset** afterwards — not by the
CPU reset button, the OSD reset or software — so they are monotonic.

Each of four channels has its own 32-bit snapshot latch:

| Ports        | Channel | Time base | Write (any value)                | Read                              |
|--------------|---------|-----------|----------------------------------|-----------------------------------|
| `C0`..`C3`   | 0       | 1 ms      | latch the ms counter into ch0    | ch0 bytes 0..3 (LSB at `C0`)      |
| `C4`..`C7`   | 1       | 1 ms      | latch the ms counter into ch1    | ch1 bytes 0..3 (LSB at `C4`)      |
| `C8`..`CB`   | 2       | 1 µs      | latch the µs counter into ch2    | ch2 bytes 0..3 (LSB at `C8`)      |
| `CC`..`CF`   | 3       | 1 µs      | latch the µs counter into ch3    | ch3 bytes 0..3 (LSB at `CC`)      |

- A write to **any** of a channel's four ports latches that channel (data
  ignored), once per `OUT`.
- Reads have no side effects: bytes can be read in any order, repeatedly,
  and channels are independent (e.g. a benchmark can own ch0 while a
  monitor uses ch1).
- Elapsed time = `end - start` modulo 2^32.

```
        OUT  (0C0h),A      ; snapshot channel 0 (ms)
        IN   A,(0C0h)      ; bits  7:0
        IN   A,(0C1h)      ; bits 15:8
        IN   A,(0C2h)      ; bits 23:16
        IN   A,(0C3h)      ; bits 31:24
```

Test program: `testing/timertest.asm`.

CamelFORTH (every version for the MrZ80): `MS@ ( -- ud )`
returns channel 0 (ms) and `US@ ( -- ud )` channel 2 (µs), each latched at
the start of the word, as an unsigned double (low cell, high cell on top).
Channels 1 and 3 are not used by the kernel.

### Interval timer window detail (`0xD0`-`0xD7`)

`Components/TIMER/IntervalTimer.vhd`. Counts milliseconds from the 50 MHz
system clock (independent of the CPU clock and wait states) and raises a
**level** interrupt request every INTERVAL ms. Together with the three ACIA
interrupt outputs — the video terminal (`$80`/`$81`) and the serial ports
(`$82`/`$83`, `$84`/`$85`) — it is wired to the Z80 `INT` pin: the four active-low
requests are ANDed, so any asserted source drives `INT`. Use Z80
**interrupt mode 1**: the CPU takes `RST 38h`, and the
handler polls this device's STATUS (and any other device's) to find the
source. Mode 0, the reset default, also works: the interrupt-acknowledge
read floats to `FFh`, which is `RST 38h`. A Z80 reset clears the timer.
While the SSP single-step sequencer is armed `INT` is masked at the CPU; the
timer keeps counting and EXPIRED stays set.

| Port | Write                       | Read                       |
|------|-----------------------------|----------------------------|
| `D0` | INTERVAL, low byte          | INTERVAL, low byte         |
| `D1` | INTERVAL, high byte         | INTERVAL, high byte        |
| `D2` | CONTROL (levels)            | STATUS                     |
| `D3` | COMMAND (one-shot strobes)  | STATUS (same as `D2`)      |
| `D4` | TICK latch (value ignored)  | latched TICK byte, LSB first (see below) |
| `D5`-`D7` | reserved (writes ignored) | reserved, reads `0x00`  |

INTERVAL is 16 bits of milliseconds (1 = every ms, 0 counts as 1; up to
65535 ms). It may be changed while running.

CONTROL (each write sets IE and AUTO, and acts on RUN):

| Bit | Name | Meaning |
|-----|------|---------|
| 0 | RUN  | 1 = start counting from 0 if stopped (no effect if already running); 0 = stop and clear the count |
| 1 | IE   | 1 = EXPIRED drives `INT` |
| 2 | AUTO | 1 = restart on expiry (periodic, no drift); 0 = one-shot, stops on expiry |

COMMAND (nothing is stored; write 1 to act):

| Bit | Name   | Meaning |
|-----|--------|---------|
| 0 | RESET  | clear the count to 0; a running timer keeps running and counts a full interval |
| 1 | ACK    | clear EXPIRED, which releases the interrupt request |
| 2 | CLROVF | clear OVERFLOW |

TICK (`D4`, 32-bit tick counter): the number of interval expiries since the
interval was last programmed -- a running count of elapsed ticks.

- Increments once per expiry, **independent of `IE` and of ACK**: it counts
  expiries, not delivered interrupts. A masked one-shot counts its expiry,
  and an expiry that sets `OVERFLOW` still counts as one tick.
- Cleared to 0 by **any** write to `INTERVAL` (`D0`/`D1`) -- including a write
  of the same value -- and by a Z80 reset. *Not* cleared by `RUN` stop/start,
  `RESET`, `ACK` or `CLROVF`. An `INTERVAL` write whose strobe ends on the
  same clock as an expiry: the clear wins (that expiry is not counted).
- A **write** to `D4` freezes the counter into a 32-bit latch and resets an
  internal byte pointer; **reads** of `D4` then return the latched bytes
  *least significant byte first*, the pointer advancing after each read (only
  `D4` reads touch it) and wrapping after the fourth byte, so further reads
  repeat the same four bytes until the next latch write. The value stays
  frozen while the timer keeps running; reads before the first latch return
  `0x00`.
- At 1 ms ticks the counter wraps after ~49.7 days; there is no rollover
  flag and STATUS bits 7:6 stay 0.

```
        OUT  (0D4h),A      ; freeze the tick count
        IN   A,(0D4h)      ; bits  7:0
        IN   A,(0D4h)      ; bits 15:8
        IN   A,(0D4h)      ; bits 23:16
        IN   A,(0D4h)      ; bits 31:24
```

STATUS:

| Bit | Name     | Meaning |
|-----|----------|---------|
| 0 | EXPIRED  | set when the interval elapses; stays set until ACK |
| 1 | OVERFLOW | set when it expires again while EXPIRED is still set (a missed tick); stays set until CLROVF |
| 2 | RUNNING  | counting (a one-shot clears it on expiry) |
| 3 | INTREQ   | this timer is asserting `INT` (EXPIRED and IE) |
| 4 | IE       | as written to CONTROL |
| 5 | AUTO     | as written to CONTROL |
| 7:6 | | 0 |

Stopping (RUN = 0) keeps EXPIRED and OVERFLOW. An ACK in the same clock as an
expiry leaves EXPIRED set (the new expiry is kept) without OVERFLOW.

```
        IM   1
        LD   A,10         ; 10 ms
        OUT  (0D0h),A
        XOR  A
        OUT  (0D1h),A
        LD   A,07h        ; RUN + IE + AUTO
        OUT  (0D2h),A
        EI
; handler at 0038h:
        IN   A,(0D2h)     ; STATUS
        AND  08h          ; INTREQ: ours?
        ...
        LD   A,02h        ; ACK
        OUT  (0D3h),A
```

Tests: `sim/run_interval_timer.sh` (unit bench) and `sim/run_itimer_z80.sh`
(Z80 program through the real fabric, modes 0 and 1); both in `sim/Makefile`.
On hardware: section 6 of `testing/timertest.asm` (after the BenchTimer tests)
times the interval timer against the BenchTimer microsecond counter and tests
interrupt modes 0 and 1.

### Performance counters (`0xD9`)

Twelve 64-bit counters of what the Z-80 does. They run all the time and cost the
program nothing. Only a RESET command or loading the core clears them; a reset of the
CPU or the machine does not.

| Write to `0xD9` | |
|---|---|
| bit 0 = 1 | LATCH: copy all counters at the same instant, for reading, and start at the first byte |
| bit 1 = 1 | RESET: set all counters to zero |
| both | latch, then reset; no event is lost in between |
| other bits | write 0 |

After a LATCH, each read returns the next byte: twelve numbers of 8 bytes, least
significant byte first, 96 bytes in all, and then zeros. A core without the counters
returns `0xFF`, also for the 97th byte.

| No. | Bytes | Counts |
|---|---|---|
| 0 | 0-7 | Cache read hits |
| 1 | 8-15 | Cache read misses; each fetches a line and replaces what was in it |
| 2 | 16-23 | Cache write hits: the byte was in the cache and was updated |
| 3 | 24-31 | Cache write misses: the write went to the SDRAM only; nothing was replaced |
| 4 | 32-39 | T-states, wait states included |
| 5 | 40-47 | Instructions |
| 6 | 48-55 | I/O read operations |
| 7 | 56-63 | I/O write operations |
| 8 | 64-71 | Wait T-states |
| 9 | 72-79 | 50 MHz clocks spent in those T-states: the time, in units of 20 ns |
| 10 | 80-87 | M1 cycles: opcode fetches, with one more for each prefix |
| 11 | 88-95 | Interrupts accepted |

```
        LD   A,1            ; LATCH
        OUT  (0D9h),A
        LD   HL,buffer      ; 96 bytes
        LD   BC,60D9h       ; B = 96, C = port
        INIR
```

- Subtract two readings to measure what lies between them. The LATCH's own `OUT` is not
  yet in the counts it latches.
- Everything the CPU executes counts, interrupt handlers too. A halted CPU goes on
  counting T-states and M1 cycles, but not instructions.
- Nothing counts while the CPU is in reset or the SSP has it parked. The bus cycles of
  the SSP are not counted either, nor is stopping at one of its breakpoints.
- The four cache counters count accesses to SDRAM while the cache is on. They stand
  still at 10 MHz, where it is off, and for programs in block RAM.
- The T-states are those of this CPU, which needs fewer than a Z-80 for some
  instructions. Memory wait states vary a little from run to run, with the refresh of
  the SDRAM.
- There is one set of latches. The SSP reads the counters through the same port, so
  a breakpoint hook that does so in the middle of a program's `INIR` spoils that reading.

CamelFORTH and the SSP monitor have words for this: see
[`forth/perf/README.md`](forth/perf/README.md).

### Bitmap graphics (`0xDC`-`0xDF`)

`Components/BITMAP/bitmap.vhd` shows the block RAM as a bitmap with 8 bits per pixel,
`RRRGGGBB`, in place of the terminal. Programming guide with examples:
[`doc/GRAPHICS.md`](doc/GRAPHICS.md).

| Port | R/W | Function |
|------|-----|----------|
| `DC` | R/W | Control. Bit 7: show the bitmap. Bit 0: size, 0 = 320×200 at twice the size, 1 = 320×180 at three times. Bits 6:1 read 0 |
| `DD` | R   | Status. Bit 7: 1 while no line of the bitmap is being drawn (6.675 ms a frame with 320×200, 3.175 ms with 320×180). Bits 6:0 read 0 |
| `DE` | R/W | First row, 0-203; larger values are ignored |
| `DF` |     | Reserved, reads 0 |

- Pages 8192 to 8195 hold 51 rows of 320 bytes each: row `r` begins at physical
  `0x8000000 + (r / 51) * 0x4000 + (r mod 51) * 320`. Row 203 is followed by row 0.
- What `DC` and `DE` hold at the start of raster line 590 is shown in the next frame.
- `DC` and `DE` can be written at any time. The status bit goes from 0 to 1 once a frame,
  60 times a second, when the last line of the bitmap has been drawn.
- The bitmap is read through the RAM's second port, so it never delays the Z-80: the
  memory has no wait states at any CPU speed, whether it is shown or not.
- The 24-bit color sent to the screen repeats the bits of the pixel: red is bits
  `765 765 76`, green `432 432 43` and blue `10 10 10 10`, so that `FF` is full white.
- A boot image loaded with **Boot Load Target = Block RAM** is in the same memory, from
  `0x8000000`. A program running there must not draw over itself.
- A core without the bitmap page returns `FF` for all four ports. To test for it, write 0
  to `DC` and read it back.
- A machine reset clears the registers, not the memory.
- Order on the screen: SSP monitor, bitmap or TMS9918A, Dazzler, terminal.
- If the TMS9918A's display is on as well, the one turned on last is shown: the one whose bit
  (`DC` bit 7, or the TMS9918A's register 1 bit 6) went from 0 to 1 last. When that one is
  turned off, the other one is shown again.

#### OSD "Graphics Device"

| Setting (`status[35:34]`) | Effect |
|---|---|
| Auto (0, the default) | Both devices work, and the one turned on last is shown |
| Bitmap (1) | The TMS9918A is not there |
| TMS9918A (2) | The bitmap page is not there |
| Off (3) | Neither is there, and the Dazzler is off |

A device that is not there is held in reset: its display goes at once, its registers are
cleared, its interrupt ends and its ports read `FF`, as in a core without it. The Dazzler's
ports still answer. The memory does not change. So **Off** brings the terminal back from any
graphics, and it stays when the setting goes back to Auto.

### TMS9918A (`0x98`-`0x99`)

`Components/VDP18/tms9918.vhd` is a TMS9918A, the video display processor of the MSX, the
ColecoVision and the TI-99/4A. The registers, the memory tables and the display modes are those
of TI's data manual.

**Compatible addresses.** `98` and `99` are the ports of this chip in several other Z-80
machines, so a program that uses the chip directly on one of them finds it here, too:

| Machine | Ports of its TMS9918A or V9938/58 | |
|---|---|---|
| MSX | `98`, `99` | the same |
| RCBus and RC2014 systems, as RomWBW sets them up | `98`, `99` | the same |
| N8, MBC, and the SCG board for the ECB bus | `98`, `99` | the same |
| ColecoVision | `BE`, `BF` | different: those ports are the MMU's here |
| NABU, Duodyne | `A0`, `A1` | different: those ports are the front panel's here |

Only the video chip is the same. A program that also needs the other machine's BIOS, keyboard,
joysticks (the ones here are at other ports, see below) or memory layout does not run, which includes the MSX's games. RomWBW's own
TMS9918A driver is not turned on; its console is the machine's 80-column terminal.

| Port | R/W | Function |
|------|-----|----------|
| `98` | R/W | Video memory at the address counter, which then goes up by one |
| `99` | R   | Status: bit 7 end of the frame, 6 fifth sprite on a line, 5 sprites touch, 4:0 number of the fifth sprite. Reading clears bits 7 to 5, and the next byte written to `99` is the first of a pair |
| `99` | W   | Two bytes: the low half of an address, then `00` + bits 13:8 to read or `40` + bits 13:8 to write; or a value, then `80` + register number, 0-7 |

- **Modes:** Graphics I, Graphics II, Multicolor and Text (40×24), with 32 sprites, 4 on a
  line. There is no external video input.
- **Video memory:** 16 KB in page 8195 of the block RAM, physical `0x800C000` to
  `0x800FFFF`. The Z-80 can also reach it there, through the MMU. It is the memory of rows
  153 to 203 of the bitmap page, so each device overwrites the other's display, also while
  that one is on the screen.
- **No waiting:** the Z-80 can write and read at full speed at any time, `OTIR` and `INIR` at 25
  MHz included. The original chip needs up to 8 µs between two accesses; programs that
  wait for it work too.
- **On the screen:** 256×192 at twice the size, in the middle, with the backdrop color all
  around it, while the display is on (register 1, bit 6). If the bitmap page is on as well,
  the one turned on last is shown. With the display off the next page is shown, the terminal
  as a rule, and not an empty screen in the backdrop color.
- **Interrupt:** with register 1 bit 5 set, at the end of each frame, 60 times a second, on
  the Z-80's `INT` pin until the status is read. An interrupt handler must know about
  it: RomWBW's does not, so a program under RomWBW polls the status instead, or puts its own
  handler in front.
- **To test for it,** read `99` twice: the second value is never `FF` when it is there.
- A machine reset, and an OSD setting that rules the device out, clear all registers.
- Extensions of later chips (V9938, F18A) are not there, nor is the Yamaha chips' 80-column mode.

### Joysticks (`0x18`-`0x1F`)

The first two controllers connected to the MiSTer appear as a Cromemco D+7A I/O board with two JS-1
joystick consoles, at the board's usual ports. Programs for that pair, most of them games for the
Dazzler, find it there.

| Port | R/W | Function |
|------|-----|----------|
| `18` | R | Buttons, **0 = pressed**: bits 0-3 are buttons 1-4 of console 1, bits 4-7 those of console 2 |
| `19` | R | Console 1, X: a signed number, -127 (left) to 127 (right), 0 in the middle |
| `1A` | R | Console 1, Y: -127 (down) to 127 (up) |
| `1B`, `1C` | R | Console 2, X and Y |
| `1D`-`1F` | R | 0: the other analog inputs of the D+7A |

- The stick (the left one) gives all values between, and 0 within 12 of the middle, so a worn stick
  does not drift. The direction pad gives -127, 0 or 127, and wins over the stick.
- An axis is never -128 (`80`). Without a controller all axes read 0 and all buttons are open.
- A value is ready at once: there is no conversion to start or to wait for.
- Writing does nothing. On the original, ports `19` and `1B` drive the loudspeakers in the consoles;
  that sound is not there.
- The controllers do not type: the keyboard goes to the terminal, as always.

### Floating point unit (`0xDA`-`0xDB`)

`Components/FPP/` calculates with IEEE 754 single precision numbers and with decimal numbers of 2 to 14
digits. The decimal commands, number format and error bits are those of the North Star FPB-A
floating point board, but the board's memory-mapped interface is not there: software for the FPB-A must
be changed to use the ports.

| Port | R/W | Function |
|------|-----|----------|
| `DA` | W | The command, then the bytes of the operands |
| `DA` | R | `00` until the result is ready; then once the status, bit 7 set; then the bytes of the result |
| `DB` | W | Any value: forget everything, and expect a command |
| `DB` | R | Bit 7: a status is waiting. Bit 0: it takes a command or operand byte. Reading changes nothing |

One operation: write to `DB`; write the command and the operands to `DA`; read `DA` until bit 7 is set;
read the result from `DA`.

| Command | Operation | Bytes in | Bytes out |
|---------|-----------|----------|-----------|
| `01` `02` `03` `04` | single: left + - × ÷ right | right, left: 4 each | 4 |
| `05` | compare singles: `00` equal, `01` left > right, `FF` left < right, `02` not comparable (a NaN) | right, left: 4 each | 1 |
| `06` | 32-bit signed integer to single | 4 | 4 |
| `07` `08` | single to integer: to the nearest, toward zero | 4 | 4 |
| `P1` `P2` `P3` `P4` | decimal, `P` digits: left + - × ÷ right | right, left: 1+P/2 each | 1+P/2 |
| `P5` `P6` | decimal to single, single to decimal | 1+P/2, 4 | 4, 1+P/2 |

- **The right operand goes first.** `P` is `2`, `4`, `6`, `8`, `A`, `C` or `E`.
- **Singles and integers** go lowest byte first.
- **Decimal numbers** begin with a byte for the sign (bit 7) and the exponent (excess 64; 0 means the
  number is zero), then come pairs of digits, the lowest pair first. The value is 0.ddd... × 10^exponent.
- **Status:** bit 7 is always set; 4 invalid, 3 overflow, 2 underflow, 1 division by zero, 0 inexact. `AND
  1E` leaves the errors.
- **Singles** round to the nearest, ties to even. Numbers too small for the normal format count as zero.
- **Time:** at most 0.8 µs for a calculation and 2.7 µs for a conversion between decimal and single.
  At 25 MHz the Z-80 needs longer than that to send the operands, but a program must still wait
  for bit 7: it may be interrupted, or run on a faster machine.
- **To test for it,** write to `DB` and read it: `01`. Without the unit it reads `FF`.
- An interrupt routine that uses the unit destroys the calculation it interrupts. Nothing in RomWBW does.

The formats, all rules, and more examples: [`doc/FLOATING_POINT.md`](doc/FLOATING_POINT.md). CamelFORTH has words
for the unit: [`forth/fpp/README.md`](forth/fpp/README.md). North Star's `FPBASIC` and `CFPBASIC` calculate with it under CP/M
([`nsbasic/README.md`](nsbasic/README.md)). Example: 1.0 ÷ 3.0 is command
`04`, `00 00 40 40`, `00 00 80 3F`; the answer is `81` (inexact), `AB AA AA 3E`.

### Real-time clock window detail (`0x70`-`0x71`)

`Components/RTC/ds12887.vhd`, a behavioural Dallas DS12887 (MC146818
compatible) with 128 registers. The 7-bit register address cannot be decoded
directly in the 8-bit I/O space, so access is through an AT-style index/data
pair (decode `n_rtcCS`, `cpuAddress(7 downto 1) = "0111000"`):

| Port   | Write                                   | Read                         |
|--------|-----------------------------------------|------------------------------|
| `0x70` | register index (bits 6..0; bit 7 ignored) | current index (bit 7 = 0)  |
| `0x71` | write the register selected by the index | read the register selected by the index |

The index is not auto-incremented and is cleared on reset.

Register map (see `Components/RTC/README.md` for full detail):

| Index         | Register                                                                  |
|---------------|---------------------------------------------------------------------------|
| `00`          | Seconds                                                                   |
| `01`          | Seconds alarm                                                             |
| `02`          | Minutes                                                                   |
| `03`          | Minutes alarm                                                             |
| `04`          | Hours                                                                     |
| `05`          | Hours alarm                                                               |
| `06`          | Day of week (1 = Sunday)                                                  |
| `07`          | Day of month                                                              |
| `08`          | Month                                                                     |
| `09`          | Year (00-99)                                                              |
| `0A`          | Register A (UIP, DV2..0, RS3..0)                                          |
| `0B`          | Register B (SET, PIE, AIE, UIE, SQWE, DM, 24/12, DSE)                     |
| `0C`          | Register C (IRQF, PF, AF, UF); read clears all flags                      |
| `0D`          | Register D (VRT)                                                          |
| `0E`,`0F`     | Unused, read `0xFF`                                                       |
| `10`-`7F`     | 112 bytes of general-purpose RAM (volatile; not battery backed)           |

- **Time source:** the MiSTer HPS pushes the host's local time (BCD) when the
  core is loaded and once a minute thereafter (`hps_io` `RTC[64:0]`). The
  clock starts running from that time in 24-hour BCD mode, so software sees a
  valid clock without any setup. Once software writes the time/calendar
  registers the periodic host refresh no longer overrides them. The time is
  re-read from the host on each core reset, and the RAM is not preserved
  across FPGA reconfiguration.
- **Bus timing:** the DS12887 model sees a one-clock `req`/`wrt` pulse per
  `IN`/`OUT` to `0x71`, so reading Register C clears the flags exactly once.
- **Not implemented / deviations:** the SQW output is not generated, DST is
  stored but has no effect, and the interrupt output is **not connected**
  to the Z-80 `/INT` (that pin is driven by the interval timer, terminal
  and serial UART, above); software must poll Register C.
  Periodic-interrupt tap rates are derived from the 50 MHz clock (< 0.02 %
  error).

```
        LD   A,00h
        OUT  (70h),A       ; select seconds
        IN   A,(71h)       ; A = seconds (BCD)
        LD   A,0Bh
        OUT  (70h),A       ; select Register B
        IN   A,(71h)
```

### PSG sound: dual YM2149 (`0x50`/`0x51` and `0x68`/`0x60`)

Two YM2149 / AY-3-8910 programmable sound generators, three tone channels
and one noise generator each, mixed to stereo and played through the
MiSTer audio output (HDMI and the analog jack). `Components/PSG/MrZ80_PSG.sv`
wraps the vendored `YM2149_PSG_system` (`Components/YM2149`, from
[epsilon537/YM2149_PSG_system](https://github.com/epsilon537/YM2149_PSG_system),
built on [jotego/jt49](https://github.com/jotego/jt49), GPL-3.0). The chips
are clocked at 1.7897725 MHz (the MSX clock, RomWBW's `AY_CLK`), derived
from the 50 MHz system clock, so pitch does not depend on the CPU speed.
Each channel uses a 10-bit logarithmic DAC table, which is a close match to
a real YM2149's output levels.

#### Programming model

Each chip is a standard AY-style SELECT/DATA port pair: write the register
number to SELECT, then write the value to DATA (or read it back).

| Port   | Write                 | Read                                         |
|--------|-----------------------|----------------------------------------------|
| `0x50` | device 1 SELECT       | selected register                            |
| `0x51` | device 1 DATA         | selected register (where RomWBW `ay.asm` reads) |
| `0x68` | device 2 SELECT       | selected register (where vibetune reads an "EB" card) |
| `0x60` | device 2 DATA         | selected register                            |

| SELECT value | Device 1                          | Device 2               |
|--------------|-----------------------------------|------------------------|
| `0x00`-`0x0F` | PSG registers R0-R15             | PSG registers R0-R15   |
| `0x80`-`0x89` | left mixer registers 0-9 (MrZ80 extension) | deselected |
| `0x90`-`0x99` | right mixer registers 0-9 (MrZ80 extension) | deselected |
| anything else | deselected                       | deselected             |

A deselected chip drops DATA writes and reads `0xFF`, the way a real
AY-3-8910 ignores a latched address whose upper nibble is not its chip
code. Legacy software never writes a SELECT value above 15, so it cannot
reach the mixer registers by accident. The SELECT latches clear on reset.

The PSG registers are the standard AY-3-8910 set: R0/R1, R2/R3 and R4/R5 are
the 12-bit tone periods of channels A, B and C (frequency =
1789772 / (16 x period)); R6 is the noise period; R7 is the mixer enable
(bits 0-2 tone A-C, bits 3-5 noise A-C, **0 = on**; bits 6-7 I/O port
direction); R8-R10 are the channel volumes (0-15, bit 4 = use envelope);
R11/R12 are the envelope period, R13 the envelope shape (a write restarts
it), and R14/R15 the I/O ports (not wired to anything; they read back the
written value when set as outputs, R7 bits 6/7 = 1, and 0 as inputs). Unused bits read back as 0, as on the
AY-3-8910 (for example R1 reads back 4 bits).

#### The stereo mixers

The two chips do not each get one output. Both feed **two mixers, one for
the left output and one for the right**, and each mixer sums all six
channels, A, B, C of device 1 (mixer inputs A-C) and A, B, C of device 2
(mixer inputs D-F), each with its own gain, and then applies a DC filter,
bass and treble shaping and a master volume. Panning a channel is therefore
a matter of giving it different gains on the two sides. Registers of one
mixer (SELECT `0x80`+n for the left, `0x90`+n for the right, through the
device-1 ports):

| n | Register | Notes |
|---|----------|-------|
| 0-5 | gain of A, B, C, D, E, F | 0 = off; the product is input x gain / 256, so 64 = 1/4 of full scale |
| 6 | master volume | 0 = mute, 128 = 100 %, 255 = 200 % with a limiter |
| 7 | phase invert | bit n inverts channel n (A-F) on this side |
| 8 | bass | 1 = most bass ... 63 = least; 0 lets DC through, do not use |
| 9 | treble | 0 = full bandwidth ... 255 = muffled |

#### OSD "PSG Stereo": Mono, ABC, ACB

The OSD option picks the panning that the core writes into the mixers.
"ABC" and "ACB" are the two stereo conventions used by AY music, named
after the left-to-right order of the three channels:

| OSD | Channel A | Channel B | Channel C | Used by |
|-----|-----------|-----------|-----------|---------|
| Mono | centre | centre | centre | MSX, the vendor default |
| ABC | left | centre | right | ZX Spectrum 128 stereo add-ons, Amstrad CPC |
| ACB | left | right | centre | Pentagon and many demoscene players and trackers |

Device 2's channels are panned the same way as device 1's, so a
TurboSound (two-chip) tune keeps each chip's stereo image. "Left" and
"right" are not hard: a side channel is mixed 3:1 (gains 96 and 32 of 256),
so it never disappears from one ear on headphones, and a centre channel is
64 on both sides. Every mode keeps the total gain per side at 384, so
changing the option does not change the loudness. The MiSTer framework's
own L/R mix (`AUDIO_MIX`) is left off.

The core applies the option after every reset and whenever it changes in
the OSD. An OSD change rewrites only the gains (registers 0-5) of both
mixers: software changes to the master volume, phase invert, bass or
treble are kept, but software gain settings are overwritten. Software can
read the gains back to see which mode is in effect (`testing/psgtest.asm`
does).

#### Reset: both chips start silent

A Z-80 reset (OSD Reset, the reset button, power-up) resets both PSGs and
both mixers. The PSG registers reset to 0, so every channel volume is 0 and
neither chip makes a tone. The mixers' DC filter would still produce a thump
at power-up, because the silent DAC level is not centred and the filter
takes about 12 ms per time constant to centre it. The core therefore holds
both master volumes at 0 for 200 ms after reset (about 17 time constants),
then writes the OSD panning and sets the master volume to 128. The output
is exactly zero during that window, and afterwards it is a constant
residual of a few LSB (-72 dBFS, the filter's resolution) with no AC
content. Software can write the PSG registers at any time; it is only the
mixer output that is held off for those first 200 ms.

#### Software

- **RomWBW:** `cfg_MRZ80.asm` sets `AYENABLE TRUE`, `AYMODE AYMODE_COLECO`
  and `AY_CLK 1789772`. The stock `ay.asm` driver finds device 1 at
  `0x50`/`0x51` (it probes by writing R2 and reading it back from `0x51`) and
  the boot banner shows `AY: MODE=COLECO IO=0x50`. RomWBW drives only one AY.
  `TUNE.COM` plays PT3 tunes: plain `TUNE file.pt3` finds the chip itself and
  prints `MrZ80 YM2149 PSG (50H/51H), timer mode`. It can also use the sound
  driver (`--hbios`) or be told which ports to use (`-coleco`). Its automatic
  detection depends on the MrZ80 entry in its table, so use the copy that comes
  with this machine's RomWBW: the standard Coleco entries read the chip back at
  `0x52`, which this core does not decode.
- **`MZINFO.COM`**: `MZINFO PSG` shows every register of both chips and the
  mixers. With arguments it plays tones (`PSG TONE`), sets the chip mixer
  (`PSG MIX`), panning (`PSG PAN`) and master volume (`PSG MASTER`), and silences
  the chips (`PSG OFF`). See `USER.md` §9.2.
- **`RTTTL.COM`** plays ringtones in Nokia's RTTTL text format on any channel of
  either chip, with up to three voices. 38 sample `.RTX` tunes are supplied. It
  drives the ports directly, or uses only the HBIOS sound driver with `/H`.
- **vibetune** (`VTUNE.COM`, [jduraes/vibetune](https://github.com/jduraes/vibetune)):
  takes device 1 from the HBIOS sound driver automatically. For two-chip
  TurboSound tunes, run `VTUNECFG` and set the TurboSound hardware to
  dual-card and the second AY card to **EB**, which is `0x68`/`0x60` on a
  Z-80 (the copy on the MrZ80 utilities disk is already set up this way). Do not use the `-coleco` switch: vibetune's forced Coleco
  configuration swaps the SELECT and DATA ports (it uses `0x51`/`0x50`),
  unlike its own card-2 table, its README and RomWBW. The automatic (HBIOS)
  path is correct.
- **`testing/psgtest.asm`** probes both chips, prints the mixer gains and
  the OSD mode, and plays the opening motif of *Close Encounters of the
  Third Kind* (G4 A4 F4 F3 C4) on device 1 channel A, then device 2
  channel C. Under ABC the first pass is heard on the left and the second
  on the right.

#### Implementation notes

- `MrZ80_PSG` holds the two SELECT latches and steers one shared bus into
  `YM2149_PSG_system`, whose own interface is a flat 8-bit address (high
  nibble 0 = PSG A, 1 = PSG B, 8 = left mixer, 9 = right mixer) with
  level-sensitive writes. The CPU always has priority on that bus; the
  panning sequencer writes only in idle clock cycles. Register reads are
  registered and valid about 2 clocks after the address settles, well
  inside a Z-80 I/O cycle (100 ns at every CPU speed).
- `YM2149_PSG_system.sv` takes its build options from the build, not the
  file (upstream sets them from a manifest): `MrZ80.qsf` defines
  `USE_STEREO` and `USE_DUAL_PSG` as `VERILOG_MACRO`s, and `sim/run_psg.sh`
  passes the same macros. Without them the core would have one mono PSG
  and no device 2. `USE_I2S` stays undefined.
- `Components/YM2149` is vendored unmodified, but its `BHG_jt49_exp.sv` is
  not compiled: Quartus 17.0 rejects the way its `BHG_jt49_exp_lut.vh`
  builds the table. `Components/PSG/BHG_jt49_exp_q17.sv` (same module,
  generated by `tools/gen_bhg_lut.py` from that `.vh`, identical tables)
  replaces it in `MrZ80.qsf` and in the simulation lane.
- Verification: `make -C sim psg` (Verilator, about 25 s) checks the ports,
  readback, read masks, deselection, the sequencer in all modes, silence
  from reset, and tone pitch and panning on both chips. The GHDL lanes use
  `sim/MrZ80_PSG_stub.vhd`, an absent device.

### Front-panel subsystem register map (within the `0xA0`-`0xA7` window)

Decoded by the `FrontPanel_Subsystem` block from `addr(2 downto 0)`
relative to `io_cs`. Offsets are shown against the current base of
`0xA0`; if the window is relocated later, software access addresses
shift accordingly.

| Port  | R/W | Function                                                                                  |
|-------|-----|-------------------------------------------------------------------------------------------|
| `0xA0`| R/W | Global brightness (0..255, "scale8" style: 0xFF ~= full brightness, 0x00 = fully off). Applied to every channel of the selected color -- see `Components/FRONTPANEL/README.md`. |
| `0xA1`| R/W | Map high: write sets map bits 9:8 for later `0xA5` writes (chain longer than 256 bits); read returns map bits 9:8 of the entry at the global pointer (read before `0xA5`). Replaces the former inert fade-rate register -- see `Components/FRONTPANEL/README.md`. |
| `0xA2`| R/W | Global pointer (LED index used by `0xA3`, `0xA5`, `0xA6`). Auto-advance on `0xA3`/`0xA5`/`0xA6` wraps at `NUM_LEDS` back to 0. |
| `0xA3`| W   | Color stream, R,G,B order (not the LEDs' native GRB -- reordered internally, hidden from software). Six bytes per LED: on-R, on-G, on-B, off-R, off-G, off-B. The sixth byte auto-advances the global pointer. While `0xA4` bit 0 is 1 the colors go to the framebuffer's own color map (yellow on, black off after reset); otherwise to the active profile.|
| `0xA4`| R/W | Mode register, resets to `0x06`. Bit 0: 0 = mirror capture chain, 1 = framebuffer (set it before writing the framebuffer's colors). Bit 1: refresh hold-off (resets to 1) -- while the T80's RFSH_n is low (M1 T3/T4 / HALT, I:R on the address bus) the capture chain's input registers freeze, so no sample is taken of refresh state. Bits 3:2: lamp model -- `00` snapshot (on/off, the window's last sample), `01` LED (brightness = duty cycle, reset default), `10` incandescent (lagged warm-up/cool-down), `11` as LED; the OSD item "Panel Lamps" can override it without affecting this register. Bits 7:4 read 0. See `Components/FRONTPANEL/README.md`. |
| `0xA5`| R/W | Mapping-table entry at the global pointer. Both reads and writes auto-advance the pointer.|
| `0xA6`| R/W | Framebuffer bit at the global pointer. Both reads and writes auto-advance the pointer.    |
| `0xA7`| R/W | Active profile number (low 3 bits, 0 at reset). Selects the profile whose map/colors `0xA3`/`0xA5` access (`0xA3` only outside framebuffer mode) and that drives the LEDs (latched per refresh frame). The OSD item "Panel Profile" can override the displayed profile without affecting this register. See `Components/FRONTPANEL/README.md`. |


## System Support Processor (SSP) monitor

An embedded RISC-V core (FemtoRV32) running Mecrisp-Quintus Forth gives the
machine a debug console.  It claims **no Z80 I/O ports**: it reaches the
Z80 side only through the CPU's bus-request path (parking the T80 on an
instruction boundary) and, for physical memory, by borrowing the SDRAM client
wiring while the Z80 is parked.  With the OSD **SSP Enable** item off it is
electrically transparent.  The panel's sense ports `0xFB`-`0xFF` are served by the switch interface,
not by the SSP firmware.

* **Breakpoints:** monitor `B` / `BC`; four slots compared by hardware
  (`ssp/rtl/ssp_bp.vhd`) with the MMU's physical address of every Z80 memory
  cycle -- execute slots stop before the instruction, data read/write slots stop
  after it.  See `doc/SSP_DESIGN.md` §8.  A slot can be a **hook**:
  `B n aaaa [t] WORD` runs the Forth word `WORD` on each hit and lets the Z80 go
  again, without taking its console.  The bridge register `BP_HOOK` (`0x184`, one
  bit per slot) marks the hook slots: a hit of only hook slots parks the Z80 but
  leaves `CTRL.CONSOLE_OWN` clear, so the Z80's serial and video console is not
  switched away while the monitor firmware runs the word.  Any hit that includes a
  non-hook slot hands the console over as before.  Cost to the Z80: it is parked
  (not clocked, INT stays pending) for the firmware's service time, about 80 us per hit
  for an empty counting word; a longer word adds its own run time.  See `doc/SSP_MANUAL.md`
  §5.
* **Front-panel levers:** the macro sequencer (`ssp/rtl/fp_engine.v`)
  runs EXAMINE, DEPOSIT, PORT, LOAD, RESET CPU / SYSTEM, RUN / STOP, STEP and the
  MMU switch in hardware, without the firmware.  Until the panel board exists
  (`FP_LIVE`) its switches come from the monitor's **virtual panel**:
  `PANEL ON`, `PANEL SW xxxxxxxx`, `PANEL F1+` ... `PANEL F9-`, `PANEL ENC`,
  `PANEL PUSH`, `PANEL ESC` -- see the `PANEL` notes in `ssp/fw/apps/monitor.fs`.

* **Entry from the OSD:** **Enter SSP Monitor** enters the
  monitor without needing **Serial Escape**; **SSP Console** chooses where:
  *Serial*, with the Z80 parked, or *Video*, with the Z80 running on after some microseconds -- the monitor's own 80x25 terminal (green text), which
  replaces the Z80's screen on HDMI/VGA and takes the keyboard until `G`.  The Z80's terminal is untouched (screen, cursor, unread
  keys), and with the monitor on video the serial port stays the Z80's.
* **Entry:** the escape character (`^]` by default; OSD **Serial Escape**
  on) typed on the active serial port parks the Z80 and hands that serial
  console to the monitor (whatever **SSP Console** says).  `G` hands it back.
* **Commands:** `E`/`D` examine/deposit, `R [name value]` registers (show / set
  one), `G [aaaa]` go/continue, `RUN` / `STOP` let the Z80 run / park it and stay in the monitor,
  `I`/`O` Z80 I/O ports, `MAP` MMU frames, `S [n]` single-step (interrupts held
  off during the sequence), `U [aaaa [n]]` unassemble, `T [n] [R]` instruction history
  (see below), `PHY`/`LOG` address mode,
  `RESET CPU` (Z80 only: the vent + `JP $0000`; MMU and peripherals untouched) and
  `RESET SYSTEM` (whole core ~1.3 ms, the SSP too, boot image and SDRAM kept: the
  OSD **Reset** depth), `F` raw Forth, `?` help.  Every command also answers to a
  unique prefix of its name; `RESET` must be spelled out and takes a target.
* **Addressing:** logical (the Z80's MMU-translated 64 KB view, the default) or,
  after `PHY`, **physical**: up to 7 hex digits covering the SDRAM window
  `0x0000000`-`0x7FFFFFF`, bypassing the MMU.  The block-RAM page (physical
  `0x8000000`) is not reachable in physical mode (rejected with `?`); use the
  logical view for it.  The Z80 is parked for each physical access.
* **Instruction history (`T`):** `ssp/rtl/ssp_hist.v` records one entry per
  instruction the Z80 starts -- the logical and physical address of its first opcode
  byte, from the opcode fetch itself, so it costs the CPU nothing and survives a
  `RESET CPU`.  Not recorded: the prefix bytes of one instruction, interrupt
  acknowledge cycles, the re-fetches while halted, the SSP's own bus cycles, and the
  trampoline's injected `JP`.  Consecutive executions of the same instruction (a
  `JR $` wait loop, `DJNZ $`, `LDIR`) are one entry with a count.  The buffer holds
  4096 entries (16 M10K blocks); the newest 1024 also keep `A F BC DE HL SP IX IY`
  as they were when that instruction started (12 more M10K blocks; BC/DE/HL follow
  `EXX`).  Both depths are parameters on the `ssp_top` instance in `MrZ80.sv`
  (`HIST_AW`, `HIST_RW`); the bridge registers `HIST_*` report them.
* **Register write (`R name value`):** the T80 has a direct register load, the
  write side of its 212-bit register export: `DIRSet` loads every register from
  `DIR` (same layout) in one clock while the CPU is parked on an instruction
  boundary (`doc/t80_reg_debug_vector.md` §5; derived from the `DIRSet` port of
  Sorgelig's MiSTer T80 in the Amstrad PCW core).  The bridge stages the vector
  in `WR_REG0..6` (`0x194`-`0x1AC`) and drives the load from `REG_CTL`
  (`0x1B0`): `SETTLE` steps one injected `NOP` so the instruction the CPU
  stopped after finishes its overlapped write-back, then restores PC and R;
  `LOAD` (refused until the park is settled) loads `WR_REG`, with `UNHALT`
  also leaving HALT.  The `NOP` fetch makes no history entry and matches no
  breakpoint.
* **Loading Forth source:** the OSD's **SSP Source File** puts a text file in
  SDRAM at `0x7000000`, from where the monitor compiles it (`USER.md` §12.5).
* **Reference:** user guide `USER.md` §12; manual `doc/SSP_MANUAL.md`; tour `doc/OVERVIEW.md` §6; register map
  `doc/SSP_REGS.md`; design, for developers, `doc/SSP_DESIGN.md`.

## Undocumented Z-80 instructions

Besides the documented instruction set, the T80 core executes the
undocumented Z-80 instructions that real software relies on, among them the
`IXH`/`IXL`/`IYH`/`IYL` register halves, `SLL`, the `ED` mirrors of `NEG`,
`RETN` and `IM` (`ED 4E`/`66`/`6E` are `IM 0`, `ED 76` is `IM 1`, `ED 7E` is
`IM 2`; `ED 77` and `ED 7F` are NOPs), and the `DD CB d op` / `FD CB d op`
forms whose op names a register (`op & 7 /= 6`).  Those operate on
`(IX+d)` / `(IY+d)` like the `op & 7 = 6` form, and the rotates, shifts,
`SET` and `RES` also copy the result into the register (`DD CB d 00` is
`RLC (IX+d),B`), in the same 23 T; `BIT b,(IX+d)` with any register field is
`BIT b,(IX+d)`, 20 T.  A `DD`/`FD` prefix in front of an instruction that
does not use `HL` is ignored, as on a Z-80.

The undocumented flag bits (bits 5 and 3, and H, N and P where Zilog leaves
them undefined) follow a Zilog Z-80 for the block instructions: `CPI`/`CPD`
and their repeats, `INI`/`IND`/`OUTI`/`OUTD` and their repeats, and the
values seen when a repeating block instruction is interrupted.  Two
differences from a Zilog part remain:

- The internal `MEMPTR` register is not modelled, so `BIT b,(HL)` and
  `BIT b,(IX+d)` leave flag bits 5 and 3 at 0, where a Zilog Z-80 copies
  them from `MEMPTR`.
- `SCF` and `CCF` set flag bits 5 and 3 from `A` alone; a Zilog Z-80 also
  keeps the old bits when the previous instruction left the flags alone.

Neither affects documented behaviour.

### Instruction-set test results

Results on the MiSTer hardware, with the test programs run as `.COM` files
under RomWBW:

| Test program | Compares | Result |
|---|---|---|
| `ZEXDOC` (Frank Cringle's Z80 instruction exerciser) | registers, memory and the documented flags | all 67 tests pass |
| `ZEXALL` (the same tests) | the same, plus flag bits 5 and 3 | all 67 tests pass |
| `Z80DOC` ([raxoft/z80test](https://github.com/raxoft/z80test)) | registers and the documented flags | 150 of 159 pass |
| `Z80FULL` (the same tests) | registers and all flags | 142 of 159 pass |

The nine `Z80DOC` failures are the port-input tests (095-103: `IN`, `INI`,
`IND`, `INIR`, `INDR`).  They expect the value a ZX Spectrum returns from
port `FEh`, which this machine does not have, so they say nothing about the
CPU.  `Z80FULL` fails the same nine and eight more, which are the two
differences listed above: `BIT` (071-074, `MEMPTR`) and `SCF`/`CCF` (001,
002, 005, 006).  `ZEXALL` passes in spite of those differences, so a clean
`ZEXALL` run does not show that they are gone.

These programs do not check instruction timing or interrupts, and the
port-input tests above cannot pass here.  Two simulations compare the T80
with a reference emulator.  `sim/run_z80sweep.sh` runs 964 opcodes, nearly
everything that neither transfers control nor does I/O, and compares all
registers, all flags and the memory they touch.  `sim/run_z80ref.sh` covers
the `DD`/`FD CB` forms, the block instructions including port input, and the
`IM` opcodes.

## Custom CPU instructions

The T80 Z-80 core (`Components/Z80/T80_MCode.vhd`, `T80.vhd`) implements
the following non-standard instructions, all in previously undefined slots
of the `ED`-prefixed page.  On a stock Z-80 these opcodes execute as 2-byte
NOPs.  None of them affect the flags.

| Mnemonic    | Encoding | Operation                                              | T-states | Replaces (stock Z-80)                                   |
|-------------|----------|--------------------------------------------------------|---------:|---------------------------------------------------------|
| `F_NEXT`    | `ED 92`  | `PC <- (DE)`, `DE <- DE + 2`                           | 14 | `ex de,hl` / `ld e,(hl)` / `inc hl` / `ld d,(hl)` / `inc hl` / `ex de,hl` / `jp (hl)` (38 T, 7 bytes) |
| `F_ENTER`   | `ED 90 xx`  | `(IX-1) <- D`, `(IX-2) <- E`, `IX <- IX - 2`; `DE <-` the instruction's address + 3; then as `F_NEXT` | 20 | the code field `call docolon` and `docolon`'s `PUSHIX DE` / `pop de` / `F_NEXT` (55 T) |
| `F_DOVAR`   | `ED 91 xx`  | `(SP-1) <- B`, `(SP-2) <- C`, `SP <- SP - 2`; `BC <-` the instruction's address + 3; then as `F_NEXT` | 21 | the code field `call dovar` and `dovar`'s `pop hl` / `push bc` / `ld b,h` / `ld c,l` / `F_NEXT` (60 T) |
| `PUSHIX BC` | `ED C5`  | `(IX-1) <- B`, `(IX-2) <- C`, `IX <- IX - 2`           | 14 | `dec ix` / `ld (ix+0),b` / `dec ix` / `ld (ix+0),c` (58 T, 10 bytes) |
| `PUSHIX DE` | `ED D5`  | `(IX-1) <- D`, `(IX-2) <- E`, `IX <- IX - 2`           | 14 | as above, with `d` / `e`                                |
| `PUSHIX HL` | `ED E5`  | `(IX-1) <- H`, `(IX-2) <- L`, `IX <- IX - 2`           | 14 | as above, with `h` / `l`                                |
| `POPIX BC`  | `ED C1`  | `C <- (IX)`, `B <- (IX+1)`, `IX <- IX + 2`             | 14 | `ld c,(ix+0)` / `inc ix` / `ld b,(ix+0)` / `inc ix` (58 T, 10 bytes) |
| `POPIX DE`  | `ED D1`  | `E <- (IX)`, `D <- (IX+1)`, `IX <- IX + 2`             | 14 | as above, with `e` / `d`                                |
| `POPIX HL`  | `ED E1`  | `L <- (IX)`, `H <- (IX+1)`, `IX <- IX + 2`             | 14 | as above, with `l` / `h`                                |

Notes:

- All of them are 2-byte opcodes.  `ED F5` / `ED F1` (the
  `AF` positions in the `PUSH`/`POP` encoding pattern) are **not**
  implemented and remain NOPs.
- `F_ENTER` and `F_DOVAR` are code fields, the start of a Forth word whose
  body begins 3 bytes after the start of the instruction, as it does after a
  `CALL`. The CPU does not read the byte in between (`xx`). `F_ENTER` starts
  a colon definition (it saves the instruction pointer DE on the IX return
  stack and makes the word's body the new one), `F_DOVAR` a VARIABLE or
  CREATEd word (it pushes the top of stack BC and makes the body's address
  the new one). Both then dispatch to the next word through DE, as `F_NEXT`
  does. DE, BC and the push come from the current (`EXX`) bank; HL is
  untouched.
- `PUSHIX`/`POPIX` treat `IX` as a stack pointer for a stack that grows
  downward, with `IX` pointing at the low byte of the top item — the layout
  CamelFORTH uses for its return stack.  The register pair is taken from the
  currently selected (`EXX`) register bank; `IX` itself is not banked.
- No assembler supports these mnemonics; emit them with `DB`.  CamelFORTH
  (`forth/camel80.azm`) wraps them in macros: `next`, and `rpushbc`/`rpushde`/`rpushhl`
  and `rpopbc`/`rpopde`/`rpophl` for the return stack.  One build define, `CUSTOM=1`,
  makes them the custom instructions; without it they are the equivalent stock Z-80
  sequences.  It also makes the code field of every colon definition `F_ENTER` and of
  every VARIABLE or CREATEd word `F_DOVAR` (the `codefld` macro and `!CF`) instead of
  `call docolon` / `call dovar`.  `camelf.bin`, `camelf.com` (CP/M) and the CamelFORTH
  in the RomWBW ROM are built with it; their sign-on text ends in "custom
  instructions", and bit 6 of the word `PLATFORM` is set.
- Kernels built with it check at startup that the CPU has the instructions, and print
  an error and halt (standalone) or exit (CP/M, RomWBW) if it does not.
- Design notes, cycle-level comparison and verification:
  `HISTORY.md` and `doc/custom-forth-instructions.md`.
