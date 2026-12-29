# Bitmap graphics page: design

A 320×200 picture with 8 bits per pixel, kept in the 64 KB on-chip RAM and shown as one
more page beside the video terminal, the Dazzler and the SSP monitor. **It
is built, simulated and confirmed on the board** (§8.2). How to program it is in
[`GRAPHICS.md`](GRAPHICS.md). Figures marked *(est.)* are estimates; §9 says what
was checked and how.

## 1. Summary

- The picture lives in the on-chip RAM at physical `$8000000`. The Z-80 reads and writes
  it like any other memory, with no wait states.
- The RAM gets a second, read-only port for the display. **No block RAM is added.**
- Two sizes: 320×200 at 2× with a border, and 320×180 at 3×, which fills the screen.
- Three I/O ports: control, status and first row (vertical scrolling).
- The terminal and its scrollback are untouched and come back as they were.
- **Dazzler (§7):** the bitmap and the Dazzler are either/or *on the screen*, but the
  Dazzler keeps its own 2 KB buffer. Sharing the memory is possible, and would save
  2 of 553 block RAMs.

Not included: a programmable palette, double buffering, sprites or drawing hardware, a
frame interrupt, a border color.

## 2. Picture

### 2.1 Sizes

The raster stays as it is: 960×540, one pixel per clock at 50 MHz, 667 lines per frame.

| | Size 0 | Size 1 |
|---|---|---|
| Pixels | 320×200 | 320×180 |
| Scale | 2× | 3× |
| On screen | 640×400, x 160–799, y 70–469 | 960×540, the whole picture |
| Title line | shown as usual | hidden while this size is on the screen |
| Lines per frame without picture | 267 (6.675 ms) | 127 (3.175 ms) |

320×200 cannot fill the raster with equal pixels: 3× needs 600 lines. Pixels are square
in both sizes.

### 2.2 Color

| Bits | Gun | Expanded to 8 bits as |
|---|---|---|
| 7:5 | red | `RRR RRR RR` |
| 4:2 | green | `GGG GGG GG` |
| 1:0 | blue | `BB BB BB BB` |

`$00` is black and `$FF` is full white. There are no exact grays between them, because
blue has two bits.

## 3. Memory layout

**51 rows in each 16 KB page.** Each row is 320 bytes, left to right:

| Page | Physical address | Rows in memory |
|---|---|---|
| 8192 | `$8000000` | 0–50 |
| 8193 | `$8004000` | 51–101 |
| 8194 | `$8008000` | 102–152 |
| 8195 | `$800C000` | 153–203 |

```
page   = row / 51
offset = (row mod 51) * 320 + x
```

- 51 rows take 16,320 bytes, so the last 64 bytes of each page are not shown.
- **Why not one straight run of 64,000 bytes?** Rows 51, 102 and 153 would then cross
  from one page to the next, and a program with only one free 16 KB frame (§5) would
  have to treat them specially.
- There are 204 rows in memory and 200 or 180 on the screen. The display starts at any
  row and goes from row 203 to row 0, so scrolling up one line means writing one new row
  and changing one register (§6.2, "Scrolling").

## 4. Ports

`$DC`–`$DF`, which nothing decodes today.

| Port | R/W | Function |
|---|---|---|
| `$DC` | R/W | Control. Bit 7: show the picture. Bit 0: size. Bits 6:1: write 0, read 0 |
| `$DD` | R | Status. Bit 7: 1 while no line of the picture is being drawn. Bits 6:0 read 0 |
| `$DE` | R/W | First row, 0–203. Larger values are ignored |
| `$DF` | | Reserved, reads 0 |

- Control and first row take effect between two frames, at the start of raster line 590.
  That is 3.003 ms after status bit 7 goes high in size 0, and 1.253 ms in size 1. A later
  write counts for the frame after.
- They are two registers. If line 590 begins between the two `OUT`s, one frame shows the new
  value of one with the old value of the other.
- `$DE` reads back what was written, which may not be on the screen yet.
- A machine reset clears all three registers. It does not clear the memory.
- **Detection:** `IN A,($DC)` with the picture off reads `$00` or `$01`. A core without
  this feature reads `$FF`. Test this before waiting on `$DD`.

## 5. Using it from the Z-80

### 5.1 Mapping

The MMU already reaches the memory: page 8192 is `$2000`, so the high mapping byte is
`$20` and the low one is the page, 0–3. Write the low byte first; that clears the high one.

**Under RomWBW use frame 2, `$8000`–`$BFFF`.**

- HBIOS remaps frames 0 and 1 on every bank switch, and does so in interrupts, so a
  mapping made there does not last.
