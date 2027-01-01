# Dazzler — Cromemco color graphics for MrZ80

Chunky, colorful, and very 1976. This guide explains how to put a Dazzler display
on the screen: the two I/O ports, how bytes become colored squares, and what is
different from the original board.

To see it in action first, load `diags/dazzldemo.bin` from the distribution with
the OSD's **Boot Rom Image** item. If you would rather write something at once,
skip to the quick start in §13.

## 1. What it is

The Cromemco TV Dazzler (1976) was the first commercial color bitmap
graphics card for the S-100 bus. It had no frame buffer of its own: it
DMA-readed a region of the host's RAM and turned the bytes into a color TV
signal, 32×32, 64×64 or 128×128 "picture elements" in up to 16 colors.

MrZ80 implements the Dazzler as an emulated peripheral of the Z-80 core with
three deliberate architecture changes from the original board:

1. **No DMA and no bus hold.** Instead of stealing memory cycles, the
   peripheral *sniffs every Z-80 memory write* and maintains a small internal
   frame buffer. The CPU suffers **zero** slow-down (the original cost about
   15 %), and memory reads are completely untouched.
2. **Digital RGB, not NTSC composite.** The display is rendered in color on
   the 960×540 / 60 Hz raster of the built-in video terminal instead of encoding a 3.58 MHz composite signal.
3. **A "page" on the same screen.** The Dazzler display *replaces* the video
   terminal display while it is enabled, and gives it back when disabled,
   exactly like the SSP monitor's video page. The terminal keeps
   running underneath and keeps the keyboard.

## 2. The page model

```
  priority (top wins):   SSP monitor (video console, when shown)
                         bitmap     (while enabled, port $DC bit 7 = 1)
                         Dazzler    (while enabled, port $0E bit 7 = 1)
                         video terminal   (default)
```

* The screen switches to the Dazzler as soon as software sets the enable bit
  (port `$0E`, bit 7). Clearing it gives the screen straight back; under
  RomWBW CP/M, `MZINFO DZOFF` does that if a program has left its display up.
* Switching pages never disturbs sync: all three candidates run identical
  free-running timing off the same 50 MHz clock, so only the color signals
  swap.
* **Keyboard is not affected.** Keys keep going where they normally go — to the
  video terminal, or to the SSP monitor when it has the screen. You can type
  "blind" behind a Dazzler display and it appears when the page switches back.
* **Escape hatch.** If guest software enables the Dazzler and hangs, OSD
  **Enter SSP Monitor** takes the screen (the monitor outranks the Dazzler),
  and the OSD's **Reset** (or the monitor's `RESET SYSTEM`) clears the Dazzler
  entirely.

## 3. I/O ports

Faithful to the original's octal numbering: ports **016** and **017** =
hex **$0E** and **$0F**. Both are decoded with full 8-bit address match
(no S-100-style aliasing).

### OUT $0E — start address / control

| Bit | Function |
|---|---|
| 7 | **Enable** — 1 = Dazzler on (display page up, write-snoop armed); 0 = off (blank / terminal page) |
| 6..0 | **Display base address**, bits A15..A9. `base = value[6:0] × $0200` — the display window must begin on a 512-byte boundary |

Examples:
`OUT $0E, $80` → enabled, display window at `$0000`; `$81` → enabled at `$0200`;
`$88` → enabled at `$1000`.

### OUT $0F — display format

| Bit | Function |
|---|---|
| 7 | not used |
| 6 | **Resolution**: 0 = normal (4 bits/element), 1 = ×4 (1 bit/element) |
| 5 | **Buffer size**: 0 = 512 bytes, 1 = 2 KB |
| 4 | 1 = color, 0 = black-and-white |
| 3 | 1 = high intensity (normal & color ×4); in ×4 black-and-white this bit is the MSB of the 4-bit grey word |
| 2 | blue (×4: foreground blue) |
| 1 | green (×4: foreground green) |
| 0 | red (×4: foreground red) |

### IN $0E — sync status

Live timing flags for software that wants to synchronise to the display,
as on the original (bit meanings adapted to the progressive render, §12):

| Bit | Function |
|---|---|
| 7 | 1 during even cell rows, 0 during odd cell rows (top row = row 0) |
| 6 | end-of-frame: goes low for ≈3.8 ms once per frame, during vertical blank |
| 5..0 | read as 1 |

`IN $0F` is not implemented and reads `$FF` like any unclaimed port.

## 4. Where the display data lives

