# Tektronix 4010/4014 graphics on the video terminal: design

Status: **implemented, M1 to M6, and confirmed on the board** (§7): the switch, text and lines; glow, aging,
Original speed, the flash and the cursor; graphic input with the crosshair; write-through and defocused
strokes; the demo program `TEKDEMO.COM`.
Figures marked *(est.)* are estimates; §9 says what was checked and how.

The video terminal at `$80`/`$81` gets a second face: a Tektronix 4014 storage-tube terminal,
which draws lines on a 1024×780 grid. An escape sequence switches between the two. New strokes
are bright and settle to a dimmer, lasting image, and erasing the screen makes it flash.

## 1. Summary

- **The picture is in the board's DDR3.** The MiSTer framework gives the core a 64-bit port to
  it, which the core does not use today. `sys/` is not changed.
- **The VT220 screen is untouched,** scrollback included. It comes back as it was.
- **One byte per dot** says when the dot was struck. Its brightness follows from its age, so
  every dot fades on its own.
- The picture is shown at two thirds of its size, 694×520 pixels, in the raster the terminal has
  now. It fits exactly under the title line.
- **About 1,750 ALMs and 8 block RAMs** *(est.)*, of 12,279 and 40 free.
- **The one assumption that could have sunk it** was how long the DDR3 port makes the display wait.
  On the board the longest wait in an hour was 1.9 µs; the display stands 14 µs on every read.

### 1.1 Requirements

