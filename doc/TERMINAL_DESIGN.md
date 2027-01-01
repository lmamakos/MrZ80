# Video terminal: VT220-class replacement

Status: **implemented, V0 to V6, and confirmed on hardware** (milestones in §14). Figures marked
*(est.)* are calculated; §12.3 has the measured sizes beside them.

A new video terminal for ports `$80`/`$81` and for the SSP monitor's screen. It
behaves as a DEC VT220 with the common xterm additions (256 colors, alternate
screen, UTF-8), draws a 960×540 picture that doubles exactly to 1080p, and
switches between 80 and 132 columns. It replaces
`Components/TERMINAL/SBCTextDisplayRGB.vhd`, which had to go anyway before the
bitstream can be distributed (`REQUIREMENTS.md` item 11). That directory was
deleted at the start of the branch; "today" below means the terminal on `main`.

## 1. Scope

### 1.1 Requirements

| # | Requirement |
|---|---|
| T1 | A 960×540 progressive picture at about 60 Hz, from `clk_sys` (50 MHz). HDMI only; no analog VGA support. |
| T2 | 80- and 132-column modes, switchable by the host, by the user in the OSD, and while running. |
| T3 | The fonts and the SSP monitor's screen in block RAM. The characters and attributes of the Z-80's terminal are in the board's DDR3 memory ([`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md)). |
| T4 | The Z-80 programming model does not change: a 6850 ACIA at `$80`/`$81` that RomWBW's ACIA driver detects and drives unmodified. |
| T5 | No sequence, supported or not, ever puts its own bytes on the screen (§6.1). |
| T6 | Host software using `TERM=vt220` works without special settings; `TERM=xterm-256color` works for programs that need no mouse, clipboard or title support. |
| T7 | CP/M and PC-style ANSI software that works on today's terminal keeps working in the default profile (§5). |
| T8 | The SSP monitor keeps its own screen and keyboard, independent of the Z-80's (§10). |
| T9 | `sys/` is not modified. |
| T10 | All new code is GPL-3.0-or-later and written without reference to the file it replaces (§1.3). |

### 1.2 Not included

- **Needs DDR3:** a full Unicode font, Sixel and other graphics. The Tektronix
  4014 mode has its picture there; it has a design of its own, [`TEK4014_DESIGN.md`](TEK4014_DESIGN.md).
- **VT220 features left out:** down-line-loaded fonts (DRCS), user-defined keys,
  printer port, VT52 mode, national character sets other than UK, smooth
  scrolling (accepted, no effect), local echo, XON/XOFF, set-up screens.
- **xterm features left out:** mouse reporting, clipboard, hyperlinks, window
  titles, redefinable palette, bracketed paste, exact 24-bit color (§6.5 maps
  it to the 256-color palette).

These are parsed and ignored, never printed.

### 1.3 Provenance

This document is the specification that item 11 asks for. Its sources are the
behaviour documented in `HARDWARE.md` and `USER.md`, observed output of the
present terminal, and the public references in §15. It describes behaviour only.

**Whoever writes the RTL works from this document, not from
`SBCTextDisplayRGB.vhd` or its font files.** The author of this draft has read
that file, so the implementation belongs to someone, or a session, that has not.

## 2. Video

### 2.1 Raster

One pixel per `clk_sys` cycle (`CE_PIXEL` held at 1).

| | Active | Front porch | Sync | Back porch | Total |
|---|---|---|---|---|---|
| Horizontal (clocks) | 960 | 48 | 96 | 146 | **1250** |
| Vertical (lines) | 540 | 8 | 5 | 114 | **667** |

Line time 25 µs (40 kHz), frame rate **59.97 Hz**, vertical blank 3.175 ms.

- `VIDEO_ARX`:`VIDEO_ARY` becomes 16:9, so pixels are square.
- Color is 8 bits per gun all the way to `VGA_R/G/B`.
- At 1920×1080 the scale is exactly 2, if the MiSTer is set to fill the screen.
  How sharp it looks still depends on the user's scaler filter. Other display
  modes work but scale unevenly (1.33× at 1280×720).
- Scaler traffic is about 93 MB/s in each direction *(est.)*, against a
  1.6 GB/s port peak.

### 2.2 One timing generator

A single module produces the raster counters, syncs and blanking for every video
source: the Z-80 terminal, the SSP screen and the Dazzler. Today each has its
own copy that must stay in step; that arrangement ends here.

### 2.3 Text geometry

| Mode | Cell | Text width | Side margins |
|---|---|---|---|
| 80 columns | 12 × 20 | 960 | none |
| 132 columns | 7 × 20 | 924 | 18 pixels each |

| Rows | Text height | Top and bottom margins | Use |
|---|---|---|---|
| **25** (default) | 500 | 20 lines each | as today |
| 24 | 480 | 30 lines each | exact VT220 page |
| 27 | 540 | none | fills the picture |

Both widths work with all three row counts. Margins are always black.

**Any size change**, from any source, clears both pages, homes the cursor, and
resets the scroll region to the full page. Tab stops and attributes are kept.
Setting the width it already has does the same, as on a VT220.

### 2.4 Dazzler

The Dazzler page moves to the new raster at the same time:

- The picture box becomes **512×512**, centred at x 224–735, y 14–525. Cells are
  4, 8 or 16 pixels square for 128, 64 or 32 cells a side. The four modes still
  share one square frame.
- `IN $0E` bit 6 (end of frame) is low from the end of the box to its next first
  line: 155 lines, **3.875 ms**, close to the original board's 4 ms.
- Bit 7 (cell-row parity), the ports and the write snooping do not change.

`doc/DAZZLER.md` gives the present pulse as about 3.8 ms, but the RTL holds it
for 60 lines of 32 µs, which is 1.92 ms. The new timing makes the document true.

## 3. Characters

### 3.1 Fonts