The display data occupies a **512-byte or 2 KB window of logical Z-80 memory**
starting at the base programmed to port `$0E`:

```
size = 512  if port $0F bit 5 = 0        size = 2048 if bit 5 = 1
window = [base .. base + size - 1]   (16-bit arithmetic; a window that runs
                                       off $FFFF wraps to $0000)
```

The window is tracked in the **logical** address space the CPU sees — the
MMU may map that window onto any physical page, and the same window in any
memory frame (and an access issued by the SSP through the bus mux) snoops
into the *same* frame buffer. The window contents in real memory still
read back normally — the Dazzler never responds to reads.

## 5. How the display gets on screen — write snooping

**Every Z-80 memory write to the window, while the Dazzler is enabled, is
captured into the Dazzler's internal buffer** (and, as always, also proceeds
to system memory). The display is driven from that buffer, not from the
memory. Consequences worth knowing:

* A program that draws by writing to the window — the way all classic
  Dazzler software does (Kaleidoscope, Life, Dazzlewriter, Dazzlemation) —
  behaves exactly as on the original hardware.
* Bytes that were **already in memory before the Dazzler was enabled**
  never reach the screen: nothing wrote them while the snoop was armed. A
  `.BIN` static image dropped from the OSD menu, or memory pre-loaded by
  any other means, will show as black until a program writes it once.
  That is the price of not slowing the CPU down (see §12).
* Because writes are captured live, there is no "15 % slow-down" and no
  contention with the CPU or the SDRAM controller at all.
* Changing base, size or resolution via the ports while enabled takes
  effect immediately; already-captured bytes are kept in the buffer by
  window offset.

## 6. Element coding — normal resolution

Each picture element (cell) is one 4-bit **nybble**; two cells per byte.
Nybble bits, per the manual (p. 3–4):

```
bit 3 : intensity      (1 = high)
bit 2 : blue
bit 1 : green
bit 0 : red
```

In black-and-white mode the four bits are instead a **16-level grey** value
(0 = black … 15 = white).

Within a byte, the manual's diagram (p. 3, LSB shown leftmost) reads:

```
      +---------------+---------------+
byte: |  D7 D6 D5 D4 |  D3 D2 D1 D0|     low nybble  = "one picture element"
      +---------------+---------------+     high nybble = "adjacent element"
              right         left          -> low nybble is the LEFT cell
```

So to light the left-hand cell of a pair, write its color to the **low** nybble.

## 7. Element coding — resolution ×4

Single bit per cell; 1 bit on = element lit in the single foreground color
from port `$0F` D3–D0, 0 = background (black). The eight cells covered by
one byte are **not** a line of eight — the manual (p. 4) defines a 4-wide ×
2-tall patch:

```
        +------+------+------+------+
        |  D0  |  D1  |  D4  |  D5 |   top    row
        +------+------+------+------+
        |  D2  |  D3  |  D6  |  D7 |   bottom row
        +------+------+------+------+
   cell(x, y) = byte(col/4, row/2) + bit table above
```

In ×4 **black-and-white** mode, the nibble is not just on/off: bits D3–D0
of port `$0F` form a base color/intensity, and D3 doubles as the MSB of a
4-bit intensity word (manual note, p. 2); see §10 for the implemented
mapping.

## 8. Quadrant layout (2 KB displays)

A 2 KB display is four 512-byte quadrants (manual p. 4). Byte offset
`off = addr − base`:

```
      +-------------------+-------------------+
      |  off      0..511  |  off   512..1023|     TL = quadrant 0
      |        (top-left) |      (top-right)|     TR = quadrant 1
      +-------------------+-------------------+     BL = quadrant 2
      |  off   1024..1535 |  off   1536..2047|    BR = quadrant 3
      |      (bottom-left)| (bottom-right)  |
      +-------------------+-------------------+
```

* Scan inside a quadrant is a plain raster: left→right, top→bottom, 16
  bytes per row-pair. (The zig-zag arrows in the manual's memory map are
  flyback strokes, not a serpentine scan — confirmed against two
  independent secondary accounts.)
* **Quadrant 0 alone fills the whole screen** when the buffer size is
  512 bytes, with the cells twice as large (this is how 32×32 and 64×64
  modes display).
* Byte 0 = **top-left** of its quadrant (BMP files therefore load
  "upside-down" relative to the display — same quirk the original had).

## 9. Modes at a glance