- Frame 3 holds the operating system (CP/M 2.2 starts at `$D000`) and the HBIOS proxy.
- The program must keep its own code, stack and disk buffers out of frame 2 while the
  picture is mapped there. It reads `$B2` and `$B6` first, and restores them before it
  exits.

```asm
; A = row in memory, 0-203.  Maps its page at 8000h; HL = address of its first pixel.
; Uses AF, C, DE.
ROWADR: ld      c,0
RA1:    sub     51
        jr      c,RA2
        inc     c               ; C = page, 0-3
        jr      RA1
RA2:    add     a,51            ; A = row within the page, 0-50
        ld      h,a
        ld      l,0             ; HL = row * 256
        ld      d,h
        ld      e,l
        srl     d
        rr      e
        srl     d
        rr      e               ; DE = row * 64
        add     hl,de
        set     7,h             ; the page is at 8000h
        ld      a,c
        out     (0B2h),a        ; low byte first: it clears the high one
        ld      a,20h
        out     (0B6h),a
        ret
```

### 5.2 The direct-access port

A program with no free frame can set the pointer at `$B8`–`$BB` and stream with `OTIR` to
`$BC`. Each page's 64 spare bytes must be written or skipped. HBIOS uses the same pointer,
so set it again after every system call.

### 5.3 Speed

`LDIR` and `OTIR` take 21 T-states per byte. These are best cases: `LDIR` reads its source
from SDRAM, which adds wait states whenever the cache misses.

| CPU speed | Fill 320×200 | Fill 320×180 | Rows between two frames, size 0 / 1 |
|---|---|---|---|
| 25 MHz | 54 ms | 48 ms | 24 / 11 |
| 16.7 MHz | 81 ms | 73 ms | 16 / 7 |
| 10 MHz | 134 ms | 121 ms | 9 / 4 |

A full redraw takes several frames and will be seen happening. Animation should change
parts of the picture, or scroll. There is no room for a second full picture.

## 6. Hardware

```
              port A (read/write)                port B (read)
 T80 ─► MMU ─► address, data, WR ─► on-chip RAM ─► bitmap ─► bm_r/g/b, bm_show, bm_full
                                    64K × 8         ▲  ▲               │
 T80 ─► $DC-$DE ────────────────────────────────────┘  │               ▼
 vt_timing ─► hpos, vpos ──────────────────────────────┴──────► vt_display ─► picture
```

Everything is in the 50 MHz `clk_sys` domain.

### 6.1 The RAM

`InternalRam64K` becomes a true dual-port `altsyncram` (`BIDIR_DUAL_PORT`), written by hand
like `ssp/rtl/ssp_sdp_ram.vhd`:

- Port A is exactly today's port, including its read-during-write mode.
- Port B has a registered address and an unregistered output. The bitmap page only reads
  through it; the [TMS9918A](TMS9918_DESIGN.md), which can have the port instead, writes too.
- It still takes **64 M10K**, measured (§8.1).
- If both ports use one address in the same clock, one pixel may be wrong for one frame.
- Entity and instance names stay `InternalRam64K` and `ram1`, because `MrZ80.sdc` finds
  the RAM by them.

### 6.2 The renderer: `Components/BITMAP/bitmap.vhd`

- Ports, a row counter, a column counter and an address counter. There is no multiplier
  in the pixel path: each new row adds 320 to the address, or 384 after the 51st row of
  a page. After row 203 the 16-bit address returns to 0 by itself.
- Between frames it turns the first row into a page, a row in the page and an address.
- Pixels leave **9 clocks** after their raster position, like every other source:

| Clock | |
|---|---|
| 7 | address of the first pixel at port B |
| 8 | RAM output |
| 9 | `r`, `g`, `b` |

- It reads one byte every 2 or 3 clocks, which leaves port B idle at least half the time.

#### Scrolling

Scrolling changes only where the renderer starts to read. No pixel is moved, and it takes no
extra memory cycles.

**Two copies of the first row.** The Z-80 writes `first_r`, at any time. Values above 203 are
dropped there, so that the rest of the logic never sees one. The renderer uses `first`, which
it loads from `first_r` once a frame. A frame is therefore drawn with one value from its first
line to its last. Everything is in `clk_sys`, so there is no clock crossing.

**From first row to address.** Three raster lines, each at `hpos` = 0:

| `vpos` | |
|---|---|
| 590 | `size` and `first` are loaded. `vt_display` chooses the page in the same clock |
| 591 | `first` is split into `page` (0–3) and `in_page` (0–50), by comparing it with 51, 102 and 153 instead of dividing |
| 592 | `row_addr` = `page` × 16384 + `in_page` × 320, by shifting and one addition |