| Font | Source | Placement |
|---|---|---|
| 80 columns | X11 *misc-fixed* 10×20 | 1 blank pixel column each side |
| 132 columns | X11 *misc-fixed* 7×14 | 3 blank lines above and below |

Both carry the notice "Public domain font. Share and enjoy." The padding would
leave gaps in line drawing, so the build script draws the box, block, shade and
scan-line characters itself, at the full 12×20 and 7×20 cell size.

A script in `tools/` converts the BDF files into a generated VHDL constant
package. The script, the BDF files and the package are all committed, and GHDL
and Quartus read the same package.

### 3.2 Glyph set

Up to **512 glyphs**. The required set is 442 characters, all present in both
source fonts:

- all of CP437, including the symbols at 01–1F and 7F;
- ISO Latin-1 and the DEC Supplemental set;
- the DEC Special Graphics (line drawing) set;
- U+2500–U+259F (box drawing and blocks);
- 18 typographic characters common in UTF-8 text: ‐ ‑ – — ‘ ’ ‚ “ ” „ † ‡ … ‹ › €
  ™ −;
- U+FFFD, shown for anything that has no glyph.

Glyphs 0–255 follow CP437 order (glyph 0 is a second blank); the rest follow in code point order. The cell
format leaves room for 1,024.

### 3.3 Character sets and decoding

There are three ways to interpret the bytes `80`–`FF`:

| Decoding | `80`–`9F` | `A0`–`FF` | Selected by |
|---|---|---|---|
| CP437 | CP437 glyphs | CP437 glyphs | default in the PC profile |
| DEC 8-bit | C1 controls | the set in GR | default in the VT220 profile |
| UTF-8 | multi-byte sequences | multi-byte sequences | `ESC % G`; `ESC % @` returns to the profile's default |

- **Designation:** `ESC (`, `)`, `*`, `+` followed by `B` (ASCII), `0` (DEC
  Special Graphics), `<` (DEC Supplemental) or `A` (UK). Other finals designate
  ASCII.
- **Shifts:** SI, SO, LS2, LS3, LS1R, LS2R, LS3R, SS2 and SS3. They act on
  `20`–`7F` in every decoding, and on `A0`–`FF` only in DEC 8-bit.
- **Defaults:** G0 and G1 are ASCII, G2 and G3 are DEC Supplemental; GL is G0 and
  GR is G2.
- **UTF-8:** an invalid, overlong or truncated sequence shows one U+FFFD and
  decoding resumes at the next possible lead byte. Combining marks and zero-width
  characters are dropped. East Asian wide characters and emoji take two cells,
  U+FFFD and a space, so columns stay aligned with the host. The widths come from
  `Components/VT220/fonts/widths.txt`, written from Python's Unicode data;
  combining marks above U+FFFF, in historic scripts, are left out and take a cell.
- **SSP screen:** it has no character sets and no UTF-8; it always shows CP437.

## 4. Z-80 interface

Ports `$80` (status/control) and `$81` (data), as documented in `HARDWARE.md`.
These points must hold:

- **Status:** bit 0 = a byte is waiting, bit 1 = the display can take a byte,
  bit 7 = interrupt pending, bits 6:2 read 0.
- **Interrupts:** receive when control bit 7 is set; transmit when bits 6:5 are
  `01`. Bit 7 of the status and the interrupt output always agree.
- **Master reset:** control bits 1:0 = `11` makes the status read `00`, empties
  the receive buffer and ignores data writes, until the next control write.
  Bytes already accepted for display are still displayed.
- **Software that never writes the control register works.**
- One bus strobe is one access, whatever its length. Reading an empty data
  register has no side effect.

Changes from today:

| | Today | New |
|---|---|---|
| Display buffer | 1 byte | **1,024 bytes**. Status bit 1 means there is room. A byte written with no room is dropped. |
| Receive buffer | 15 bytes, 7-bit | **63 bytes, 8-bit** |
| Receive sources | keyboard | keyboard and replies (§7) |

Each key or reply enters the receive buffer whole or not at all, and is never
split by another.

**Speed.** A polling Z-80 can send a byte about every 6 µs *(est.)*. The
terminal must meet these limits:

| Operation | Limit |
|---|---|
| ASCII or CP437 character | 8 clocks (160 ns) |
| The same in insert mode (IRM), which shifts the rest of the line | 6 µs; 12 µs for the first one in a row |
| Character decoded from UTF-8 | 100 clocks (2 µs) |
| Scroll any region by one line | 6 µs |
| Clear one page, or any other sequence | 160 µs; a selective erase 320 µs |
| Size change and RIS, which clear both pages | 320 µs |

The monitor's screen, which is on the chip, needs 4, 4, 100 and 200 µs at the most. While Linux keeps the DDR3 busy, the
Z-80's terminal may take a fifth more.

REP is the exception: it takes one character time per repeat, and its count is
limited to one page.

## 5. Profiles

One setting, **Terminal Type**, covers the few points where PC-style ANSI software
and a VT220 disagree. Everything else in this document applies to both.

| | PC ANSI (default) | VT220 |
|---|---|---|
| Bytes `80`–`FF` | CP437 | DEC 8-bit |
| FF (`0C`) | clear screen, home cursor | same as LF |
| DEL (`7F`) | back up one cell and erase it | ignored |
| `CSI 2 J` | clears and homes the cursor | clears, cursor stays |

- The OSD sets the profile at power-up and at RIS.
- A host can select it: `CSI 62 " p` (also with `;0`, `;1`, `;2`) or `CSI 61 " p`
  selects VT220; RIS returns to the OSD setting. `;1` also selects 7-bit replies,
  the others 8-bit. As on a VT220, this performs a soft reset.
- With `CSI 61 " p` (VT100 level) the top bit of received bytes is ignored and
  replies are always 7-bit.