| $0F.D6 | $0F.D5 | buffer | cells per side | cells per byte | quadrant split |
|---|---|---|---|---|---|
| 0 | 0 | 512 B | 32 | 2 (nybbles) | no — single page fills screen |
| 0 | 1 | 2 KB | 64 | 2 (nybbles) | 4 × 32×32 |
| 1 | 0 | 512 B | 64 | 8 (4×2 patch) | no — single page fills screen |
| 1 | 1 | 2 KB | 128 | 8 (4×2 patch) | 4 × 64×64 |

## 10. Colors

The core renders 8 bits per gun (§11), so:

* **RGBI nibble** (normal color mode, and ×4 foreground):
  `intensity/B/G/R` → per gun: off = `$00`, low = `$55`, high = `$FF` —
  the same eight shades × two intensities the video terminal already uses.

  | nibble | color | nibble | color |
  |---|---|---|---|
  | 0 | black | 8 | grey ~33 % |
  | 1 | dark red | 9 | bright red |
  | 2 | dark green | A | bright green |
  | 3 | dark yellow | B | bright yellow |
  | 4 | dark blue | C | bright blue |
  | 5 | dark magenta | D | bright magenta |
  | 6 | dark cyan | E | bright cyan |
  | 7 | dark white | F | white |

* **16-level grey** (B&W modes): grey value `g` → all three guns = `g × 17`
  (`$00, $11, $22 … $FF`) — true 16 levels, made possible by the 8-bit
  output path.
* **×4 color**: foreground = RGBI from `$0F`.D3–D0 (intensity, B, G, R),
  background black. Full-color imagery in ×4 is done, as originally, by
  interleaving frames with different colors chosen via port `$0F`.

## 11. What you see on the monitor

The Dazzler page uses the terminal's raster: 960×540 pixels, 16:9, ~59.97 Hz.
The display box is a fixed **512×512 pixels** in the middle of it (x 224…735,
y 24…535 below the title line, or y 14…525 with the OSD's **Title Line** off), so all four modes share one square frame and cells are **square**
on-screen:

| cells per side | cell size (screen px) |
|---|---|
| 128 | 4 × 4 |
| 64 | 8 × 8 |
| 32 | 16 × 16 |

## 12. Deviations from the original board

| # | Original hardware | MrZ80 implementation |
|---|---|---|
| 1 | DMA with HOLD/HLDA, ~15 % CPU slow-down, 1 MB/s | Pure write-snoop; zero CPU cost, zero contention |
| 2 | Display source = live RAM contents | Display source = write-captured buffer; **content existing before enable is not shown** (no priming). Reads always serve RAM, never the Dazzler |
| 3 | NTSC composite video with 3.58 MHz subcarrier, imperfect interlace, ~68 %×77 % of active scan | Digital RGB, progressive, 512×512 box centred (≈53 %×95 % of the frame) |
| 4 | "Clear" front-panel switch disables the Dazzler | OSD **Reset** clears it; OSD **Enter SSP Monitor** takes the screen back without a reset |
| 5 | Two boards, genlock between them | N/A — single internal render |
| 6 | `IN $0E`.D7 = TV line parity, D6 = ~4 ms EOF pulse | D7 = cell-row parity, D6 = low between the last line of the display box and its first (155 lines, 3.875 ms) — same software use (frame/field hooks), progressive semantics |
| 7 | Port decode ≈6-bit, ports repeat through the S-100 map | Full 8-bit decode: only `$0E` / `$0F` respond |

## 13. Quick-start (Z-80, um80 syntax)

```asm
        MVI  A,81H          ; enable + display base $0200
        OUT  0EH
        MVI  A,30H          ; normal resolution, 2K buffer, color
        OUT  0FH
; ... draw by writing nybbles to $0200..$09FF ...
        MVI  A,00H          ; disable -> terminal page returns
        OUT  0EH
```

A 64×64 color display needs 2 KB starting on a 512-byte boundary; the
first byte lands top-left, the next fifteen fill the rest of that row of 32
cells, and so on. Counting from the start of the window, bytes `$200`–`$3FF` are the top-right
quadrant, `$400`–`$5FF` the bottom-left, `$600`–`$7FF` the bottom-right
(see §8).

## Sources and further reading

* Cromemco, *TV DAZZLER Instruction Manual*, Rev. C, 1976:
  [`cromemco_dazzler_manual_text.pdf`](cromemco_dazzler_manual_text.pdf).
* [`DAZZLER_DESIGN.md`](DAZZLER_DESIGN.md) — how the peripheral is built (§14
  onwards), for people working on the core.