| # | Requirement |
|---|---|
| K1 | A host enters and leaves the mode with the sequences of the VT240/VT330 and of xterm. |
| K2 | The VT220 screen, its cursor, modes and scrollback are the same after leaving as before entering. |
| K3 | Software for the 4010, and for the 4014 with the Enhanced Graphics Module, draws correctly, but for the points in §3.8. |
| K4 | New strokes are bright and fade to the stored brightness; an erase flashes, as the tube does or as an explosion. |
| K5 | The 4014 must not need any block RAM of the text terminal. Both have their memory in DDR3 and share one port (§5.3, [`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md)). |
| K6 | A program that never uses the mode sees no change, and the 4014 then makes no DDR3 accesses. |
| K7 | If the DDR3 does not answer, the Z-80 is not held up and a machine reset brings the text back. |
| K8 | `sys/` is not modified. |

### 1.2 Not included

- Hard copy, the 4015's APL characters, the 4100 series (color, segments, filled areas).
- 4096×3120 resolution. The 12-bit addresses are accepted and rounded to the 1024×780 grid.
- The SSP monitor's screen. It ignores the sequence, as it ignores every size and page request.
- Dimming after 90 seconds without data ("Hold") and moving the home position at each erase.
  Both protected the tube.

## 2. For the user

### 2.1 Entering and leaving

| Sequence | Effect |
|---|---|
| `CSI ? 38 h` | the bytes that follow go to the 4014, in Alpha mode, and its picture is shown |
| `CSI ? 38 l` | back to the VT220 (DEC) |
| `ESC ETX` (`1B 03`) | the same (xterm) |

- **Entering does not erase.** A real 4014 keeps its picture, and so does xterm. DEC's terminals
  erase. Programs send `ESC FF` when they want an empty screen; gnuplot does so in all its
  variants.
- Position, character size, line type and address registers are also kept from the last visit.
- `ESC c` does not leave the mode: on a 4014 it selects short dashes.
- A machine reset returns to the VT220, erases the picture and resets the 4014.

### 2.2 Which picture is shown

Entering shows the 4014, leaving shows the text. That alone would not do: gnuplot's `xterm`
terminal leaves the mode as soon as the plot is drawn, because with xterm the plot has a window
of its own. Here it would be gone before anyone saw it. So a key shows the other one:

| Key | Effect |
|---|---|
| Shift-Home | shows the other picture, text or 4014. Where the bytes go does not change |
| Shift-Page Down, while the 4014 is shown | the 4014's PAGE key: erases, homes, returns to Alpha mode |

- Both are handled in the terminal and not sent to the host. While the SSP monitor has the screen,
  they go there like all keys.
- Shift-Home is taken from the host only once the 4014 has been used since the last reset.
  Until then it is sent as now (`CSI 1 ; 2 H`).
- Order on the screen: SSP monitor, bitmap or TMS9918A, Dazzler, then the terminal with one of
  its two pictures.
- The title line says `Tektronix 4014`. Programs cannot change that.

### 2.3 OSD, page Terminal

| Item | Values (first = default) | Status bit |
|---|---|---|
| Tektronix Speed | Original, Full | 36 |
| Erase Flash | Tube, Explosion, Off | 38–37 |

Both act at once; a flash that has begun goes on as it is.

**Original** keeps the 4014's pace, §3.7. It is the default because it is what makes the picture
look right: at full speed a whole plot is struck within a few frames, and everything glows at
once. It is not slow: 2,000 strokes of 1 inch take 0.4 s.

**Erase Flash** Tube is what a 4014 does, and Explosion is for fun (§4.4). Off clears the picture at
once, without light; at Original speed the erase still takes its second. Some people cannot tolerate
flashes, so there are never more than two a second, whatever a program sends (§4.4).

## 3. The 4014

From the user manual (§11). Coordinates are 12 bits, 0–4095, as with the Enhanced Graphics
Module; (0, 0) is at the bottom left. One **dot** is 4 units. Bit 7 of every byte is ignored.

### 3.1 Control characters

| Code | Alpha mode | Graph and the plot modes |
|---|---|---|
| BEL | bell | bell; after GS and before the first address, the first vector is drawn, not dark |
| BS, HT | one space left, as far as the left edge; one space right, like a space character | ignored |
| LF, VT | one line down; up, as far as the top line | ignored |
| CR | to the margin | Alpha mode; to the margin if a vector was executed |
| FS, GS, RS | Point Plot, Graph, Incremental Plot | the same |
| US | ends Bypass | Alpha mode, at the present position |
| ESC | §3.2 | the same |
| others, DEL | ignored | ignored, but DEL is a Low Y byte |

- The terminal's own bell is used.
- In Bypass BS, HT and VT do nothing.
- `FF` alone does nothing.

### 3.2 Escape sequences

| After ESC | Effect |
|---|---|
| ENQ | status and position (§3.6) |
| FF | erase: Alpha mode, home (0, 3071), left margin; ends Bypass and GIN. Size and line type stay |
| SUB | GIN mode: shows the crosshair (§3.6); Alpha mode |
| CAN | Bypass: characters are not shown until BEL, LF, CR, US, `ESC FF`, `ESC ETB` or a vector |
| FS | Special Point Plot |
| `8` `9` `:` `;` | character size (§3.4) |
| `` ` `` to `w` | beam and line type (§3.5) |
| `?` | the same as DEL, a Low Y byte |
| ETX | leaves the mode |
| `[` … | read up to the final byte. `CSI ? 38 l` leaves the mode; anything else is discarded. A control character other than NUL ends it, and has its own effect |
| `]` … | read up to BEL or ST and discarded. Any other control character but NUL ends it, too, and has its own effect: a lost BEL must not swallow the plot |
| NUL, LF, CR, DEL, ESC | the ESC stays in force |
| ETB, SO, SI, others | ignored |

### 3.3 Addresses

| Byte | Bits 6:5 | Bits 4:0 |
|---|---|---|
| High Y | `01` | Y 11:7 |
| Extra | `11` | not used, Y 1:0, X 1:0 |
| Low Y | `11` | Y 6:2 |
| High X | `01` | X 11:7 |
| Low X | `10` | X 6:2; executes the address |

- A byte with `01` is High X if a Low Y came before it in the same address, otherwise High Y.
- Of two bytes with `11` in a row, the first was the Extra byte.
- Control characters and escape sequences between the bytes of an address do not disturb it.
- The two lowest bits are kept in the position, but a dot is drawn at the coordinates divided by 4
  and rounded down, so that 3119, the highest Y of a 4014, is still on the screen.
- Bytes that do not change need not be sent. They are remembered, in the other modes too, except
  that CR and `ESC FF` set the Extra byte to 0.
- **Graph:** the first address after GS moves the beam; each one after it draws a vector. The
  same address twice draws one dot.
- **Point Plot:** each address draws one dot.
- **Special Point Plot:** an intensity byte comes before each address. It is read and not used.
- **Incremental Plot:** `P` puts the pen down, space lifts it; `D E A I H J B F` move one unit
  N, NE, E, SE, S, SW, W, NW. With the pen down each move draws the dot it ends at.

### 3.4 Characters

| Sequence | Characters × lines | Space | Line feed | Font |
|---|---|---|---|---|
| `ESC 8` | 74 × 35 | 56 | 88 | 10×20 |
| `ESC 9` | 81 × 38 | 51 | 82 | 10×20 |
| `ESC :` | 121 × 58 | 34 | 53 | 7×14 |
| `ESC ;` | 133 × 64 | 31 | 48 | 7×14 |

- Spacing is in units, a quarter of a dot, and the position keeps the fractions.
- The fonts are the terminal's own public-domain ones. A glyph's left end and baseline are at the
  position; only its dots are drawn, so characters overstrike.
- **Right edge:** a character may start up to dot 1023. When there is no room for one more, the
  position goes at once to the margin of the next line. Rows are 1,040 dots long in memory and on the screen, so that the last character of
  a full line is visible, as on the original and on the VT330.
- **Bottom:** a line feed below the last line goes to the top line and changes the margin, from
  the left edge to the middle (2048) or back. The position moves sideways by as much. The page is
  not erased.
- **Cursor:** a block of the size of a capital letter, 8×13 or 6×10 dots, at the position. It is
  shown in Alpha mode while the 4014 gets the host's bytes, but not during an erase, and is on
  and off for 32 frames each. It is not stored.

### 3.5 Beam and line type

| Beam \ line | solid | dotted | dot-dashed | short dashes | long dashes |
|---|---|---|---|---|---|
| normal | `` ` `` | `a` | `b` | `c` | `d` |
| defocused | `h` | `i` | `j` | `k` | `l` |
| write-through | `p` | `q` | `r` | `s` | `t` |

- `e f g`, `m n o` and `u v w` are solid lines with that row's beam.
- The beam is for vectors, characters and the points of the plot modes alike.
- **Defocused:** each dot becomes 2×2 dots, with the ones to the right of it and above. The manual says
  "for large characters or fat vectors".
- **Write-through:** the stroke glows and is gone; what is stored under it stays (§4.2). For a steady
  picture a program draws it again 30 times a second, as on the original.
- A pattern starts with its longest dash at the beginning of every vector.
- Patterns in dots, on-off *(proposed; the manual only shows pictures)*: dotted 1-3, dot-dashed
  8-3-1-3, short 4-4, long 12-6.

### 3.6 Graphic input and status

**GIN mode** (`ESC SUB`) shows a crosshair over the whole picture, one dot wide, and sets Bypass and
Alpha mode.

| Input | Effect |
|---|---|
| Cursor keys, also those of the keypad without Num Lock | move the crosshair 1 dot, with Shift 10 |
| Mouse | moves it 1 dot for each count |
| Mouse buttons left, middle, right | the same as the keys `l`, `m`, `r` |
| Any other key that sends one byte | sends the reply and ends GIN mode. Enter sends CR alone |
| Keys that send more than one byte, or with Alt | nothing |
| Shift-Home, Shift-Page Down | as always (§2.2). PAGE ends GIN mode |

| Reply | Bytes |
|---|---|
| to a key in GIN mode | the key, High X, Low X, High Y, Low Y, CR |
| to `ESC ENQ` in GIN mode | High X, Low X, High Y, Low Y, CR; ends GIN mode |
| to `ESC ENQ` otherwise | status, High X, Low X, High Y, Low Y, CR; sets Bypass |

- The crosshair stops at the edges, 0 to 1023 and 0 to 779. It stays where it was for the next time,
  and is in the middle, (512, 390), after a reset.
- After a reply the terminal is in Alpha mode, and Bypass is still on, so that an echo of the reply is
  not shown. The CR at its end switches it off.
- **From the host,** CR and `ESC FF` end GIN mode without a reply, and so does leaving the 4014. GS, FS,
  RS and `ESC FS` do nothing in GIN mode, and Bypass cannot be ended. Everything else has its usual
  effect.
- **While the 4014 is not on the screen** (Shift-Home, another page), keys are sent as usual, and the
  mouse does nothing. GIN mode goes on.
- Each of the four address bytes is `$20` plus five bits, in 10-bit coordinates.
- Status: `$35` in Alpha mode, `$39` in Graph and the plot modes; plus 2 while the margin is in
  the middle. It says that there is no hard copy unit and no auxiliary device.
- A reply enters the receive buffer whole or not at all, like every other (`TERMINAL_DESIGN.md` §4). If
  there is no room for the reply to a key, the key is lost and GIN mode goes on.
- Outside GIN mode the keyboard works as on the VT220.

### 3.7 Speed

| | Original | Full |
|---|---|---|
| Vector | 12 µs + 2.5 µs for each step of one dot | up to one dot per clock (20 ns) |
| Character | 1 ms; write-through 0.25 ms | about 4 µs *(est.)* |
| Erase | 1 s, 60 frames | 3.3 ms, 4.4 at the worst (measured, §7.2) |

- The figures for Original are the manual's. It gives 2.5 ms for 14 inches, which is what comes
  out here. Diagonal lines are up to 30 % faster than on the 4014, because the steps are counted
  and not the length.
- The dots of a vector appear one by one at this pace. Spaces and control characters take no time.
- The erase before the first use after a reset is done at once, at both speeds.
- Changing to Full ends all waiting at once.
- While the 4014 is busy, bytes wait in the display buffer of 1,024 bytes. When it is full,
  status bit 1 of `$80` goes to 0 and the Z-80 waits as it does for the VT220. Nothing is lost.

### 3.8 Differences from a real 4014

| | Real | Here |
|---|---|---|
| Resolution | 4096×3120 addresses | rounded to 1024×780 dots |
| Special Point Plot | intensity varies the dot | all dots alike |
| LF in Graph mode | moves the beam a little | ignored |
| Page full | can hold the host | never |
| Home position | moves a little at each erase | fixed |
| Lines drawn over each other | blur in time | do not |

## 4. The picture

### 4.1 Memory

- 780 rows of 1,040 bytes, the top row first. Each row starts at a multiple of 2,048 bytes.
- 1.6 MB at `$30000000`–`$30185FFF`. Nothing else uses that range while this core runs: Linux is
  started with the first 511 MB, the scaler has `$20000000`–`$217FFFFF`, and the MiSTer program's
  own pictures end at `$237BAFFF`. Save states and files loaded straight into DDR3 go where a core's
  menu text says, and this core's names no such place.
- Other cores use the same range, so its contents are unknown when this core starts.
- Dot (x, y) is at `$30000000 + (779 − y) × 2048 + x`. Dots with y above 779 are dropped.

### 4.2 A dot

| Byte | Meaning |
|---|---|
| `00` | dark |
| `01` | stored, settled |
| `1sssssss` | stored, struck in frame `s` (mod 128) |
| `01ssssss` | write-through, struck in frame `s` (mod 64) |

- **Drawing needs no read.** All bytes that are written at one moment are the same, and the DDR3
  port has a write enable for each byte. Drawing over an old line makes it glow again, as on the
  tube.
- **Write-through** reads the 8-byte word first: a dark dot gets a write-through byte, and a
  stored dot a new stored one, which glows and stays. A normal stroke over a write-through dot stores it.
- **Aging.** The frame numbers repeat, so an old dot would light up again. In each vertical
  blanking 26 rows are read, and in them stored bytes of 64 frames or more become `01`, and
  write-through bytes of 32 or more become `00`. All rows are done in 30 frames. The oldest byte
  ever left is 93 frames old of 128, or 61 of 64 (§9).
- A row is aged in parts of 32 words, and only words with a change are written.
- **One writer at a time:** erasing, aging one part, one word that is written through, or drawing. So
  nothing can be lost or come back between a read and its write. The display only reads.
- Aging and words that are written through take turns, so neither can hold up the other.

### 4.3 Brightness

For a stored dot of age *a* frames, `rest + (peak − rest) × e^(−a/8)`: half of the glow is gone
after 0.09 s and all of it after half a second. A write-through dot is at `peak` for 3 frames, so that
a program that redraws it 30 times a second gets a steady image, and then fades quickly, with
`peak × e^(−(a−2)/2)`. The cursor makes a dark dot 24, and the crosshair every dot below it 44;
brighter ones stay as they are. The values, of 63: `peak` 63, `rest` 35.

**From 3 dots to 2 pixels,** across and down: pixels 0 and 1 are `(2a + b)/3` and `(b + 2c)/3`.
So each pixel adds four dots, weighted 4, 2, 2 and 1. The sum goes through a table to the color: a
faint green for the dark tube, green for stored lines, almost white for fresh ones. The table
includes a gain of 1.5, so that a line one dot wide reaches full brightness; without it such lines
look weak. Full brightness is reached at a sum of 378, so 512 entries are enough and higher sums
use the last one.

**Place:** x 133–826; y 20–539 with the title line, 10–529 without. The rest is black.

The crosshair and the cursor are added as dots before the filter.

### 4.4 The flash

Both kinds are a brightness added after the filter, before the table of colors. Neither writes to
the DDR3. A flash begins with the frame after the erase was asked for, and that is frame 0. The
figures are in the units of the sum of §4.3: 210 is a stored line, 378 is full brightness.

**Tube:** the whole picture goes up to full green, 120 in frame 0 and 240 in frame 1. That is held up to
frame 7. Then a light *v* becomes *v* − ⌊*v*/8⌋ − 1 with each frame, and is gone after 0.6 s.

**Explosion:** a ring, almost white, spreads from the middle of the picture. It is fast at first, and
passes the corners after 21 frames (0.35 s).

- Outside the ring the old picture is still there; inside it is gone.
- **The ring** has a radius of 16 pixels in frame 0. It grows by 30, 29, 28 and so on, and from
  frame 16 on by 14 pixels in each frame. *r* pixels inside it the light is `390 e^(−i/16) − 12`
  with *i* = *r*/2.
- **A second ring,** half as bright, follows 9 frames later.
- **Glow:** inside the first ring there is an even light as well. It begins with 300 and fades like the
  tube's, so the first frames show a ball of light rather than a ring.
- **Sparks:** one place in 128, 2×2 pixels large. In them *i* is *r*/16 + *frame*/4, so that they fade
  slowly. They come from a shift register, and are the same ones every time.
- All light is gone after 56 frames, 0.93 s.
- **The distance from the middle** decides the brightness of a pixel. From one pixel to the next it
  changes by 1 at the most, so it is kept up to date with additions and comparisons, without a
  multiplication or a root.

**When the memory is erased**

| | Original speed | Full speed |
|---|---|---|
| Tube | in frame 2, under full light | at once |
| Explosion | in frame 24, when the ring has passed the corners | at once: the picture is gone and only the light is shown |
| Off | at once | at once |

- At Original speed it is also erased at once if the terminal is reset, if the 4014 is left, or if
  another page or the text is shown. The light ends then, and does not come back.
- At Full speed the program does not wait, and drawing goes on under the fading light.

A new flash begins only if the last one began at least 30 frames, 0.5 s, before it. Otherwise the
picture is just erased. Accessibility rules (WCAG 2.3.1) allow three flashes a second.

## 5. Hardware

```
              ┌─► vt_core ─► cells ──────────────────────────► vt_display ─► picture
 $81 ─► switch                                                     ▲
              └─► tek_parse ─► tek_draw ─► tek_mem ─► tek_show ────┘
                    ▲    │                   ▲ │
      keys, mouse ──┘    │                   │ ▼
                         └─► replies,        DDR3
                             through vt_core
```

Everything is in the 50 MHz `clk_sys` domain. `DDRAM_CLK` is `clk_sys` too; the change of clock is
inside the ARM side's hard memory controller.

### 5.1 New: `Components/DDR3/` and `Components/TEK4014/`

| File | Purpose |
|---|---|
| `ddr3_port.vhd` (in `DDR3/`) | the port, shared by readers and writers in a fixed order; the rules of §5.3 |
| `tek4014.vhd` | the parts, wired up; which picture is shown; local keys |
| `tek_parse.vhd` | bytes to operations: modes, addresses, replies, GIN mode |
| `tek_gin.vhd` | the crosshair's place, moved by cursor keys and mouse; mouse buttons |
| `tek_draw.vhd` | vectors, line types, characters, 2×2 dots, pacing; gathers dots into 8-byte words |
| `tek_mem.vhd` | erase, aging and drawing in the picture's memory: a reader and a writer of `ddr3_port` |
| `tek_flash.vhd` | the course of an erase: its time, when the memory is erased, and the light of each pixel |
| `tek_show.vhd` | row buffer (the first reader of `ddr3_port`), brightness, filter, color, crosshair, cursor |
| `tek_font_pkg.vhd` | 94 glyphs in both sizes, made by `tools/vt_font.py` from the fonts it has |

`tek4014` is instantiated in `MrZ80.sv`, beside `vt_display`, and not in `MicrocomputerZ80CPM.vhd`.
The new ports of the latter have default values, so the benches that build the whole computer
need no new file.

### 5.2 Changes to existing files

| File | Change |
|---|---|
| `Components/VT220/vt_core.vhd` | mode 38 gives a pulse `tek_enter`, if the input `tek_ok` is 1; an input for finished replies, which uses the path of its own; Shift-Home and Shift-Page Down give pulses instead of bytes; in GIN mode cursor keys do, too, and other keys and the mouse buttons are sent with the crosshair's place |
| `MicrocomputerZ80CPM.vhd` and its copy in `sim/` | the switch: while the mode is on, bytes go out to `tek4014` and `vt_core` sees none |
| `Components/VT220/vt_display.vhd` | the 4014's picture as another source, in the terminal's place |
| `Components/VT220/vt_title.vhd` | a page name |
| `MrZ80.sv` | instance, DDR3 port in place of the zeros, `ps2_mouse` from `hps_io`, two OSD items |
| `MrZ80.qsf` | the new files |

`vt_core` takes no byte while it carries out a sequence, so the switch has changed over before the
byte after `CSI ? 38 h` is taken. No program needs a pause.

### 5.3 The DDR3 port

The port leads straight to the memory controller on the ARM side: 64 bits wide, clocked by the
core, with only the framework's `f2sdram_safe_terminator` in between. That module finishes a transfer
when the core is unloaded in the middle of one, because a transfer that is broken off blocks the
port. The scaler has a port of its own.

| # | Rule | From |
|---|---|---|
| P1 | A command is accepted in a clock in which `BUSY` is low. Until then it stays unchanged. | wiki |
| P2 | One read at a time. The next one follows after the last word of the one before. | wiki |
| P3 | A read is for 130 words, a whole row. M1 has shown that this works. | see below |
| P4 | Every write is a single word. | terminator |
| P5 | While the framework's `RESET` is on, no command is started and data that arrives is discarded. | terminator |
| P6 | A machine reset (OSD, user button, SSP monitor) does not reset `ddr3_port`, which finishes its read. | terminator |

- **P3:** the wiki asks for powers of two up to 128. The N64 core reads 176 and 255 words at once
  through this port, so the limit is not a hard one.
- **P4:** the terminator counts the clocks in which `BUSY` is low, not the words. If `WE` pauses
  in a longer burst its count is wrong, and it can leave the port blocked. Single words cannot be
  broken off. The framework's screen rotation writes this way too.
- **P5:** the terminator lets no new command through during `RESET`, but `BUSY` still looks normal.
  A read started then would never be answered.
- **P6:** the terminator does not see a machine reset. If `ddr3_port` were reset by it, the
  words still on their way would be taken for the answer to its next read.

Order of service: 1. rows of text; 2. rows of the 4014; 3. reads for aging and for write-through;
4. writes of text; 5. writes of the 4014: erase, aging or drawing.

| Traffic | MB/s |
|---|---|
| Rows for the display | 48.6 on average, 62 while they are shown |
| Aging | 1.6 read, less written |
| Drawing at Full speed | what the port gives: 245 beside the rows, 184 at the worst (§7.2) |
| The port's peak | 400 |

- The 4014 makes no traffic before the mode is first used after a reset (K6). The erase that a reset
  calls for is therefore done then, without a flash. While another page is shown, only aging and
  drawing go on.
- **No answer for 100 ms:** `tek4014` starts nothing more on the port and shows the text again until
  a reset (K7). It goes on taking bytes, and understands them, but draws nothing. The command that waits stays on the port. After the reset the mode is
  available again only once that command has been answered.

### 5.4 Rows for the display

A raster line needs two rows; two raster lines need three. A row is 130 words.

- The buffer has 4 rows: 512 words in 4 M10K, and the last 2 words of each row in logic memory.
- One 64-bit read port is enough: the filter uses 3 dots per clock at the most.
- A row is read as soon as the one it replaces has been shown. The first ones are read from
  raster line 650.
- **How long the DDR3 may take** to begin its answer:

  | Reads per row | Every read | Every read, with writing taking half as much time again | One single wait |
  |---|---|---|---|
  | one, of 130 words | 14.0 µs | 8.5 µs | 32 µs |
  | two, of 128 and 2 | 6.9 µs | 4.2 µs | 31 µs |

  With 8 rows, for 4 M10K more, the single wait may be 104 or 102 µs. The other limits stay.
- **What to expect:** MiSTer Bootcamp gives 0.1 to 0.2 µs, 0.5 µs and more when Linux is busy, and
  less than 100 MB/s at the worst. It does not say how that was measured. At 100 MB/s a row takes
  10.4 of the 16.7 µs there are, so the rate could matter more than the wait. The N64 core
  gets its picture lines through the same port, and reports an error after 33 µs without a word.
- **Measured** (§7.2): the longest wait was 1.9 µs, and the longest row 5.3 µs from its request to
  its last word, with the port writing all the time and Linux reading memory on both processors.
  So a row is one read, and the buffer keeps its 4 rows.
- **Write-through** puts a read of one word before every write, so the display may have to wait for one
  more answer. In simulation no row is late if every read takes 9 µs to begin; with 12 µs rows are late.
- A row that comes too late leaves the old contents of its place on the screen, and is counted.

### 5.5 Drawing

- Bresenham's algorithm between the rounded end points, one dot per clock.
- Dot *i* of a vector with *n* steps along its longer axis and *m* along the other is
  `floor((floor(n / 2) + i m) / n)` away from the start along the other one.
- A defocused dot is put down in four clocks, one for each of its dots.
- Dots in the same 8-byte word become one write: 51 for a level line of 401 dots, 401 for an
  upright one. A word takes two clocks at least, so an upright line gets half a dot per clock.
- The fastest Z-80 program sends a byte every 6 µs, 300 clocks. If its vectors are long enough to
  take more, the display buffer fills and the program waits.

### 5.6 Cost *(est.)*

| | ALMs | M10K |
|---|---|---|
| `tek_parse` | 350 | 0 |
| `tek_draw` with its font | 400 | 3 |
| `ddr3_port`, `tek_mem` | 250 | 0 |
| `tek_show`, 150 of it for the explosion | 650 | 5 |
| Changes to existing files | 100 | 0 |
| **Total** | **1,750** | **8** |
| Used now (2026-12-30) | 29,631 of 41,910 | 513 of 553 |
| With it | 31,380 (75 %) | 521 (94 %) |

**Measured in the build of M1** (2026-12-31): `ddr3_port` 86 ALMs; `tek_show` without aging, cursor,
crosshair and flash 298 ALMs and 5 M10K. The core with the whole test page has 30,976 ALMs and 524
M10K, 6 of them for the font of its figures.

**Measured in the build of M2** (2026-12-31): `tek4014` 873 ALMs, 8 M10K and one DSP block:
`tek_parse` 289 ALMs, `tek_draw` 230 with the font's 3 M10K, `tek_show` 283 with 5 M10K, `ddr3_port`
55, `tek_mem` 14. The whole core has 30,657 ALMs and 521 M10K, 94 %.

**Measured in the build of M3** (2026-12-31): `tek4014` 1,462 ALMs, 8 M10K and one DSP block:
`tek_parse` 295 ALMs, `tek_draw` 260, `tek_show` 462, `tek_flash` 279, `ddr3_port` 87, `tek_mem` 73.
The whole core has 31,122 ALMs, 74 %, and 521 M10K.

**Conflict:** doubling the SSP's RAM to 128 KB (`SSP_STATUS.md`, "More RAM later") takes 32 M10K.
Both together would use all 553, which is not a build to count on. In practice it is one or the
other, unless blocks are freed elsewhere. The nine blocks of `vt_keys` mentioned there are no longer
to be had: its tables take one block in the build of 2026-12-30.

### 5.7 The terminal's text

It has moved here since, with 458 lines of scrollback: [`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md). This is what
was considered before:

- `ddr3_port` serves any number of readers and writers in a fixed order. The text would be one more
  of each.
- `$30200000`–`$30FFFFFF`, 14 MB, was kept free for it; the text takes the first of them. 14 MB are 7,168 lines at 2,048 bytes a line,
  with 8 bytes for a cell of 40 bits and 132 columns.
- **Load:** a line of text is read once for its 20 raster lines, so 132 words in 500 µs, about
  2 MB/s. The picture of the 4014 needs 62, and M1 has shown that there is room for it, so reading
  text is safe too.
- **What M1 does not answer:** `vt_core` changes cells at once, and scrolls by moving a pointer. In
  DDR3 each change would have to wait for the port. That needs a design of its own:
  [`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md).

## 6. Why it is done this way

| Alternative | Why not |
|---|---|
| The scrollback's memory | 153,600 bits at 80 columns and 42,240 at 132. A 1024×780 picture needs 798,720 at one bit per dot, and 355,160 when reduced to 683×520 |
| Free block RAM | 35 of the 40 free blocks for the reduced picture, with nothing left for the fade. Giving up the scrollback for good frees only about 4 blocks, because the two pages of 132 columns need the rest |
| The on-chip RAM of the bitmap page | It is the Z-80's memory. A terminal must not write into it |
| SDRAM | Too slow. The controller has a second read port that is not used, but a read takes 8 clocks for 4 bytes: 50 MB/s at 100 MHz if the Z-80 and the SSP did nothing, and the display needs 62 while rows are shown |
| Letting the MiSTer scaler read the picture from DDR3 (`MISTER_FB`) | No title line; the crosshair and flash would have to be drawn into the picture; and it adds logic to the scaler, where the core's tightest timing is |
| A raster of its own, 1024×780 at 60 Hz | Possible at 50 MHz (1055×790 clocks and lines), and sharper. But the MiSTer sees a new video mode at each change, the title line goes, and the blanking is very short. It changes only `tek_show`, so it can be added later |
| A list of vectors, redrawn for every frame | Needs a picture memory all the same, and a full screen has thousands of vectors |

The VT330 showed 4014 graphics on 623×480 pixels. This design has 694×520, and shades between
them.

## 7. Milestones

Each one leaves a core that works and can stay as it is.

| # | Contents | Done when |
|---|---|---|
| **M1** | `ddr3_port`, and `tek_show` with its row buffer, filter and colors, but no aging. A test page, `tek_test`, that writes a picture once, or over and over as drawing at Full speed would, reads rows with one read or with two, and compares every word it reads. Its figures are on the screen: the longest wait for a read, how many reads waited 1, 2, 4 and 8 µs, late raster lines, wrong words, and the time to write the picture. The OSD item **DDR3 Test** turns it on, and is removed again with the page | full build with no negative slack; on the board, no late line and no wrong word in one hour at 1080p with constant writing, files being copied over the network and the OSD in use; the port still works after another core was loaded in the middle of it 20 times; the figures are recorded here, and one or two reads and 4 or 8 rows decided |
| **M2** | Switch, Alpha and Graph modes, sizes, line types, erase without flash, Shift-Home and Shift-Page Down, title, `ESC ENQ` and Bypass, the three plot modes. Full speed only, and strokes do not glow yet | the tests of §8 for these pass; gnuplot from a Linux host draws its demos; the text screen comes back unchanged |
| **M3** | The tube: glow, aging, Original speed, flash, cursor, the two OSD items | the aging tests pass; the owner has set `peak`, `rest`, the fade and both kinds of flash on the board, and the values are in §4 |
| **M4** | GIN mode, crosshair, cursor keys and mouse | the tests pass; a Z-80 program reads positions, in simulation and on the board (§7.5) |
| **M5** | Write-through and defocused strokes | the tests pass; `vttest`'s 4014 screens are right (§8); the owner has seen both on the board (§7.6) |
| **M6** | Demo program `TEKDEMO.COM` in user area 5 of the utilities disk, which also reads positions; documents | the owner has confirmed it on the board |

**M2 on the board:** the owner has confirmed it (2026-12-31). Which of the steps of §7.3 were done was not
noted.

**M3 on the board:** the owner has confirmed it (2026-12-31), with the start values of brightness and
flash.

**M4 on the board:** the owner has confirmed it with `tekgin.bin` (2026-12-31). The mouse's speed, 1 dot for
each count, and the crosshair's brightness stay as they are.

**M5 on the board:** the owner has confirmed it with `tekthru.bin` (2027-01-01).

**M6 on the board:** the owner has confirmed it with `TEKDEMO.COM` (2027-01-01).

**M1 has decided:** the port is fast enough, so the work can go on (§7.2). The test page is the only
throwaway work, and was removed when M2 began. It is in the git history, with the core of M1.

### 7.1 M1 on the board

The test core is `DDR3Test_MrZ80.rbf`. Its name must not begin with `MrZ80`: a launcher takes the
last file whose name begins that way. It needs no boot ROM. The page appears in place of the
picture when OSD **Terminal → DDR3 Test** is not **Off**. The figures start again at each change.

| Step | Setting | Note |
|---|---|---|
| 1 | **1 Read**, 1 minute | **Wrong words** above 0, or **No answer** 1: reads of 130 words do not work. Load the core again, or turn the MiSTer off, and go on with the two settings for 2 reads |
| 2 | **2 Reads**, 1 minute | for comparison |
| 3 | **1 Read+Write**, 1 hour | with files being copied to the MiSTer over the network, and the OSD opened now and then |
| 4 | **2 Reads+Write**, 10 minutes | the same |
| 5 | **1 Read+Write**, settings saved, then this core and the menu loaded in turn 20 times | the page must come up each time, without **No answer** |

Write down all figures of each step. Set the item to **Off** and save the settings at the end: the
normal core shares them.

| Result | Meaning |
|---|---|
| **Late raster lines** 0, **Longest row** below 16 µs | passed with 4 rows, whatever else happens |
| **Late raster lines** 0, **Longest row** 16 to 32 µs | passed, but with single long waits; 8 rows are worth their 4 M10K |
| **Late raster lines** above 0, few reads of 8 µs or more | single long waits: 8 rows or more |
| **Late raster lines** above 0, many reads of 8 µs or more | the port is too slow for this picture |
| **Writes in a second** | what is left for drawing. Erasing takes the time of a full write |

### 7.2 Results

**1 Read+Write**, 2026-12-31. For about 45 minutes of the hour Linux read a 64 MB file in memory over
and over on both of its processors. Files were copied to the MiSTer over the network as well.

| Figure | Measured | Limit |
|---|---|---|
| Seconds measured | 3,694 | an hour |
| Late raster lines, wrong words, words not asked for, no answer | 0 | 0 |
| Longest wait | 1.9 µs | 8.5 to 14 µs on every read, 32 µs once (§5.4) |
| Longest row | 5.3 µs | 16 µs for 4 rows |
| Reads that waited 1 µs or more | some, only under this load; none 2 µs or more | |
| Writes in a second | 30,691,562 words, 245 MB/s | |
| Longest full write | 4.4 ms for 101,400 words, 184 MB/s | |

- **Decided:** one read for a row, 4 rows in the buffer. The settings with two reads are only a
  fallback and need no measurement.
- **Writes in a second** is the last second only, and the load may have ended by then. **Longest full
  write** is the worst of the whole hour, so it is the figure to count on.
- **Not noted:** whether the OSD was used during the hour.
- **20 core loads** in the middle of the traffic (step 5): the page came up each time, and **No
  answer** was 0 each time. The owner read this from the screen; the other figures were not noted.

### 7.3 The board test of M2

1. OSD **Boot Rom Image**: `termlink.bin` (`testing/`). It connects the video terminal to the serial
   port; a Linux host logs in there.
2. On the host: `printf '\033[?38h'; gnuplot -e "set terminal tek40xx; plot sin(x)/x"; printf '\033[?38l'`.
   The plot appears under the title `Tektronix 4014`.
3. gnuplot's demos, with the same terminal. Late lines or wrong dots show as gaps or stray lines.
4. **Shift-Home** shows the text and the plot in turn. The text and what is scrolled back are as they
   were. **Shift-Page Down** erases the plot while it is shown.
5. `vttest`, menu *Non-VT100*, Tektronix screens.

### 7.4 The board test of M3

1. OSD **Terminal**: **Tektronix Speed** `Original`, **Erase Flash** `Tube`.
2. OSD **Boot Rom Image**: a program that draws, such as `tektest.bin` or `galactica.bin` (`testing/`), or
   `termlink.bin` with gnuplot (§7.3).
3. **Glow:** new strokes are bright and settle within half a second. Values: `PEAK`, `REST`, `GLOW` and
   the function `colors` in `tek_show.vhd`.
4. **Speed:** a plot grows in front of the eyes, and text comes at 1,000 characters a second.
5. **Flash:** **Shift-Page Down**, with both kinds, at both speeds. Values: the constants at the top of
   `tek_flash.vhd`.
6. **Cursor:** visible in Alpha mode, not in a plot.
7. **Aging:** a picture that is left alone for some minutes stays as it is. No dot lights up again.

The model in `sim/tek4014/tekmodel.py` has the same values, and must be changed with them.

### 7.5 The board test of M4

`tekgin.bin` (`testing/`) is a sketch pad, made for this test; `TEKDEMO.COM` has one like it. It is
loaded with OSD **Boot Rom Image**.

1. **Mouse:** the crosshair follows it in the right directions, stops at all four edges, and is neither too
   slow nor too fast.
2. **Buttons:** the left one draws a line from the last point, the middle one begins a new line, the right
   one erases.
3. **Cursor keys,** with and without Shift, held down as well.
4. **Enter** writes the position: 0 to 1023 and 0 to 779.
5. **Shift-Home** and back: the crosshair is still there.
6. The crosshair can be told from the lines of the drawing. Its brightness is `CROSS` in `tek_show.vhd`.

### 7.6 The board test of M5

`tekthru.bin` (`testing/`), loaded with OSD **Boot Rom Image**, draws a page that is stored, and a cube
that turns in front of it and is written through about 30 times a second.

1. **Defocused** lines and letters are bolder than the normal ones beside them.
2. **The cube** is bright and does not flicker. The grid behind it lights up where the cube has crossed it,
   and stays whole.
3. **Space** stops the program: the cube is gone within a quarter of a second, and the page stays. Space
   again goes on.
4. **S** stores the cube as it is. **R** draws the page again.
5. The same at both settings of **Tektronix Speed**, and with **Shift-Page Down** while the cube turns.

How long write-through lasts is `GONE` in `tek_show.vhd`.

### 7.7 The board test of M6

`TEKDEMO.COM` (`testing/tekdemo.asm`) is in user area 5 of the utilities disk. All it needs is function 6 of
the BDOS and the millisecond counter. It asks for the 4014 with `ESC ENQ` and ends with a message if nothing
answers, as at a serial console.

1. At the machine's own screen and keyboard, in user area 5: `TEKDEMO`. The menu appears.
2. Each of the four parts, and all in turn with the space bar.
3. **Sketch pad:** lines with the mouse; **Enter** writes the position.
4. **Esc** from the menu: CP/M's prompt is back, with the text that was there before. **Shift-Home** shows the
   last picture again.
5. At the serial console: the message that no 4014 answers, and the prompt.

**Version 1.1** has three more parts: a gallery of surfaces; pictures that are computed with the floating point unit; and the
`.TEK` files of the disk, which hold bytes for a 4014. The owner has confirmed it on the board under CP/M 2.2 (2027-01-01):

1. `5`: three pictures grow. A key switches to full speed while one is drawn; later it shows the next one.
2. `6`: a rose, the Lorenz attractor and two waves. The next time it is another rose.
3. `7`: all files, with their names at the bottom.
4. `TEKDEMO DRAGON` begins with that file, and its menu follows.

**Version 1.2** has the pictures of the battle computer in files, too (`BATTLE1.TEK` to `BATTLE3.TEK`), because 1.1 was too large for Z3PLUS, the
shell of the utilities disk. It is 35 KB instead of 50. To confirm on the board: `TEKDEMO` under Z3PLUS, and `4`.

| System | The BDOS begins at |
|---|---|
| NZCOM | `C106h` |
| Z3PLUS | `D306h` |
| CP/M 2.2, ZSDOS | `D806h` |
| ZPM3 | `EB06h` |
| CP/M 3 | `F006h` |

Of this, `TEKDEMO` leaves the upper 2 KB alone, where CP/M 2.2 has its command processor. To save memory, the paths of the pictures
are not stored as addresses but as distances, in one or two bytes for a short vector (`packed()` in `testing/tekpics.py`), and a picture that is
computed needs no memory. The program checks that there is enough.

From a file, `TEKDEMO` leaves out what would leave the 4014 or make it answer: `CSI` sequences, `ESC ETX`, `ESC ENQ`
and `ESC SUB`. It ignores an erase while the screen is empty, as each one takes a second.

**Documents:** `USER.md` §5, §6.4, §9.2; `HARDWARE.md`, "Tektronix 4014 graphics"; `TERMINAL_DESIGN.md` §1.2,
§6.6, §8, §10, §11, §16.2; `OVERVIEW.md`, `ARCHITECTURE.md`, `README.md`, `AGENTS.md`.

## 8. Tests

A lane, `make -C sim tek4014`, with parts of its own for each milestone. GHDL turns the VHDL into
Verilog and Verilator runs it, so that the framework's own `f2sdram_safe_terminator` can be in it.
It has two models:

- **`sim/tek4014/tekmodel.py`:** a 4014 in Python, written from §3 and not from the VHDL. From a
  stream of bytes it gives the dots in memory, the replies and the state, and from the dots the
  whole frame.
- **`sim/tek4014/ddr3.h`:** the memory controller behind the terminator. `BUSY` and the time to
  answer are random, up to limits the test sets. It stops the simulation if a rule of §5.3 is
  broken.

| Test | Checks | From |
|---|---|---|
| Memory | two readers and two writers at random, under random waits; the order of service; no rule broken; the framework's `RESET` at any moment, and correct reads after it; a memory that stops answering for a while | M1 |
| Late rows | none with waits up to the limits of §5.4; beyond them they are counted, and the picture recovers in the next frame | M1 |
| Streams | every row of the tables in §3; all shortened addresses; vectors in all octants, off the top, of length 0; page overflow and margins; the last character of a line. Memory equals the model's | M2 |
| Random streams | long and cut off at random: always returns to a known state, no simulator range error, memory equals the model's | M2 |
| Switch | bytes sent without a pause around both sequences go to the right terminal; the cells, cursor, modes and scrollback of `vt_core` are the same after a visit; the SSP screen ignores the sequence | M2 |
| Pictures | whole frames against the filter in Python, with and without the title line; the page order; Shift-Home | M2 |
| Aging | dots struck in all 128 phases and in all rows, stored and written through, and followed for 400 frames while vectors are drawn: each byte tells the true age, settles or goes out at the right time and never lights up again; no dot is lost; 26 rows in each frame; no traffic after a reset | M3 |
| Glow | whole frames with dots of all ages, against §4.3; strokes get the number of their frame; the cursor at all edges, in both fonts, and where there is none | M3 |
| Pace | times of §3.7; no byte lost with a full display buffer; a change to Full in the middle of an erase | M3 |
| Flash | every frame of both kinds at Original speed, and some at Full speed with new drawing under the light, against §4.4 with exact distances; reset, leaving, another page and a change of speed in the middle of an explosion; 45 erases at random: never two flashes within 30 frames; none when Off | M3 |
| No answer | a DDR3 that stops answering: the Z-80's bytes go on being taken; the text comes back, and after a reset the 4014 | M2 |
| GIN | every kind of key, mouse movements and buttons; the edges; all ways to end it; keys and mouse while another picture is shown; 3,600 actions at random against the model; replies whole or not at all with a full buffer; a key or a click at the moment of an ENQ, in 50 positions; whole frames with the crosshair | M4 |
| Write-through | over dark and over stored dots, and under later strokes; every frame until a stroke is gone; a steady picture when it is drawn in every second frame; the aging test with half of its vectors written through, over stored dots as well; both kinds of reset at any moment | M5 |
| Defocused | vectors, characters and points, at all edges, where the 2×2 dots are cut | M5 |
| Whole computer | a Z-80 program that switches, draws, asks for the position and switches back, through `$80` and `$81`; two positions of the crosshair, moved by keys and mouse | M2, M4 |

The parts of the lane: `port`; `age`, for the aging, with `tek4014` alone and frames cut short to save
time; `tek`, where `test_tek.py` writes to the registers at `$81` of
`tb_tek.sv`, which has the real `vt_acia`, `vt_core`, `tek4014` and `vt_display`; and `sys`, the
whole computer. `sim/vt220/test_picture.py` checks the title.

**The demo program:** `testing/test_tekdemo.py` runs `TEKDEMO.COM` in a Z-80 emulator with the model as its
terminal, and compares every picture. It tries all keys, and the crosshair's replies with and without the CR at
the end. The computed pictures are compared with Python's own arithmetic, and it plays files that try to leave the 4014.
`testing/test_tekdemo_cpm.py` runs it under the six systems of §7.7 in the emulator for RomWBW.

Also to pass: `vt220`, `terminal`, `vdu`, `bitmap`, `tms9918`, `dazzler`, `indicators` and `osd-check`,
and `sim/check_sync.sh`.

**Real programs, in simulation:** `sim/tek4014/run_vttest.py` runs the five tests in `vttest`'s "Tektronix
4014 features", clicks where they ask for it, and replays them on the bench. Their replies, memory and
pictures are right. They use neither write-through nor defocused strokes. gnuplot's `xterm`, `vttek` and
`tek40xx` terminals are left to do.

**On the board:** M1 as above; gnuplot from Linux through `testing/termlink.asm`; a Z-80 program at
both speeds and all three CPU speeds; a visit to the SSP monitor and to each graphics page while a
picture is shown; the text screen and scrollback before and after.

## 9. What was checked

| Claim | How |
|---|---|
| Behavior in §3, speeds, 1 s erase | read in the 4014 user manual: pages 3-22 to 3-31, D-4, appendices F and G |
| `CSI ? 38 h` and `l`; keeping or erasing; cursor keys in GIN mode | VT330/VT340 manual, chapter 13; xterm's control sequences |
| What gnuplot sends | its source, `term/tek.trm` |
| All four sizes can be read at 694×520 (then without the margin of 16 dots) | a sample picture drawn in Python with these fonts and this filter, doubled to 1080p |
| No dot glows again; oldest byte 93 and 61 frames | every phase, in Python, and of the VHDL in simulation (§8) |
| The tests of M3 notice errors | 15 deliberate ones in the VHDL, among them drawing between the read and the write of aging: each was noticed |
| The tests of M5 notice errors | 12 deliberate ones in the VHDL: 11 were noticed. The other one, write-through always before aging, changes nothing: `tek_draw` leaves a clock free between two words, and aging goes on there |
| Waits that the row buffer stands | a model of the fetches in Python; the VHDL in simulation, for every read (14.0 and 6.9 µs pass, 0.1 µs more does not) and for one single wait of 32 µs |
| Writes per vector | counted in Python |
| How long the DDR3 takes to answer, and what is left for writing | measured on the board for an hour, §7.2 |
| The port works after another core was loaded in the middle of its traffic | 20 times on the board, §7.2 |
| The scrollback's size, blocks used and free | `vt_core.vhd`; the fitter report of 2026-12-30 |
| DDR3 unused; port wired whatever the macros | `MrZ80.sv`, `sys/sys_top.v` |
| Rules P1 to P3 | MiSTer wiki, "DDR Usage"; burst lengths in the N64 core's `DDR3Mux.vhd` and `VI_linefetch.vhd` |
| Rules P4 to P6 | `sys/f2sdram_safe_terminator.sv`, `sys/sysmem.sv`, `sys/sys_top.v` |
| P4 | the terminator in simulation: a burst of 8 words with a pause of 4 clocks reaches the memory controller as 4 to 12 words, depending on when `RESET` comes; without a pause always as 8 |
| P5 | the terminator in simulation: if `RESET` is ignored the port locks up in every run |
| `$30000000` is free | the kernel's parameters in MiSTer's U-Boot; fixed addresses in the MiSTer program; `sys/ascal.vhd`; this core's menu text |
| The SDRAM's second port | the states of `Components/SDRAM/sdram2.sv`, counted |
| Mouse data is sent to this core | the MiSTer program's `user_io.cpp` and `sys/hps_io.sv`; not while the OSD is open |

**Not checked:**

- How the memory controller ranks the requests of the scaler, Linux and this port. M1 measured only
  what comes of it.
- Logic and timing beyond M5. M5's build has no negative slack: the smallest are 0.306 ns for setup and
  0.091 ns for hold. The core has 31,454 ALMs (75 %) and 521 M10K; `tek4014` has 1,622 of the ALMs.
- The output of gnuplot in simulation.
- The patterns of the line types against a real 4014, or its pictures.

## 10. Risks

- **DDR3 delays.** Measured, with room to spare (§7.2). The hour was one load on one board.
- **HDMI timing.** The worst setup slack is 0.399 ns, in the scaler, and changes with every
  placement. A new `SEED` may be needed, as before.
- **Block RAM at 94 %.** It leaves 32 blocks; see the conflict in §5.6.
- **A DDR3 port left in a wrong state** is cleared only by turning the MiSTer off, says its wiki.
  Rules P4 to P6 avoid the causes that are known, and it did not happen in the 20 loads of M1.
- **Characters.** 133 columns are 5 pixels each. They are readable in the sample, but not
  comfortable.

## 11. Questions for the owner

| # | Question | Proposed |
|---|---|---|
| 1 | This page in DDR3, the text terminal not (K5)? | yes |
| 2 | Shift-Home for the other picture, Shift-Page Down for PAGE? | yes; M2 has it |
| 3 | Keep the picture when the mode is entered, as xterm, or erase it, as DEC? | keep; M2 does |
| 4 | Original speed as the default? | yes; M3 has it |
| 5 | CR after GIN replies? The original has a jumper for none, CR, or CR and EOT | CR. The owner has confirmed it (2027-01-01). xterm sends none unless it is told to, and `vttest` expects none: its two tests with clicks show the right places, but do not end when a click is repeated |
| 6 | "Hold", the dimming after 90 s? | leave out |

M1 needs only the answer to question 1.

## 12. References

- *4014 and 4014-1 Computer Display Terminal Users Instruction Manual*, Tektronix 070-1647-00,
  and the 4010's user and maintenance manuals, 070-1225-00 and 070-1183-01:
  <https://bitsavers.trailing-edge.com/pdf/tektronix/401x/>
- *VT330/VT340 Programmer Reference Manual*, volume 2, chapter 13:
  <https://www.vt100.net/docs/vt3xx-gp/chapter13.html>
- *XTerm Control Sequences*, "Tektronix 4014 Mode":
  <https://invisible-island.net/xterm/ctlseqs/ctlseqs.html>
- MiSTer wiki, "DDR Usage": <https://github.com/MiSTer-devel/Wiki_MiSTer/wiki/DDR-Usage>
- MiSTer Bootcamp, "Memory Controllers", "DDR3 Architecture" and related pages:
  <https://github.com/alfishe/mister-bootcamp/tree/main/06_fpga_subsystem>. Good for the overview.
  Not everything holds for this tree: there is no `ddram.v` in `sys/`, the core's port does not
  pass through `ddr_svc`, and buffers on different ports are not kept apart if their addresses
  overlap.
- N64 core, `rtl/DDR3Mux.vhd`: <https://github.com/MiSTer-devel/N64_MiSTer>
- gnuplot, `term/tek.trm`: <https://github.com/gnuplot/gnuplot>
- [`TERMINAL_DESIGN.md`](TERMINAL_DESIGN.md), [`GRAPHICS_DESIGN.md`](GRAPHICS_DESIGN.md)