## 6. Output: what the terminal obeys

### 6.1 Parser

Follow Paul Williams' state machine for DEC-compatible parsers (§15), with these
additions:

- Up to **16 parameters**, each saturating at 16,383. Further parameters are
  read and discarded.
- A complete but unsupported sequence has no effect.
- A leading `<`, `=`, `>` or `?` makes a different sequence: `CSI > 4 m` is not
  SGR.
- `:` is accepted inside SGR (§6.5). In any other sequence it makes the sequence
  ignored.
- OSC, DCS, APC, PM and SOS strings are read up to ST (OSC also ends at BEL). All are
  discarded except the title strings of §16.
  A string longer than **4,096 bytes** is abandoned, so a stray `ESC P` from
  software meant for another terminal cannot blank the display for good.
- CAN, SUB and ESC abort any sequence. Other C0 controls inside a sequence are
  executed immediately.
- In UTF-8, U+0080–U+009F act as C1 controls.

### 6.2 Control characters

| Code | Action |
|---|---|
| NUL and unlisted codes | ignored |
| ENQ (05) | ignored (no answerback) |
| BEL (07) | bell (§9) |
| BS (08) | cursor left; stops at column 1 |
| HT (09) | next tab stop or last column; never wraps |
| LF, VT (0A, 0B) | line feed; also returns to column 1 if LNM is set |
| FF (0C) | by profile (§5) |
| CR (0D) | column 1 |
| SO, SI (0E, 0F) | character set shift |
| CAN, SUB (18, 1A) | abort a sequence |
| DEL (7F) | by profile |

C1 controls work in their 7-bit form everywhere, and in 8-bit form where the
decoding allows it.

### 6.3 Cursor, scrolling and tabs

| Sequence | Name | Action |
|---|---|---|
| `CSI n A` `B` `C` `D` | CUU CUD CUF CUB | move; up and down stop at the scroll margins |
| `CSI n E` `F` | CNL CPL | down or up *n* lines, column 1 |
| `CSI n G`, `` CSI n ` `` | CHA HPA | absolute column |
| `CSI n d` | VPA | absolute row |
| `CSI n a` `e` | HPR VPR | relative column, row |
| `CSI r ; c H`, `f` | CUP HVP | absolute position; missing or 0 means 1 |
| `ESC D` `E` `M` | IND NEL RI | down, next line, up; scroll at the margin |
| `ESC 7` `8`, `CSI s` `u` | DECSC DECRC | save, restore (see below) |
| `CSI t ; b r` | DECSTBM | scroll region, then home; ignored unless *t* < *b* |
| `CSI n S` `T` | SU SD | scroll the region up, down |
| `ESC H`, `CSI n g` | HTS TBC | set a tab stop; clear one (0) or all (3) |
| `CSI n I` `Z` | CHT CBT | forward, back *n* tab stops |
| `CSI n SP q` | DECSCUSR | cursor shape: 0 default, 1–2 block, 3–4 underline, 5–6 bar (odd = blinking, even = steady) |

- The default cursor is a **blinking underline**, as today.
- Tab stops start at every 8th column across all 132 columns.
- **Save and restore** cover position, attributes, character sets and shifts,
  origin mode, the protected attribute and the pending wrap. Each page has its own.
  Restoring with nothing saved homes the cursor and resets those items.
- **Autowrap:** a character in the last column leaves the cursor there with a wrap
  pending; the wrap happens when the next printable character arrives. Any cursor
  movement cancels it. Filling the bottom right cell therefore does not scroll.

### 6.4 Erasing and editing

| Sequence | Name | Action |
|---|---|---|
| `CSI n J` | ED | erase to end (0), from start (1), all (2); 3 does nothing |
| `CSI n K` | EL | the same within the line |
| `CSI ? n J`, `K` | DECSED DECSEL | the same, skipping protected characters |
| `CSI n " q` | DECSCA | 1 = write protected characters; 0 or 2 = normal |
| `CSI n X` | ECH | erase *n* characters |
| `CSI n @` `P` | ICH DCH | insert, delete characters |
| `CSI n L` `M` | IL DL | insert, delete lines; only inside the scroll region; the cursor goes to column 1 |
| `CSI n b` | REP | repeat the last printed character |
| `ESC # 8` | DECALN | fill the screen with `E` |
| `ESC # 3` `4` `5` `6` | DECDHL DECSWL DECDWL | double-height top and bottom, normal, double-width line |

**Double-size lines** hold half as many characters (40 or 66):

- Selecting double size erases the right half of the line. Any of the four
  sequences cancels a pending wrap.
- The cursor cannot stay beyond the last column of its line: wherever it comes from,
  it is moved there. Printing, tabs, ICH, DCH and insert mode use that column too.
- The size belongs to the line: it moves with it in scrolling, IL and DL. New lines
  are normal, and each page has its own sizes.
- ED makes lines normal that it erases from the first column to the last, as do FF
  and DECALN. EL, ECH and the selective erases leave the size alone.
- Attributes are magnified with the characters, so an underline is on the bottom half
  of a double-height line. The underline cursor is drawn at the foot of either half.

Erased and newly inserted cells are blanks in the **current background color**
with no other attribute. Editing operations never change the current attributes.

### 6.5 Attributes and color (SGR, `CSI … m`)

| Parameter | Effect |
|---|---|
| 0 | reset all |
| 1, 2, 22 | bold, dim, neither |
| 3, 23 | italic on, off |
| 4, 21, 24 | underline, double underline, off (`4:0` off, `4:2` double, other `4:n` single) |
| 5, 25 | blink on, off |
| 7, 27 | reverse on, off |
| 8, 28 | conceal on, off |
| 9, 29 | strikethrough on, off |
| 30–37, 90–97, 39 | foreground 0–7, 8–15, default |
| 40–47, 100–107, 49 | background 0–7, 8–15, default |
| `38;5;n`, `48;5;n` | palette color *n* |
| `38;2;r;g;b`, `48;2;r;g;b` | nearest color in the 6×6×6 cube |
| 58 and its arguments, 59 | skipped |

