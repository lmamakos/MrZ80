# TMS9918A: design

A TMS9918A at ports `$98`/`$99`, with its 16 KB of video memory in the on-chip RAM that also
holds the [bitmap graphics page](GRAPHICS_DESIGN.md). Both devices work at the same time, and
the one turned on last is on the screen. How to program it is in [`HARDWARE.md`](../HARDWARE.md), "TMS9918A".

## 1. Decisions

- **The core is `vdp18`** (Arnim Läuger, 2006), which the MiSTer cores for the ColecoVision and
  MSX use. F18A was the other candidate: larger, with a 100 MHz clock, a 640×480 raster and
  Xilinx primitives. What is used and what was changed:
  [`PROVENANCE.md`](../Components/VDP18/PROVENANCE.md).
- **Memory: the RAM's last page, 8195.** A boot image loaded into the block RAM begins in the
  first one. It costs no block RAM; a memory of its own would take 16 M10K.
- **The device turned on last is shown**, by the enable bits that both have already. Programs
  need no new register, and nobody has to change a setting first. The OSD can override it (§2).
- **Ports `$98`/`$99`**, as in the MSX and on RCBus boards. The ColecoVision's `$BE`/`$BF` belong to
  the MMU.
- **No terminal on it.** RomWBW's driver for it stays off: the machine has a better terminal.

## 2. Which device is shown

Both have an enable bit that is 0 after a reset: bit 7 of `$DC`, and bit 6 of the VDP's register 1.
Programs fill the video memory first and set the bit last. So the bit cannot decide who may
use the memory, only whose picture is shown; both devices' ports work all the time.

- **Auto:** the device whose bit went from 0 to 1 last is shown. When it is turned off, the other
  one is shown if it is still on, otherwise the next page. Writing a 1 over a 1 changes nothing.
- The choice, `gfx_tms`, is taken over at raster position (0, 590), when `vt_display` chooses its
  page, so a picture never changes halfway down.
- The memory is shared all the same: what a program writes for one device shows in the
  other's picture, in rows 153 to 203 of the bitmap.

The OSD's **Graphics Device**, `status[35:34]`, is `gfx_sel` in `MicrocomputerZ80CPM.vhd`:

| `gfx_sel` | Bitmap page | TMS9918A | Dazzler |
|---|---|---|---|
| 0, Auto | works | works | works |
| 1, Bitmap | works | held in reset | works |
| 2, TMS9918A | held in reset | works | works |
| 3, Off | held in reset | held in reset | held in reset |

A graphics device held in reset looks as if it were not in the core: its ports read `$FF`, its
picture goes at once, its registers are cleared and its interrupt ends. The Dazzler's ports still
answer. **Off** is there to get the terminal back from any picture; since the registers are
cleared, the terminal stays when the setting goes back to Auto.

The menu goes through the settings in order and each acts at once, so the way from Auto to
TMS9918A leads through Bitmap and resets a VDP that is in use. That is accepted: with Auto there is
no need to go there.

## 3. Hardware: `Components/VDP18/tms9918.vhd`

Everything is in `clk_sys`, 50 MHz.

### 3.1 The RAM's second port

The arbiter is in `MicrocomputerZ80CPM.vhd`. The VDP raises `v_req` and has the port in the clock
in which `v_gnt` is high, but never in two successive clocks. The bitmap page has it the rest
of the time.

- **The bitmap page** keeps each address for 2 or 3 clocks, a pixel's width. `v_own` tells it
  which bytes are its own; one of the first two always is.
- **The VDP's picture** needs a byte once in 14 clocks, and the first one of the sprites 7 clocks
  after its address. It goes before the Z-80's accesses, and is in time even if one of those
  has just begun and both have to wait.
- **The Z-80's accesses** are done one at a time between those. `vdp18`'s own CPU interface waits
  for a time slot, like the chip; in simulation it lost bytes written 6 µs apart. `OTIR` at
  25 MHz writes one every microsecond, 50 clocks.

The status is taken, and its flags are cleared, at the beginning of the read; a flag that is set
during the read stays for the next one.

### 3.2 Raster

The chip has 262 lines of 342 pixels; the core's raster has 667 lines of 1250 clocks.

- **A line of the VDP takes two raster lines**, 2500 clocks: 342 pixels of 7 clocks, 2394, and a
  pause. Each line is shown twice, so the picture is exactly twice the size.
- **Only the lines that do something exist,** −3 to 192: sprites are looked for from line −1, and
  the interrupt comes in line 192. The frame rate is the raster's, 59.97 Hz.
- **Two line buffers,** 2 × 256 × 4 bits in one M10K. One is written while the other is shown.

| Raster line | |
|---|---|
| 70 | the VDP begins with line −3 |
| 78–461 | picture, x 224–735 |
| 460 | end of the picture: status bit 7, interrupt |
| 460–74 | 281 lines, 7.0 ms, for a program to change the memory unseen (the chip: 4.3 ms) |

The colors leave 9 clocks after the raster position, like those of every other source.

### 3.3 Known differences from the chip

- With the display off the screen shows the next page, not the backdrop. A program that ends
  with its display off gives the terminal back.
- Status bits 4:0 hold the number of the last fifth sprite, not of the last sprite looked at,
  when bit 6 is 0.
- Register 1 bit 7 (4 or 16 KB) and register 0 bit 0 (external video) do nothing.

## 4. Cost

Full builds with Quartus 17.0, worst of all timing corners:

| | Before | With the TMS9918A |
|---|---|---|
| ALMs, whole device | 24,933 of 41,910 | 25,411 |
| M10K, whole device | 512 of 553 | 513 |
| DSP | 51 of 112 | 51 |
| Setup slack, HDMI | 0.240 ns | 0.250 ns |
| Setup slack, `clk_sys` | 0.809 ns | 1.565 ns |
| Smallest slack of any kind | 0.070 ns | 0.073 ns |

`tms9918` itself takes 361 ALMs, 463 registers and the one M10K of its line buffers. The rest of the
difference is from one placement to the next.

## 5. Tests

- `make -C sim tms9918`, about a minute:
  - Nine scenes with random memory, in all four modes, with sprites of both sizes, magnified,
    over all edges and more than four on a line. All 518,400 pixels of a frame are compared
    with a second renderer (`sim/tms9918_check.py`), written from the data manual, and so are the
    sprite flags. The memory is read and written every 0.8 µs meanwhile.
  - All 16 KB written and read back with an access every 0.4 µs; the interrupt flag.
  - In both of these every request for the RAM has to wait for a clock, the worst the arbiter does.
  - A Z-80 program on the whole machine at 25 MHz: the ports of both devices, `OTIR` and `INIR`, the
    same memory through the MMU, one interrupt a frame, which device is shown after each
    change, all four settings of the OSD, and 20 lines of a bitmap while `INIR` reads the video memory.
- `make -C sim bitmap`: the bitmap page while the port is taken away at random moments and in every
  other clock.
- `make -C sim vt220`: the title `TMS9918A`.
- `testing/test_tmsdemo.py`: the demo, in a Z-80 emulator.
- `testing/test_wastenot.py`, half a minute: the game `wastenot`, the same way. It plays 13 rounds by itself, and some with keys.
- **On the board** (2026-12-29): the demo's picture with its checkerboard of single pixels, the sprites in front
  of it, and **Off**, which brings the terminal back; it stays when the setting is changed again. The
  bitmap page works with this core, too (`MZSHOW`). `wastenot` runs, and its multicolor scene, the most work for the Z-80, moves
  smoothly.
