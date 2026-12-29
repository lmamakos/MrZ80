# TMS9918A: design

A TMS9918A at ports `$98`/`$99`, with its 16 KB of video memory in the on-chip RAM that also
holds the [bitmap graphics page](GRAPHICS_DESIGN.md). Only one of the two devices works at a
time. How to program it is in [`HARDWARE.md`](../HARDWARE.md), "TMS9918A".

## 1. Decisions

- **The core is `vdp18`** (Arnim Läuger, 2006), which the MiSTer cores for the ColecoVision and
  MSX use. F18A was the other candidate: larger, with a 100 MHz clock, a 640×480 raster and
  Xilinx primitives. What is used and what was changed:
  [`PROVENANCE.md`](../Components/VDP18/PROVENANCE.md).
- **Memory: the RAM's last page, 8195.** A boot image loaded into the block RAM begins in the
  first one. It costs no block RAM; a memory of its own would take 16 M10K.
- **One owner at a time**, chosen in the OSD (§2).
- **Ports `$98`/`$99`**, as in the MSX and on RCBus boards. The ColecoVision's `$BE`/`$BF` belong to
  the MMU.
- **No terminal on it.** RomWBW's driver for it stays off: the machine has a better terminal.

## 2. Who has the memory

The OSD's **Graphics Device**, `status[34]`, is the signal `gfx_tms` in `MicrocomputerZ80CPM.vhd`:

| | 0, Bitmap | 1, TMS9918A |
|---|---|---|
| Second port of the RAM | reads for the bitmap page | reads and writes for the VDP |
| `$DC`–`$DF` | the bitmap page | read `$FF` |
| `$98`, `$99` | read `$FF` | the VDP |
| Held in reset | the VDP | the bitmap page |
| `bm_show`, `bm_r/g/b` to `vt_display` | the bitmap page's | the VDP's |

- The device without the memory looks as if it were not in the core. Programs that test
  for the bitmap page, as `GRAPHICS.md` tells them to, need no change.
- The change acts at once. The old device's picture goes, its registers are cleared and
  its interrupt ends. The memory stays as it is.
- `gfx_tms` is the only signal that says who the owner is. A choice by software, for example
  in the free bits of `$DC`, would be made there, as `$D8` does with the OSD's CPU speed.

## 3. Hardware: `Components/VDP18/tms9918.vhd`

Everything is in `clk_sys`, 50 MHz.

### 3.1 Accesses by the Z-80

`vdp18`'s own CPU interface waits for a time slot, like the chip. In simulation it lost bytes
written 6 µs apart; `OTIR` at 25 MHz writes one every microsecond. Here an access is
done in the next clock: the picture needs the RAM once in 14 clocks. The address of the
picture stays the same for all 14, so its byte comes a clock later at most and in time.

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
| ALMs, whole device | 24,933 of 41,910 | 25,426 |
| M10K, whole device | 512 of 553 | 513 |
| DSP | 51 of 112 | 51 |
| Setup slack, HDMI | 0.240 ns | 0.246 ns |
| Setup slack, `clk_sys` | 0.809 ns | 1.381 ns |
| Smallest slack of any kind | 0.070 ns | 0.085 ns |

`tms9918` itself takes 352 ALMs, 452 registers and the one M10K of its line buffers. The rest of the
difference is from one placement to the next.

## 5. Tests

- `make -C sim tms9918`, about a minute:
  - Nine scenes with random memory, in all four modes, with sprites of both sizes, magnified,
    over all edges and more than four on a line. All 518,400 pixels of a frame are compared
    with a second renderer (`sim/tms9918_check.py`), written from the data manual, and so are the
    sprite flags. The memory is read and written every 0.8 µs meanwhile.
  - All 16 KB written and read back with an access every 0.4 µs; the interrupt flag.
  - A Z-80 program on the whole machine at 25 MHz: ports with either device, `OTIR` and `INIR`, the
    same memory through the MMU, one interrupt a frame, and the change of owner both ways.
- `make -C sim vt220`: the title `TMS9918A`.
- `testing/test_tmsdemo.py`: the demo, in a Z-80 emulator.
- **On the board:** not yet.