- The colon forms `38:5:n`, `38:2:r:g:b` and `38:2:id:r:g:b` are also accepted.
- **Bold** turns foreground colors 0–7 into 8–15. It never affects the background.
- **Dim** halves each gun of the foreground.
- **Italic** slants the glyph inside its cell. **Blink** is 0.5 s on, 0.5 s off.
- **Palette:** 0–7 are `000000 AA0000 00AA00 AA5500 0000AA AA00AA 00AAAA AAAAAA`,
  8–15 are `555555 FF5555 55FF55 FFFF55 5555FF FF55FF 55FFFF FFFFFF`. 16–231 are
  the cube with levels `00 5F 87 AF D7 FF`; 232–255 are greys from `08` in steps
  of 10.
- **Default colors:** color 7 on color 0. Normal text becomes noticeably
  brighter than today, when it is drawn at `$55`.

### 6.6 Modes

| Mode | Name | Default |
|---|---|---|
| `CSI 4 h/l` | IRM insert | replace |
| `CSI 20 h/l` | LNM new line | off |
| `CSI ? 1` | DECCKM application cursor keys | off |
| `CSI ? 3` | **DECCOLM: set = 132 columns, reset = 80** | from the OSD |
| `CSI ? 5` | DECSCNM reverse screen | off |
| `CSI ? 6` | DECOM origin mode; also homes the cursor | off |
| `CSI ? 7` | DECAWM autowrap | **on** |
| `CSI ? 8` | DECARM key repeat | on |
| `CSI ? 12` | cursor blink | on |
| `CSI ? 25` | DECTCEM cursor visible | on |
| `CSI ? 40` | allow DECCOLM; reset it to lock the width | **on** |
| `CSI ? 38` | Tektronix 4014: bytes go there until `CSI ? 38 l` or `ESC ETX` (`TEK4014_DESIGN.md` §2). Ignored by the SSP monitor's screen | off |
| `CSI ? 47`, `1047`, `1048`, `1049` | alternate page, as xterm | main page |
| `CSI ? 66`, `ESC =`, `ESC >` | application keypad | off |
| `CSI ? 67` | DECBKM: set = Backspace key sends `08`, reset = `7F` | from the OSD |

- One sequence may set or reset several modes. Unknown modes are ignored.
- Autowrap is on at reset, where a real VT220 has it off, because existing
  software expects it.
- `1049` saves the cursor, switches and clears the alternate page; resetting it
  switches back and restores. `1047` clears the alternate page on leaving. `47`
  only switches.

### 6.7 Size control

| Sequence | Action |
|---|---|
| `CSI ? 3 h`, `l` | 132, 80 columns; rows unchanged |
| `CSI n t`, *n* = 24, 25, 27 | set the rows |
| `CSI 8 ; r ; c t` | set both, if supported; 0 or missing keeps the current value |
| `CSI 18 t` | reply `CSI 8 ; r ; c t` |

An unsupported size is ignored. Resetting mode 40 locks the
width against every one of these, but not against the OSD.

### 6.8 Reset

| | Effect |
|---|---|
| `CSI ! p` (DECSTR) | modes, attributes, scroll region, character sets, saved cursor and cursor shape to their defaults. Screen, cursor position, size, tab stops and profile are kept. |
| `ESC c` (RIS) | as power-up: also returns to the main page and the profile's default decoding, clears both pages, homes the cursor, resets the tabs and takes size, profile and Backspace code from the OSD |
| Machine reset (`N_RESET`) | as RIS; also empties both buffers and resets the ACIA and parser. The screen is cleared. |

DECSTR leaves DECCOLM, DECARM, DECBKM, the decoding (§3.3) and the displayed page
alone, so a soft reset does not switch a UTF-8 host's terminal out of UTF-8.
Selecting a profile with DECSCL also selects that profile's default decoding.

## 7. Replies to the host

| Request | Reply |
|---|---|
| `CSI c`, `ESC Z` | `CSI ? 62 ; 1 ; 6 ; 22 c` (VT220 class, 132 columns, selective erase, color) |
| `CSI > c` | `CSI > 1 ; 10 ; 0 c` (VT220) |
| `CSI 5 n` | `CSI 0 n` |
| `CSI 6 n` | `CSI r ; c R`, relative to the scroll region in origin mode |
| `CSI ? 6 n` | `CSI ? r ; c R` |
| `CSI ? 15 n` | `CSI ? 13 n` (no printer) |
| `CSI ? 25 n` | `CSI ? 21 n` (user-defined keys locked) |
| `CSI 18 t` | §6.7 |

Replies and key sequences use 7-bit controls unless `ESC SP G` (S8C1T) or DECSCL
asked for 8-bit; `ESC SP F` returns to 7-bit. In UTF-8 they are always 7-bit.

A host can find the page size without the OSD: `CSI 999;999 H` then `CSI 6 n`, or
`CSI 18 t`.

## 8. Keyboard

Input is the decoded key event from `hps_io` (`ps2_key`: scan code, extended flag,
pressed flag, toggle). The core no longer decodes the serial PS/2 waveform. US
layout, as today.