Line 590 is after the last line of either size (469 and 539) and before the first line that
prepares the next picture (666 in size 1), so one moment serves both sizes.

**From row to row.** `row_addr` is the address of the row's first pixel. At `hpos` = 1100,
after the last of the 2 or 3 raster lines of a row:

| Row just drawn | Step | Why |
|---|---|---|
| `in_page` 0–49 | + 320 | the next row |
| `in_page` 50 | + 384, `in_page` = 0 | also passes over the page's 64 spare bytes |

**From row 203 to row 0** needs no logic of its own. Row 203 is the 51st of its page and
begins at `$FE80`; `$FE80` + 384 is `$10000`, which is 0 in 16 bits. This is why the picture
uses all four pages and the 204 rows that fit, rather than stopping at row 200. The rows that
are not shown, 4 or 24, are where a program draws what comes next.

**Time for a program,** measured in simulation:

| | Size 0 | Size 1 |
|---|---|---|
| Status bit 7 goes high, `hpos` 1101 of line | 469 | 539 |
| from there to line 590: the time to write `$DE` | 3.003 ms | 1.253 ms |
| from line 590 until bit 7 goes low again | 3.672 ms | 1.922 ms |

Bit 7 is the inverse of `live`, and it follows the size on the screen whether the picture is
shown or not. When it goes high the old frame has been drawn completely. A program that then
writes `$DE` in time can reuse the row that has left the screen at once.

**Not included:**

- *Sideways scrolling.* All 320 bytes of a row are on the screen, so there is no hidden column
  to draw in, and a new column means writes in all four pages.
- *A part that stays in place,* such as a heading. It would take a second first-row register
  and a raster line at which `row_addr` is loaded again.

### 6.3 Choosing the page

`vt_display` shows the first of these that is on:

1. SSP monitor
2. **bitmap**
3. Dazzler
4. Z-80 terminal

- **Enter SSP Monitor** therefore still gets the screen back from a hung program.
- The keyboard stays with the terminal, as it does with the Dazzler.
- `vt_title` gets a fourth page, named `Graphics`. Programs cannot change that title.
- For size 1, `vt_display` treats the title line as off.

### 6.4 Cost

| | Before | Change |
|---|---|---|
| M10K | 512 of 553 | **0** |
| ALMs | 24,937 of 41,910 | 87 for the renderer (the Dazzler takes 38) |
| DSP | 51 of 112 | 0 |

The new paths are short and stay within `clk_sys`. The tightest clock is HDMI's, and its
slack moves with every placement (§8.1); a new `SEED` may be needed.

### 6.5 Files

| File | Change |
|---|---|
| `Components/BITMAP/bitmap.vhd` | new; also in `MrZ80.qsf` |
| `Components/INTERNALRAM/InternalRam64K.vhd`, `sim/behav_ram_rom.vhd` | second port |
| `MicrocomputerZ80CPM.vhd` and its copy in `sim/` | chip select, read-back, instance |
| `MrZ80.sv` | wires to `vt_display` |
| `Components/VT220/vt_display.vhd`, `vt_title.vhd` | fourth page |
| `sim/sim_unused_io.asm` | skip `$DC`–`$DF` |
| `sim/run_*.sh` that build the whole machine | compile the new file |
| `utils/mzinfo.asm` | `MZINFO DZOFF` also turns the bitmap off |
| `USER.md`, `HARDWARE.md`, `README.md`, `doc/OVERVIEW.md`, `doc/ARCHITECTURE.md` and its diagram | describe it |

## 7. Combining it with the Dazzler

The Dazzler takes **2 M10K and 31 ALMs**. Its 2 KB buffer is a copy: it watches the
Z-80's writes to a window in ordinary memory and keeps what was written. That is what
lets 1976 software work unchanged and at full speed.

| | A. Separate buffers | B. Shared memory | C. Remove the Dazzler |
|---|---|---|---|
| M10K saved | 0 | 2 | 2 |
| ALMs saved | 0 | none *(est.)* | about 31 |
| Classic Dazzler software | works | works | **stops working** |
| Bitmap picture after Dazzler use | intact | rows 197–203 overwritten | n/a |
| On-chip RAM for other programs | free while the bitmap is off | the top 2 KB is lost to any Dazzler program | as A |
| New risk | none | the Dazzler writes memory it did not touch before | – |

**Recommendation: A.** The page order in §6.3 already makes the two either/or on the
screen. Sharing would save 0.4 % of the block RAM, and in exchange running a Dazzler
program would change memory that belongs to something else. 41 blocks are free.