| Key | Sends |
|---|---|
| Letters, digits, symbols | ASCII; Caps Lock starts on, as today |
| Ctrl + `@ A`–`Z [ \ ] ^ _`, Ctrl-Space | `00`–`1F` |
| Alt + key | `ESC`, then the key's own bytes |
| Enter / Tab / Shift-Tab / Esc | `0D` (`0D 0A` with LNM) / `09` / `CSI Z` / `1B` |
| Backspace | `08` or `7F`: OSD **Backspace Key**, or DECBKM |
| Delete | always `7F` |
| Up, Down, Right, Left | `CSI A B C D`; `SS3 A B C D` with DECCKM |
| Home, End | `CSI H F`; `SS3 H F` with DECCKM |
| Insert, Page Up, Page Down | `CSI 2 ~`, `5 ~`, `6 ~` |
| F1–F4 | `SS3 P Q R S` |
| F5–F12 | `CSI 15 17 18 19 20 21 23 24 ~` |
| Keypad, Num Lock on (default) | digits, `.`, `+`, `-`, `*`, `/`, Enter |
| Keypad, Num Lock off | the matching cursor, page, Insert or Delete key |
| Keypad, application mode | `SS3 p`–`y` digits, `n` `.`, `k` `+`, `m` `-`, `j` `*`, `o` `/`, `M` Enter |

- Shift, Alt and Ctrl on cursor, editing and function keys use the xterm form:
  `CSI 1 ; m A`, `CSI 5 ; m ~`, `CSI 1 ; m P`, with *m* = 1 + Shift 1 + Alt 2 +
  Ctrl 4.
- **Delete always sends `7F`**, as today; neither the OSD nor DECBKM changes it. A
  VT220 sends `CSI 3 ~`, so the supplied terminfo entry (§13) declares `7F`.
- **Backspace** defaults to `08`, as today. `7F` suits Linux hosts, which usually
  expect it as the erase character; Backspace and Delete are then the same key to
  the host. CamelFORTH's kernel `ACCEPT` treats only `08` as backspace, and stores
  a `7F` in the line. The SSP monitor accepts both.
- **The Tektronix 4014** takes Shift-Home, once it has been used, and Shift-Page Down while it is shown
  (`TEK4014_DESIGN.md` §2.2). With its crosshair on the screen it takes the cursor keys and mouse too, and sends
  other keys with a position (§3.6 there).
- Key repeat comes from the MiSTer. With DECARM reset, a repeated press of a key
  still held down is dropped. *Check on hardware that repeats reach `ps2_key`.*
  If they do not, `vt_keys` generates them: 500 ms delay, then 30 per second.
- The MiSTer keeps some keys for itself: F12 opens the OSD and does not normally
  reach the core.

## 9. Bell

BEL sounds an 800 Hz square wave for 100 ms, added to both PSG channels with
saturation, at an eighth of full scale. A BEL during the tone is ignored. The OSD can
turn it off. The SSP monitor's screen rings the same bell.

## 10. The SSP monitor's screen

- A second terminal core with its own cells, parser, cursor and modes. It is
  fixed at **80×25, one page**; size and alternate-page requests are ignored.
- The byte-stream ports of `ssp_vdu` (`tx_valid/tx_data/tx_ready`,
  `rx_valid/rx_data/rx_take`, `show`) keep their meaning, so the bridge and
  firmware do not change.
- Its default foreground is color 2 (green), so the monitor stays recognisable.
- One renderer and one set of fonts serve both cores. `show` selects which core is
  drawn and which receives keys. Switching changes the picture at the next frame
  and leaves the hidden core running.
- Display priority: SSP monitor, then bitmap graphics (`GRAPHICS_DESIGN.md`), then Dazzler,
  then Z-80 terminal, with its text or its Tektronix 4014 picture (`TEK4014_DESIGN.md` §2.2).

## 11. OSD

A new page, **P3 Terminal**. The main page grows from 12 to 13 lines (limit 15).

| Item | Values (first = default) | Status bits |
|---|---|---|
| Terminal Width | 80, 132 | 1 |
| Terminal Rows | 25, 24, 27 | 3:2 |
| Terminal Type | PC ANSI, VT220 | 4 |
| Backspace Key | BS (08), DEL (7F) | 5 |
| Terminal Bell | On, Off | 6 |
| Title Line | On, Off | 7 (§16) |
| Tektronix Speed | Original, Full | 36 (`TEK4014_DESIGN.md` §2.3) |
| Erase Flash | Tube, Explosion, Off | 38:37 (`TEK4014_DESIGN.md` §2.3) |

Width, Rows, Type and Backspace Key act when changed, at RIS and at a machine
reset. The host can
override them until then; the OSD does not follow the host. Backspace Key applies
to the SSP monitor's screen as well; Width, Rows and Type do not. `make -C sim osd-check` must pass.

## 12. Implementation

### 12.1 Blocks

New directory `Components/VT220/`, VHDL so the existing GHDL benches can
instantiate it:

| Module | Purpose |
|---|---|
| `vt_timing` | raster counters, sync, blanking |
| `vt_render` | cell fetch, glyph lookup, attributes, cursor, palette, margins |
| `vt_font_pkg` | generated font constants |
| `vt_core` | UTF-8 decoder, parser, executor, cell memory, row map, replies, key encoding. Generics for maximum columns, rows, pages and default color |
| `vt_acia` | 6850 registers and the two buffers |
| `vt_keys` | scan codes to key and modifiers; shared by both cores |
| `vt_bell` | the bell's tone, added to the PSG sound |
| `ssp_vdu` | rewritten as a thin wrapper around `vt_core` |

- One clock, `clk_sys`, rising edge only.
- Memories are inferred, not vendor wrappers, so simulation runs the real source.
- `vt_core` takes a byte stream with valid and ready and knows nothing of the ACIA.

### 12.2 Cell memory

40 bits per cell, in DDR3 for the Z-80's terminal ([`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md)) and in block
RAM, 256 cells in each, for the monitor's screen:

| Bits | Field |
|---|---|
| 9:0 | glyph |
| 17:10 | foreground palette index |
| 25:18 | background palette index |
| 26, 27 | use the default foreground, background |
| 28–36 | bold, dim, italic, underline, double underline, blink, reverse, conceal, strikethrough |
| 37 | protected |
| 39:38 | reserved |

- The Z-80's terminal has 512 physical rows of 256 cells: two pages of 27 rows, and the scrollback (§17). The address is
  `row × 256 + column` in both widths. The monitor's has rows of 80 cells and the address `row × 80 + column`.
- **Row map:** each logical row holds a physical row number and its double-size
  setting. Scrolling and IL/DL rearrange the map and clear the exposed rows; no
  cells are copied.
- The block RAM must be built from 256-word slices (a `max_depth` attribute): left
  alone, Quartus may use 8K×1 slices, which take 40 blocks instead of 28.
- With block RAM the renderer needs the read port at most once in 7 clocks. ICH and DCH use the
  free cycles. The renderer always has priority. With DDR3 it reads from a buffer with two rows.

### 12.3 Resources *(est.)*

| Block RAM (M10K) | Blocks |
|---|---|
| Z-80 cells, 7,128 × 40 | 28 |
| SSP cells, 2,000 × 40 | 8 |
| 12×20 font, 512 glyphs | 15 |
| 7×20 font, 512 glyphs | 10 |
| Palette | 1 |
| Display buffer | 1 |
| Character set and Unicode mapping | 3 |
| **New total** | **66** |
| Removed with the old terminal, both instances | −10 |

The estimate for the device was 442 of 553 blocks, up from 387, and 3,500 ALMs for
everything in §12.1.

**Measured, whole device** (Quartus 17.0 fitter; 41,910 ALMs and 553 M10K available):

| Build | ALMs | M10K | HDMI setup slack |
|---|---|---|---|
| Before the rewrite, with the old terminal | 18,193 (43%) | 387 (70%) | 0.254 ns |
| V1: 80×25 terminal, both instances | 21,628 (52%) | 442 (80%) | 0.523 ns |
| V2: 132 columns, more rows | about as V1 | about as V1 | 0.189 ns |
| V3: character sets, UTF-8 | 21,894 (52%) | 445 (80%) | 0.624 ns |
| V4: double-size lines, bell | 22,530 (54%) | 445 (80%) | 0.184 ns |
| V4 with the serial relay fix, `SEED` 2 | 22,569 (54%) | 445 (80%) | 0.349 ns |
| V5: title line and indicators, `SEED` 2 | 23,275 (56%) | 446 (81%) | 0.244 ns |
| Scrollback, with the performance counters, `SEED` 4 | 24,678 (59%) | 476 (86%) | 0.311 ns |
| With the Tektronix 4014 and everything else up to 2027-01-01 | 31,454 (75%) | 521 (94%) | |
| The Z-80's text in DDR3, 48 saved lines, `SEED` 5 | 31,143 (74%) | 492 (89%) | 0.034 ns |
| 458 saved lines, `SEED` 7 | 31,165 (74%) | 493 (89%) | 0.176 ns |
| **Before the rewrite to V5** | **+5,082** | **+59** | |

- The ALM count before the rewrite was recorded on 2026-12-22. The growth includes a few
  small changes made between it and V1 to the SD card, the image device and the OSD.
- V4 with the relay fix uses 47 DSP blocks and 3,605,650 block memory bits; V5 uses 51
  and 3,611,550.
- The slack differs by several tenths of a nanosecond from one placement to the next: the
  relay-fix build had 0.088 ns at `SEED` 1. It says little about the design.

**Measured, by block** (ALMs needed / M10K):

| Block | V1 | V5 |
|---|---|---|
| Z-80 terminal, `vt_core` | 2,780 | 3,461 / 32 |
| SSP screen, `ssp_vdu` | 2,000 | 2,395 / 9 |
| Display, `vt_display` | | 468 / 26 |
| – renderer and fonts, `vt_render` | | 182 / 24 |
| – titles, `vt_title` (in MLAB) | | 188 / 0 |
| – indicators, `vt_lamps` | | 48 / 2 |
| – raster, `vt_timing` | | 27 / 0 |
| Keyboard, `vt_keys` | | 122 / 1 |
| Bell, `vt_bell` | | 39 / 0 |
| ACIA, `vt_acia` | | 28 / 1 |
| **Terminal in all** | **about 5,100** | **6,514 / 69** |

At V1 everything but the two cores took about 350 ALMs. The block RAM per block was not
recorded then, and neither was the old terminal's logic; its two instances used 10 M10K.
The indicators' signal table and brightness are computed in `FrontPanel_Subsystem`
(1,137 / 33 at V5), which is not counted here.

With the scrollback (§17) the Z-80 terminal takes 3,716 ALMs and 36 M10K, the SSP screen
2,776 and 24, and the terminal in all 88 M10K.

**Limits for acceptance:** no more than 90 M10K (70 without the scrollback), and no negative slack, setup or hold, in
any timing corner. The corners already cover the worst silicon, voltage and temperature,
so positive slack needs no further margin.

## 13. Testing

| Lane | Checks |
|---|---|
| `make -C sim vt220` (new) | scripted byte streams against expected screen dumps, for every row of the tables in §6 and §7, in both widths and all row counts |
| same, random | long random and truncated streams: the parser always recovers, no simulator range error, and unsupported sequences leave the screen untouched |
| same, bell and terminfo | length, pitch and saturation of the tone; `terminfo/mrz80.ti` compiles and declares the keys that the core sends |
| same, picture | captured frames for both widths: cell positions, margins, line drawing that joins, cursor shapes, double-size lines |
| `make -C sim terminal` | ported to the new core: ACIA, master reset, buffers, and the keyboard, including both Backspace codes from the OSD and from DECBKM, with Delete at `7F` throughout |
| `make -C sim vdu`, `dazzler`, `osd-check` | updated and passing |