C also breaks the project's own users of it: LIFE in the Forth blocks, the SSP's Life
program, and `dazzldemo.bin`.

### 7.1 How B would work

This is the design to use if block RAM runs short.

- **Place:** the top 2 KB of the on-chip RAM, `$800F800`–`$800FFFF`. A program booted into
  block RAM starts with only the first page mapped, so it is not disturbed unless it maps
  the last one itself. The bitmap loses rows 197–203:
  the last three rows of a 320×200 picture that starts at row 0, and none of a 320×180
  one. The two pictures do not both fit: 320×200 leaves 1,536 bytes, and the Dazzler needs
  2,048.
- **Writes:** port B gets a write enable. A Z-80 write into the Dazzler's window is held in
  a register and stored through port B one or two clocks later. Port A cannot be used,
  because the Z-80's own write may be going to the on-chip RAM at that moment.
- **Reads:** the Dazzler's cells are at least 4 pixels wide, so it reads on even clocks
  and its writes go in on odd ones.
- **Either/or:** turning one on turns the other off, in the registers and not only on the
  screen. Otherwise a hidden Dazzler would go on writing into the bitmap.

B changes only what is behind the ports, so A can become B later without changing any
program.

## 8. Building and testing it

| Step | Work | Done when |
|---|---|---|
| M1 | Second RAM port, its output unused except by a test register | full build: RAM still 64 M10K, no negative slack; `sim/run.sh` and `sim/run_perf.sh` pass |
| M2 | Renderer, ports, page choice, title | the tests below pass; full build with no negative slack |
| M3 | Demo program, `MZINFO`, documents | confirmed on the board |

M1 comes first because it is the one assumption that could sink the design.

### 8.1 M1 and M2 as measured

Full builds with Quartus 17.0, worst of all timing corners:

| | Before | M1: second port | M2: renderer |
|---|---|---|---|
| M10K, whole device | 512 | 512 | 512 |
| M10K, on-chip RAM | 64, single port | 64, true dual port | 64, true dual port |
| ALMs, whole device | 24,937 | 24,889 | 24,933 |
| Setup slack, HDMI | 0.224 ns | 0.071 ns | 0.240 ns |
| Setup slack, `clk_sys` | 0.617 ns | 0.806 ns | 0.809 ns |
| Smallest slack of any kind | 0.041 ns | 0.058 ns | 0.070 ns |

The whole-device figures include the differences from one placement to the next.

### 8.2 Tests

- `make -C sim bitmap`: the registers; every pixel of eight frames, in both sizes and with
  first rows on both sides of the page boundaries (0, 50, 153 and 203), so that pictures
  run from row 203 to row 0, with the registers changed while a frame is drawn; and a Z-80 program that checks the ports and draws, through the MMU and the
  direct-access port, on the whole machine.
- `make -C sim vt220`: the order of the pages, the title `Graphics`, and a full picture
  without a title line.
- `testing/test_gfxdemo.py` (after `make -C testing`): both builds of the demo in a Z-80
  emulator, every frame of a whole round.
- `sim/run_perf.sh`: `$DA`, `$DB` and the other unclaimed ports still read `$FF`.
- **On the board** (owner, 2026-12-28): both builds of `gfxdemo`, as a boot image and from
  CP/M, where it draws with the timer interrupt on, and `MZSHOW` work correctly. **Enter SSP
  Monitor** replaces a picture, and `MZINFO DZOFF` brings the terminal back.

## 9. What was checked

| Claim | How |
|---|---|
| Renderer, ports, page order | the tests of §8.2 |
| Times around line 590, and a write on each side of it | `bitmap.vhd` and `vt_timing.vhd` in GHDL |
| Scrolling routines in `GRAPHICS.md` | assembled with `um80` and run in a Z-80 emulator, up and down through all 204 rows, both sizes |
| 21 T-states per byte for `LDIR` and `OTIR` | the project's T80 in GHDL, 256 bytes, no wait states |
| `ROWADR` | assembled with `um80` and run in a Z-80 emulator for all 204 rows |
| Use of frames by HBIOS, `$D000` for CP/M 2.2 | read in the RomWBW sources |
| Block RAM, ALM and slack figures | the fitter and timing reports of the three builds (§8.1) |

**Not checked:** anything in §7.1. The simulations use a model of
the on-chip RAM, not the vendor's.

## 10. Open questions

1. **Dazzler memory:** separate (A, recommended) or shared (B)?
2. **Title line in 320×180:** hidden (as designed), or left over the top 20 raster lines,
   covering almost seven rows of the picture?
3. **Palette:** 3-3-2 is fixed here. A programmable one of 256 colors would take 1 M10K
   and two or three ports, and could be added later.