Regressions that must each have a test, because today's terminal fails them:
`ESC[?25l`, `ESC 7`, `ESC[2K`, `ESC[5H`, tabs, `38;5;n`, more than four
parameters, `ESC[nL` with *n* > 1, keeping color across IL and DL, IL and DL on
the bottom row, and a character written to the bottom right cell. CamelFORTH's
`AT-XY` is another: it ends its sequence with `f`.

**`vttest` in simulation:** `sim/vt220/run_vttest.py` runs the real program against the
model, saves every screen as text or a picture, and replays the bytes through the RTL.

**On hardware:** RomWBW on both consoles, WordStar and Turbo Pascal, CamelFORTH's
editor, the SSP monitor, and the Dazzler demo. Then `vttest 24x80.132` from a Linux
host, with the OSD at 24 rows, through `testing/termlink.asm`, which copies bytes
between the serial port and the terminal. With
**Serial Escape** On, cores built before the relay fix of 2026-12-23
(`SSP_DESIGN.md` §17 R56) need two stop bits on the host's port.

**Terminfo:** `terminfo/mrz80.ti` with the entry `mrz80`, based on `vt220` with colors, alternate
screen, 25 lines and this keyboard, plus `mrz80-w` for 132 columns.

## 14. Milestones

The raster is shared, so the terminal, SSP screen and Dazzler change over
together in V1. The old terminal is already gone, so between V0 and V1 the branch
has no video terminal, and the lanes that instantiate it do not run. V1 is
developed in simulation without waiting for the V0 hardware check.

| # | Contents | Done when |
|---|---|---|
| V0 (**done**, confirmed on a 1080p monitor 2026-12-23) | `vt_timing` with a test pattern, on a branch | the MiSTer shows a sharp 960×540 picture at 1080p, with working OSD and scaler |
| V1 (**done**; RomWBW, CP/M and the SSP screen switch and Turbo Pascal confirmed on hardware 2026-12-23) | Core at 80×25: ACIA, keyboard, full parser, §6.2–6.6 less the items listed for later milestones, replies, profiles; SSP screen; Dazzler moved | the regressions and existing lanes pass, and RomWBW, CP/M and the monitor work on hardware |
| V2 (**done**, confirmed on hardware 2026-12-23; `vttest` menus 1, 2 and 8 checked in simulation) | 132 columns, 24 and 27 rows, size control, OSD page (Backspace Key included) | `vttest` cursor and screen tests pass in both widths |
| V3 (**done**; `sim/vt220/run_programs.py` compares vim, less, man, top, dialog, emacs and tmux with tmux's own screen, and `vttest` menus 3 and 11.1.3 pass, 2026-12-23; `vttest` menu 3 confirmed on hardware 2026-12-23) | Alternate page, UTF-8, DEC character sets | full-screen Linux programs run with `TERM=vt220` and `xterm-256color` |
| V4 (**done**; double-size lines and bell confirmed on hardware 2026-12-23) | Double-size lines, bell, terminfo entries | `vttest` double-size tests pass |
| V5 (**done**, confirmed on hardware 2026-12-23) | Title line with 16 indicators (§16) | titles and indicators are right in simulation and on hardware |
| V6 (**done**, confirmed on hardware 2026-12-25) | Scrollback (§17) | it agrees with the model in directed and random tests |

**Documents to update** as behaviour changes: `USER.md` §6.1 and the OSD table,
`HARDWARE.md` (terminal section, with the sequence tables from §6),
`doc/DAZZLER.md` §3, §11 and §12, `doc/OVERVIEW.md`, `README.md` credits,
`doc/ARCHITECTURE.md`, `AGENTS.md`, and `REQUIREMENTS.md` item 11.

### Risks

- **`CE_PIXEL` at 1 with a 50 MHz `CLK_VIDEO`** is new for this core. Settled by V0.
- **7-pixel characters** at 132 columns are small. Judge legibility on a real
  display in V2.
- **Block RAM at 80%** may cost routing slack on the HDMI clock. The first
  fallback is to drop the alternate page, which saves 14 blocks.

### Decisions

| Question | Decided |
|---|---|
| Logic use | No limit while the device has room; watch block RAM and timing instead. |
| Default rows | 25, as today. 24 (the exact VT220 page) and 27 are options. |
| Default profile | PC ANSI, so CP/M software behaves as now. |
| Double-size lines | Included, in V4. |
| Machine reset | A full power-up reset: OSD settings restored, screen cleared. |
| Glyphs | The 424 of the character sets plus 18 typographic characters. |
| Delete key | Always `7F`, not the VT220's `CSI 3 ~`. |
| Backspace key | `08` or `7F`, chosen in the OSD; `08` is the default. |

## 15. References

- *VT220 Programmer Reference Manual*, <https://vt100.net/docs/vt220-rm/>
- Paul Williams, *A parser for DEC's ANSI-compatible video terminals*,
  <https://vt100.net/emu/dec_ansi_parser>
- *XTerm Control Sequences*,
  <https://invisible-island.net/xterm/ctlseqs/ctlseqs.html>
- Markus Kuhn, *Unicode fonts and tools for X11* (misc-fixed BDF fonts),
  <https://www.cl.cam.ac.uk/~mgk25/ucs-fonts.html>
- `vttest`, <https://invisible-island.net/vttest/>

## 16. The title line

One 20-line row at the top of the picture: a title on the left, 16 indicators on the
right. It belongs to `vt_display`, not to a terminal core, so it is the same for the
Z-80 terminal, the Dazzler and the SSP monitor, and no program can scroll, erase or
overwrite it.

### 16.1 Place

| Terminal rows chosen | Rows with the title line | Lines used |
|---|---|---|
| 25 | 25 | title 0–19, text 20–519 |
| 24 | 24 | title 0–19, text 30–509 |
| 27 | **26** | title 0–19, text 20–539 |

- OSD item **Title Line** (Terminal page): On (default), Off; status bit 7. Off gives
  the picture of §2.3 and §2.4.
- While the line is on, a request for 27 rows, from the OSD or the host, gives 26, and
  the host is told 26. `CSI 26 t` is accepted only then.
- Turning it on with 27 rows on the screen, or off with 26, changes the size and so
  clears the screen. With 24 or 25 rows nothing is cleared.
- The Dazzler's box moves from y 14–525 to **24–535**. Its end-of-frame pulse keeps its
  length and follows the box.
- The line is always drawn in 12×20 characters, whatever the terminal's width.
- Background `#303030`, text `#D0D0D0`.

### 16.2 Titles

Each page has its own title; the line shows that of the page on display.

| Sequence | Accepted on | Sets the title of |
|---|---|---|
| `OSC 0 ; text`, `OSC 2 ; text` | Z-80 terminal | the Z-80 terminal |
| | SSP monitor's screen | the SSP monitor |
| `OSC 1976 ; text` | Z-80 terminal | the Dazzler |

- The string ends with BEL or ST. The new title appears whole, at the end; a string
  abandoned by CAN, SUB, another escape sequence or the 4,096-byte limit changes nothing.
- Up to **60** characters are shown and the rest is dropped.
- Text is UTF-8 in UTF-8 mode; otherwise codes from 80 are CP437 characters in the PC
  profile and DEC Supplemental ones in the VT220 profile. The selected character sets do
  not apply. Control characters are left out.
- An empty text brings back the page's name: `Z-80 Terminal`, `Dazzler` or
  `SSP Monitor`. RIS and a machine reset do the same: on the Z-80 terminal for the first
  two, on the SSP monitor's screen for the third.
- OSC 1 (icon name) and all other numbers are discarded as before.
- The bitmap graphics page is always called `Graphics`. At 320×180 it covers the title
  line. The 4014's page is always called `Tektronix 4014`.
- 1976, the Dazzler's year, is not used by xterm or, as far as known, others.

### 16.3 Indicators

- Numbered 0 to 15 **from the right**, so that a byte reads in its usual order.
- Each shows one position of the front panel's capture chain
  (`doc/SIGNAL-CAPTURES.md`), chosen by software. After a reset, 0 to 7 show bits 0 to 7
  of port `$FF`; 8 to 11 show the cache's write misses, write hits, read misses and read
  hits (positions 303 to 300); 12 to 15 are not assigned.
- An indicator set to a position outside the chain (384 and up) is not drawn.
- Its brightness is the signal's duty cycle through the panel's current lamp model
  (Snapshot, LED, Incandescent). Panel profiles, framebuffer mode and panel brightness
  do not affect it. A square-root curve then allows for the monitor's gamma, so that a
  signal on half the time looks about as bright as an LED would.
- Red lamps 10 pixels across, on a 12-pixel pitch, with 6 pixels between groups of
  four.

| Port | R/W | Function |
|---|---|---|
| `$A8` | R/W | indicator number, 0–15; 0 after a reset |
| `$A9` | R/W | chain position of that indicator, bits 7:0 |
| `$AA` | R/W | the same, bits 9:8. A write then moves on to the next indicator, after 15 to 0 |
| `$AB`–`$AF` | | reserved, read 0 |

### 16.4 Implementation

- `vt_render` draws the line as one more row, with cells from `vt_title` instead of the
  core, so it needs no second font or palette.
- `vt_title` holds two copies of each title; the core fills the one not shown and then
  swaps them. It uses logic memory, not block RAM.
- `vt_lamps` draws the indicators, 9 clocks after the raster position like every other
  source.
- `FrontPanel_Subsystem` computes 16 more light levels after the LED string's 256.

## 17. Scrollback

The Z-80 terminal's lines are in the board's DDR3 memory ([`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md)), the
monitor's on the chip.

### 17.1 Behaviour

- Each core keeps the lines that leave the top of its main page: **458** in the Z-80 terminal, at 80 and at 132
  columns, and **48** in the SSP monitor's screen.
- A line is kept when a scroll up, by a line feed, wrapping, `ESC D`, `ESC E` or `CSI S`,
  moves it out of a region that starts at row 1, whatever the bottom margin is. `CSI M`
  does not keep lines, and neither does the alternate page.
- Keys, on the keyboard of the terminal shown; they are not sent to the host:

| Key | View |
|---|---|
| Shift-Page Up, Shift-Page Down | half the rows of the screen, rounded down |
| Shift-Up, Shift-Down | one line |
| Ctrl-Shift-Page Up, Ctrl-Shift-Page Down | the oldest line, the live screen |

- Any other key that sends something ends the view and is sent. With Alt or Ctrl
  as well, the keys in the first two rows are sent as before, except for the two in the last.
- Output goes on while the view is back. The view follows the lines it shows; at the oldest
  line it stays where it is and the lines move on.
- The title line shows `Scrolled back nnn lines` in place of the title; the cursor is hidden.
- `CSI 3 J`, RIS, the core's reset and any change of size forget the lines. `CSI 2 J` and
  DECSTR do not. Switching to the alternate page ends the view and keeps the lines.

### 17.2 Implementation

- No cell is copied. A scroll exchanges the row of cells that leaves the page for the oldest
  one of the scrollback, which is then cleared for the new line. The rows of the scrollback
  are listed in a ring (`ring`) of entries like those of the row map: 512 in a block RAM for the Z-80's terminal, 64 in
  logic memory for the monitor's.
- **Z-80's terminal:** 512 rows of 256 cells in DDR3, whatever the width: 54 for the two pages and 458 of scrollback.
- **Monitor's screen:** 25 rows and one page: 73 rows of 80 cells, packed, in block RAM.
- The renderer asks for screen rows. Rows less than the number of lines scrolled back come
  from the ring, the others from the row map, shifted down.
- `CSI 3 J` and the count of kept lines only change registers; old lines are not
  cleared until their row is used again.
