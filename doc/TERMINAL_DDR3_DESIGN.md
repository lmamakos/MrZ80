# Video terminal: text and scrollback in DDR3, design

**Status:** S1 and S2 are built, and passed their tests on the board (§8.1, §8.2; owner, 2027-01-01): the text is in DDR3,
with 458 saved lines.

Companions: [`TERMINAL_DESIGN.md`](TERMINAL_DESIGN.md) (the terminal as it is) and
[`TEK4014_DESIGN.md`](TEK4014_DESIGN.md) (the DDR3 port, §5.3, and what was measured with it, §7.2).
*(est.)* marks an estimate.

## 1. Summary

The Z-80 terminal's characters move from block RAM to the board's DDR3 memory: both pages and the
scrollback. The display reads each row of text a row ahead into a small buffer. The SSP monitor's
own screen stays in block RAM.

| | Before | With this design |
|---|---|---|
| Lines of scrollback, 80 columns | 48 | 458 |
| Lines of scrollback, 132 columns | 8 | 458 |
| Block RAM for the Z-80 terminal's cells | 32 | 4 |
| Block RAM free in the whole device | 32 of 553 | 60 *(est.)* |

458 lines are 18 screens of 25 rows. The request was for at least 4 screens in either width.

### 1.1 Requirements

| # | Requirement |
|---|---|
| L1 | The Z-80 terminal keeps at least 4 screens of scrollback in both widths, with all attributes, colors and line sizes. |
| L2 | What a program sees does not change: every sequence, reply and key but those of §2 works as before. |
| L3 | The terminal keeps up with the fastest Z-80 program, which sends a byte about every 6 µs *(est.)*. |
| L4 | The SSP monitor's screen does not use the DDR3, and its behavior does not change, but for the two new keys of §2. |
| L5 | If the DDR3 does not answer, the Z-80 is not held up, and the screen says what is wrong. |
| L6 | The 4014 keeps its speed and its picture. Its rows are never late because of the text. |
| L7 | Saved lines may be lost at any change of size. |
| L8 | `sys/` is not modified. |
| L9 | The DDR3 port can take more users later without being changed (§13). |

### 1.2 Not included

- The SSP monitor's screen and the TMS9918A. Both are for a later investigation (§13).
- Scrollback for the alternate page (`CSI ? 1049 h`). It has none today either.
- Keeping saved lines when the width changes, searching them, and copying text from them.

## 2. For the user

| Key | View | |
|---|---|---|
| Shift-Page Up, Shift-Page Down | half a screen back, forward | as today |
| Shift-Up, Shift-Down | a line back, forward | as today |
| Ctrl-Shift-Page Up | the oldest line | new |
| Ctrl-Shift-Page Down | the live screen | new |
| any other key that sends something | the live screen; the key is sent | as today |

- The two new combinations are no longer sent to the host. They were `CSI 5 ; 6 ~` and
  `CSI 6 ; 6 ~`; `terminfo/mrz80.ti` does not declare them. While the 4014 is shown they do nothing.
- The title line says `Scrolled back 458 lines`, with up to three digits.
- **Saved lines are forgotten** by any change of size (80 or 132 columns, the number of rows, and with
  27 rows also by showing or hiding the title line), by `CSI 3 J`, by RIS and by a reset. This is as today.
- **If the DDR3 does not answer,** the title line says `DDR3 memory does not answer`, and the text area is
  black. Programs go on running. The serial consoles and the SSP monitor's screen work.

## 3. Memory

| Address | Contents |
|---|---|
| `$30000000`–`$301FFFFF` | the 4014's picture, as today |
| `$30200000`–`$302FFFFF` | this design: 512 rows of 2,048 bytes |
| `$30300000`–`$3FFFFFFF` | free, 253 MB |

- **A cell** is a 64-bit word: the 40 bits of `TERMINAL_DESIGN.md` §12.2 in bits 39:0, and 0 above them.
- **A row** has room for 256 cells, in both widths. Its address is made by putting numbers side by
  side, without the multiplications by 80 and 132 of today:

  `word address (24:0) = "0000001" & "0" & row (8:0) & column (7:0)`

- **Rows:** 2 pages of 27 use 54, which leaves 458 for the scrollback in both widths.

## 4. Hardware

```
 host bytes ─► vt_core ──cells──► vt_text ──queue──► ddr3_port ──► DDR3
               row map, ◄─room──   edited row ◄──┐      ▲  │
               scrollback list     2 rows for  ◄─┴──────┼──┘
                    ▲              the display          │
                    └─row wanted─── │                tek4014
                                    ▼
                                vt_render (one cell per character, as today)
```

### 4.1 Blocks

| Block | Place | Does |
|---|---|---|
| `vt_text`, new | `Components/VT220/vt_text.vhd`, inside `vt_core` | everything between the terminal and the DDR3: the queue of writes, the edited row, the two rows for the display |
| `vt_core` | as today | parser, executor, row map, list of saved lines. It no longer contains the cells, unless the generic `ON_CHIP` is set |
| `ddr3_port` | moves from `tek4014` up to `MrZ80.sv` | serves the text and the 4014 |

- **`ON_CHIP`** keeps today's memory for the SSP monitor's screen, which has 80 columns only. Everything for
  132 columns goes from that variant.
- **The way from the cells to the renderer stays as it is:** `r_cell` still follows `r_req` by a clock, and
  `r_base` follows `r_row` by two. Only what is behind them changes.

### 4.2 Writing

- Every cell that `vt_core` writes goes into a **queue of 32**, and from there to the port as single words
  (rule P4 of the 4014's design). The queue is in logic memory.
- `room` is high while at least 8 places are free. The states that write (`S_PUT`, `S_FILL3`, `S_WIPE`, the copy)
  wait for it. Nothing else in the executor has to know about the DDR3.
- A character therefore takes as long as today. Clearing and scrolling take the time of §5.

### 4.3 The edited row

Only two operations read cells: shifting part of a row (ICH, DCH, insert mode) and the selective erases
(DECSED, DECSEL). They use a copy of one row in block RAM.

- The copy has the number of its row. If another row is needed, `vt_text` waits until the queue is empty and its
  last word has been accepted, then reads the whole row, 80 or 132 words.
- **Every cell that is written to the same row is written to the copy too.** So it stays right, and typing in
  insert mode reads the DDR3 only once for each row.
- The copy's row number is a physical one. Scrolling, IL and DL change the row map, not the copy.
- **Order:** this is the only read that must see the writes before it. The port does one command after
  the other. Of the controller behind it, Intel's manual says that operations on the same bank and row are
  performed in order. The board test of S1 checks it (§8.1).

### 4.4 Rows for the display

There are two buffers of a row each, one for the even and one for the odd rows of the screen.

- **When `r_row` becomes 0**, rows 0 and 1 are read. **When it becomes n**, row n + 1 is read, while row n is shown.
- `vt_render` has to set its row to 0 at raster line 600, where it samples the size of the screen, and not
  just before the first row as today. It must then count rows only while it is on one. This has
  been tried (§10).
- **Time for it:** 20 raster lines, 500 µs, for a row; 1,675 µs or more for the first two. The longest read of 130
  words took 5.3 µs on the board, under load.
- The map entry is looked up once, when the read begins, and gives the line size too. So a row's cells
  and size always belong together.
- **What changes on the screen:** a row is read at most 500 µs before it is shown, and the first two rows at most
  3 ms before. A character written in between appears a frame later, 17 ms. The cursor is drawn at once, as today.
- **A row that is late** shows what its buffer held before, for one frame. A counter in simulation must
  stay at 0.
- **The first frame after the core is loaded** has no last row before it, so rows 0 and 1 are not read for it. They are
  black, or as they were at the start, for 17 ms.
- The rows are read whichever page is shown, so that the text is there at once when it is wanted. This costs 1.0 MB/s at
  80×25 and 1.7 at 132×27.

### 4.5 Row map and scrollback

The method stays: a scroll exchanges the row that leaves the page for the oldest row of the scrollback, and no
cell is copied.

- Row numbers get 9 bits, so an entry has 11 with the line size.
- **The list of saved lines** has 512 entries in one M10K, not 64 in logic memory. It has one port for
  reading. The display uses it for one clock when it begins with a row. Otherwise it keeps the
  oldest entry at hand, which the next scroll needs. If both come in the same clock, the scroll waits for one.
- At a change of size, 458 entries are written, in 9 µs. Only the 54 rows of the two pages are cleared, and only the
  80 or 132 columns in use. The others are cleared when their turn comes, as today.
- `view` and `h_count` get 9 bits, and so does `d_view` to `vt_title`, which turns it into decimal digits
  whenever it changes.

### 4.6 Reset, and no answer

| Event | What happens |
|---|---|
| The framework's RESET (core start) | `ddr3_port` starts nothing until 1.3 ms after it. Reads are forgotten and the copy of the edited row is invalid. The machine is reset as well, and the terminal clears both pages as soon as the port is ready. Until then the text area is black, because the memory contains what was there before |
| A machine reset | `vt_text` is not reset: it finishes its read and its queue (rule P6). `vt_core` waits for that, then clears both pages |
| No progress for 100 ms | The terminal goes on without its memory: it takes bytes and obeys them, writes are dropped, and the edited row reads as blanks. So a program that waits for status bit 1 is never held up. The title line says what is wrong. This stays until a machine reset, and after that only if the port has answered |

Until now a core that did not use the 4014 never touched the DDR3 (K6 there). From now on every start does.
The 4014's test of loading the core 20 times in the middle of heavy traffic is the reason to trust this;
S1 repeats it.

### 4.7 The DDR3 port

`ddr3_port` is not changed. It gets three readers and two writers, in this order:

| | Reader | Writer |
|---|---|---|
| 0 | text: a row for the display, or else the edited row | text |
| 1 | the 4014's rows | the 4014 |
| 2 | the 4014's aging and write-through | |

- **For the 4014:** its rows can wait 14 µs each, and 32 µs once. A text row takes its turn for 5.3 µs at the worst,
  once in 500 µs. When the 4014 is shown while bytes still go to the text (Shift-Home), the edited row
  can add one more such read before a row of the 4014. Both together are 10.6 µs.
- **Load** while the 4014 is shown: 62 MB/s for its rows and at most 1.7 for the text, of 400.

### 4.8 Changes to files

| File | Change |
|---|---|
| `Components/VT220/vt_text.vhd` | new |
| `Components/VT220/vt_core.vhd` | the cells through `vt_text` or, with `ON_CHIP`, as today; 9-bit rows; waiting for `room`; S2: the list, the view, the two keys |
| `Components/VT220/vt_render.vhd` | the row is 0 from raster line 600 |
| `Components/VT220/vt_title.vhd`, `vt_display.vhd` | three digits; the message of §4.6; `disp` is 3 bits wider |
| `Components/TEK4014/tek4014.vhd` | ports for two readers and a writer in place of `DDRAM_*` |
| `MicrocomputerZ80CPM.vhd`, `sim/MicrocomputerZ80CPM_sim.vhd` | the terminal's memory port is passed through |
| `MrZ80.sv` | `ddr3_port`, and the connections |
| `ssp/rtl/ssp_vdu.vhd` | `ON_CHIP` |
| `MrZ80.qsf` and the `sim/run_*.sh` that use the real terminal | the new file |
| `sim/behav_vt_core.vhd` | the new ports |

## 5. Speed

| Operation, in µs | In block RAM | Normal | Under load |
|---|---|---|---|
| Character | 0.04 | 0.04 | 0.04 |
| Scroll by a line, 80 columns | 1.6 | 2.2 | 3.6 |
| Scroll by a line, 132 columns | 2.6 | 3.3 | 6.4 |
| Insert a character at the left edge, 80 columns | about 2 | 1.8 | 3.5 |
| The same, 132 columns | about 3 | 2.8 | 4.7 |
| The same if another row was edited before, 80 columns | about 2 | 4.0 | 7.8 |
| The same if another row was edited before, 132 columns | about 3 | 6.1 | 12.2 |
| Clear a page of 80×25 | 40 | 42 | 82 |
| Clear a page of 132×27 | 71 | 79 | 154 |
| Selective erase of a page of 80×25 | about 50 | 94 | 182 |
| Selective erase of a page of 132×27 | about 80 | 168 | 300 |
| RIS, 80 columns | 143 | 97 | 187 |
| RIS, 132 columns | 143 | 159 | 311 |

- These times come from the simulation with the real `ddr3_port` (`sim/vt220/tb_text.cpp`), not from the board. **Normal**
  has random waits of 5 to 25 clocks. **Under load** is the worst that the board test of the 4014 measured in an
  hour, all the time: 95 clocks before every read, and 2.17 clocks for each word written.
- **L3 holds:** a line feed is done before the next byte can come, even at 132 columns and under load. Longer
  operations take several bytes to ask for, and the 1,024 bytes of the display buffer take up
  what comes meanwhile.
- The one case that can fall behind is a program that inserts single characters in a different row of 132 columns
  every time. The buffer fills, and the program waits at status bit 1, as with any slow terminal.

`TERMINAL_DESIGN.md` §4 has limits for these times. They change in S1:

| Operation | Limit there | New |
|---|---|---|
| Insert mode, and scrolling by a line | 4 µs | 6 µs |
| Insert mode, first character in a row | 4 µs | 12 µs |
| Clear one page, or any other sequence | 100 µs | 160 µs; selective erase 320 µs |
| Size change and RIS | 200 µs | 320 µs |

Under load each of them may take a fifth more.

## 6. Cost

| | M10K |
|---|---|
| Cells of the Z-80 terminal, today | −32 |
| Two rows for the display | +2 |
| The edited row | +1 |
| The list of saved lines (S2) | +1 |
| **Change** | **−28** |
| **Whole device** | **521 → 493 of 553** |

- **S1 as built:** 492 blocks, 29 fewer than before, and 31,143 ALMs, about 300 fewer (74 % of the device, after 75). The
  number of DSP blocks is the same, 54. No slack is negative.
- **S2 as built:** 493 blocks, one more for the list, and 31,165 ALMs (74 %). No slack is negative with `SEED` 7. With 5 the HDMI clock
  missed its time by 0.250 ns, and with 6 the 50 MHz clock by 0.039 ns, each in one corner at -40 °C.
- 60 free blocks are enough to double the SSP's RAM to 128 KB, which takes 32 (`SSP_STATUS.md`, "More RAM
  later"), and leave 28. Today that would take every free block.

## 7. Why it is done this way

| Alternative | Why not |
|---|---|
| Four screens of scrollback in block RAM | 84 blocks at 132 columns; 32 are used and 32 are free |
| The screens in block RAM, only saved lines and the alternate page in DDR3 | It frees 30 blocks, as much as this design, if the monitor's scrollback moves as well. But lines have to be copied as they leave the screen, and whole pages when a program switches them, so there are two memories and two ways to display. Its advantage is that both screens work without the DDR3; here only the monitor's does |
| Reading a row again for each of its 20 raster lines | New characters would appear up to 17 ms sooner now and then. It takes 42 MB/s, and a row has 25 µs to arrive, not 500 |
| Marking rows as blank, not clearing them | Scrolling would cost nothing, but each write to such a row would have to clear the rest first. The time is not needed |
| 970 saved lines | One block more. The layout has room for it: a tenth bit for rows, and 2 MB |
| Cells of 5 bytes, 8 of them in 5 words | Clearing would take 5/8 of the time. But a character could lie across two words, and every start and end of a stretch would be a special case |

## 8. Milestones

Each one leaves a core that works and can stay as it is.

| # | Contents | Done when |
|---|---|---|
| **S1** | The text in DDR3, behavior as today, still with 48 and 8 saved lines: `vt_text`, the shared port, §4.6. The boot image `textmem` (§8.1) | the tests of §9 pass, with the same expectations as today but for the times; `make -C sim tek4014` and `terminal` pass; a full build has no negative slack; the board test of §8.1 is passed |
| **S2** | 458 lines in both widths, the two keys, the title's digits. The user documents | the new tests of §9 pass; the board test of §8.2 is passed; `USER.md`, `HARDWARE.md`, `doc/OVERVIEW.md`, `TERMINAL_DESIGN.md` (§4, §12, §17), `TEK4014_DESIGN.md` (K5 to K7, §5.3, §5.7) and `AGENTS.md` say what is true now |

S1 keeps the old number of lines on purpose: the same tests then compare the old memory with the new one.

### 8.1 The board test of S1

`testing/textmem.asm` is a boot image, `diags/textmem.bin`, that shows mistakes of the memory. It runs in both
widths, with a key for the next step:

- **Scrolling:** numbered lines at full speed. Each line's characters and colors follow from its number, so a wrong or
  old cell stands out. It stops every 500 lines.
- **Editing:** a table whose rows get new characters and then at once an insertion, while the copy of §4.3 holds another
  row. So each insertion has to read what was written just before. The finished table is always the same.
- **Erasing:** a protected frame is left alone by a selective erase, 100 times.
- **L** repeats all steps in both widths until a key is pressed. That is for the test under load. It starts by itself a few
  seconds after the program is loaded, if no key comes: for step 6.

| Step | What |
|---|---|
| 1 | `textmem.bin`, all steps, 80 and 132 columns |
| 2 | `textmem.bin`, **L**, for 15 minutes with the load of the 4014's test: `sha256sum` in a loop on both processors, files copied over the network, the OSD opened now and then |
| 3 | RomWBW on the video terminal: a long `DIR`, an editor, both widths, 24, 25 and 27 rows, with and without the title line |
| 4 | `TEKDEMO`, and **Shift-Home** between picture and text: both are as they were |
| 5 | **Enter SSP Monitor** with **SSP Console: Video** while text is scrolling, and back |
| 6 | This core with `textmem.bin` and the menu loaded in turn 20 times, each time long enough for **L** to start by itself: the terminal comes up each time |

### 8.2 The board test of S2

1. `textmem.bin`, key **1**: 500 numbered lines. While it says `Any key`, press **Ctrl-Shift-Page Up**: line `0019` is at the
   top, and the title line says `Scrolled back 458 lines`. **Ctrl-Shift-Page Down** shows the live screen. Then **W**, for
   132 columns, and the same again.
2. Colors, underlining and double-size lines in the saved lines are as they were.
3. Output goes on while the view is back, and the view stays on its lines.
4. A change between 80 and 132 columns forgets the saved lines and leaves no trace of them.

## 9. Tests

A model of the port's client side in VHDL, `sim/vt220/ddr3_client.vhd`, answers `vt_core` in the GHDL benches. Three
settings: no waits; random waits like those of `sim/tek4014/ddr3.h`; and the worst that was measured, 95 clocks
for every read and a write every third clock. Its memory starts with random contents.

GHDL is too slow for all cases at all settings. So they run under Verilator, on a bench with the real `ddr3_port`, the
framework's terminator and the strict model of `sim/tek4014/ddr3.h` (`sim/vt220/tb_text.sv`, `tb_text.cpp`). It has a
fourth setting: waits up to 600 clocks, with pauses of 200. In half of the runs the display reads a row every 200 to
1,700 clocks, far more often than on the screen. GHDL runs a share of the cases, because it
notices numbers out of range.

| Test | Checks | From |
|---|---|---|
| All cases of `sim/vt220/test_core.py`, scripted and random, at all three settings | cells, sizes, cursor, replies and titles against `vtmodel.py`, as today. The limits for the times are those of §5 | S1 |
| Its job `ssp` | the monitor's screen with `ON_CHIP`: unchanged | S1 |
| Pictures | whole frames through `vt_display`, as today; no late row. Two screens are recorded in their second frame, where the renderer comes from its last row as on the machine | S1 |
| Late rows | with reads of 600 µs the late rows are counted, and the picture is right again one frame after the reads are fast | S1 |
| The edited row | insert mode, ICH, DCH and selective erase with scrolling, IL and DL in between; the copy is equal to the memory after every sequence | S1 |
| Resets | a machine reset and the framework's RESET at random moments: afterwards the screen is that of the model, and the strict DDR3 model sees no broken rule | S1 |
| No answer | the DDR3 stops at a random moment: bytes are taken, keys and replies work, the title line says it; a reset brings the terminal back once the memory answers | S1 |
| With the 4014 | `sim/run_tek4014.sh`: `vt_core` and `tek4014` at one port, behind the framework's own terminator. Both pictures, and no late row in either | S1 |
| The boot image | `testing/test_textmem.py` runs `textmem.bin` in an emulator with `vtmodel.py` as its terminal and checks the final screens of each step | S1 |
| Registers, keyboard and the whole computer | `run_terminal.sh`, `run_integ_core.sh` and the part `sys` of `run_tek4014.sh` get the VHDL model, and pass as today | S1 |
| Long scrollback | 458 lines in both widths; more than 1,000 lines, so that the list goes round twice; view at the oldest line while lines arrive; `CSI 3 J`; the two keys, also with the 4014 shown; changes of size | S2 |
| Title | 1, 9, 10, 99, 100 and 458 lines | S2 |
| The list, job `list` | 20,000 lines at a time with the view far back: every row that appears is the right one | S2 |
| The board test | `testing/test_textmem.py` goes back 458 lines after step 1, in both widths, and expects line `0019` | S2 |

- **Each new rule is broken on purpose once:** the test that is meant to catch it must fail. Candidates are a copy that misses a write,
  a read before the queue is empty, a missing `room`, and a list that is one entry short.
- `sim/tek4014/tb_tek.sv` stops `vt_core`'s clock while the 4014 is shown, to save time. It still does, but the clock
  runs again for each row that the display wants, and as long as there is traffic for the text.
- The ten lanes that run long Z-80 programs use the stand-in `behav_vt_core.vhd` and are not affected.

## 10. What was checked

| Fact | How |
|---|---|
| 32, 23 and 521 blocks | the fitter report of 2027-01-01 |
| Only ICH, DCH, insert mode and the selective erases read cells | `vt_core.vhd`: `rd_go` is set in the states `S_COPY` and `S_FILL3` only |
| The times for waits, rows and writes | `TEK4014_DESIGN.md` §7.2, measured on the board |
| The row may be set to 0 at raster line 600 | a copy of `vt_render.vhd` with this change: all 25 pictures of `sim/vt220/test_picture.py` are right, with 24, 25, 26 and 27 rows, both widths, the title line and the other pages |
| The 4014's rows are in time beside the text (§4.7) | a small model of the port: 3 s of both pictures, while a program inserts a character in another row of 132 all the time. No row of either is late, with the waits of the board test, and not even if every read takes 5.7 µs to begin, three times the longest wait measured |
| Operations on one address stay in order | Intel, [Command and Data Reordering](https://www.intel.com/content/www/us/en/docs/programmable/683126/21-2/command-and-data-reordering.html): same bank and row in order. It does not speak about the port in front of the controller, so the board decides |

Not checked: a read of 132 words on the board. 130 worked there, and the N64 core reads 176 and 255.

## 11. Risks

- **The main console depends on the DDR3.** It worked without a fault in the 4014's hour of testing and 20 core
  loads, on one board. The serial consoles and the monitor's screen remain.
- **Two variants of the cell memory** in `vt_core`, as long as the monitor's screen stays on chip. Its job in the test
  lane covers the other one.
- **The 4014 is touched again**, where its port is concerned. Its lane and board test are repeated in S1.
- **HDMI timing** changes with every placement. A new `SEED` may be needed, as before.

## 12. Questions for the owner

| # | Question | Proposed |
|---|---|---|
| 1 | The Z-80's text depends on the DDR3? | yes; chosen 2027-01-01 |
| 2 | The SSP monitor's screen stays on chip? | yes; chosen 2027-01-01. Moving it is for later (§13) |
| 3 | 458 saved lines? | yes; chosen 2027-01-01 |
| 4 | Ctrl-Shift-Page Up and Ctrl-Shift-Page Down for the oldest line and the live screen? | yes |
| 5 | Saved lines are forgotten at every change of size, also of the number of rows? | yes, as today |

S1 needs no more answers. Questions 4 and 5 are for S2.

## 13. Later: everything that shares the display and the DDR3

Nothing here is built or decided. All of these share one display connector, `vt_display` shows one at a time, and
the DDR3 port serves them all. They were looked at together on 2027-01-01, on paper: from the RTL, the fitter's report of
2027-01-01 (493 of 553 M10K used) and the times of `TEK4014_DESIGN.md` §7.2. Nothing was simulated, and the block counts
for new parts are estimates.

| Display | Its memory today | If it moved to DDR3 |
|---|---|---|
| Bitmap page | the 64 KB on-chip RAM, 64 M10K, which the Z-80 uses as ordinary memory | frees about 46, and the TMS9918A gets a memory of its own (§13.1) |
| SSP monitor's screen | 23 M10K of its own | frees about 21. It would use `vt_text` as it is, and `ON_CHIP` could go. But it is the tool for the time when something else does not work: is the serial console enough then? |
| Dazzler | 2 M10K of its own | frees 2 (§13.2) |
| TMS9918A | the last 16 KB of the on-chip RAM, page 8195, and 1 M10K for its line buffers | frees none, and needs about 2 more (§13.3) |

**Recommendation:** leave them all where they are until something needs the blocks. The 60 that are free are enough for
the largest known wish, 128 KB of RAM for the SSP, which takes 32 (§6). If more are needed, the bitmap page comes first.

What this design does for it:

- `ddr3_port` is in `MrZ80.sv`, not inside one of its users. Another user is another reader and writer there.
- `$30300000`–`$3FFFFFFF` is free, 253 MB.
- Only the display that is shown needs its rows in time. So one set of row buffers could serve them all one day,
  in `vt_display`.

### 13.1 The bitmap page

- **For the display:** the rows come from DDR3, 320 bytes or 40 words in one read. A row is shown for 50 µs
  (320×200) or 75 µs (320×180). A whole read of 130 words took at most 5.3 µs. Two rows of buffer, about 2 M10K, as for
  the text. 3.8 MB/s.
- **For the Z-80:** pages 8192 to 8195 become 64 KB of SDRAM, with its cache. Every write to them goes to the DDR3 as well,
  through a queue; reads never do. This is what the Dazzler does today with its own buffer. If the queue is full, the Z-80 waits.
- **The TMS9918A** gets 16 KB of its own on the chip, 16 M10K. `tms9918.vhd` stays as it is, and the arbiter for the RAM's
  second port goes.
- **Blocks:** 64 − 16 − 2 = 46. With the TMS9918A in DDR3 as well (§13.3) it would be about 60.

The price:

- The 64 KB without wait states are gone, and **Boot Load Target: Block RAM** with them.
- 64 KB of the SDRAM have to be set aside. All 128 MB are in the memory map today.
- The Z-80 can no longer reach the TMS9918A's memory through the MMU. In return the two devices no longer overwrite each other.
- Several simulations run their program from the on-chip RAM and watch its write bus (`sim/tb_bitmap.asm`, `sim/tb_tms9918.asm`,
  `sim/tb_integ_core.asm`, `sim/tek4014/tek_sys.asm` and others). So do `testing/backtoback.asm` and the reference run of
  `testing/sdramstress.asm`.

To find out: where the 64 KB of SDRAM go; how long the queue must be, since `PUSH` writes two bytes in 11 T-states.

### 13.2 The Dazzler

- It already copies the Z-80's writes into its buffer and never reads memory, so only the buffer's place changes: writes go
  through a queue to 2 KB of DDR3.
- A row of cells is at most 32 bytes, 4 words, and is shown for 200 µs or more. Two rows fit in logic memory. 0.1 MB/s.
- The 2 KB have to be cleared when the core starts, because the DDR3 then holds what was there before.
- Without DDR3, logic memory could hold the buffer, too: about 26 MLABs, 260 ALMs, for the same 2 blocks.

### 13.3 The TMS9918A

- **Why not as today:** `vdp18` needs a byte every 14 clocks, 0.28 µs, and where it reads next depends on the last
  one: the name of a character, then its pattern and color, then the sprites. The DDR3 may take 1.9 µs to answer.
- **What would work:** a row of characters prepared ahead. All 8 lines of a character's pattern are in one 64-bit word, so
  Graphics II, the mode that needs most, takes this for 8 lines, which are shown for 400 µs:

| | Reads |
|---|---|
| The row of names, 4 words in one read | 1 |
| Patterns and colors of 32 characters, 1 word each | 64 |
| The sprite table for each line, 16 words in one read | 8 |
| Patterns of 4 sprites for each line, 2 words each | 64 |
| **Together** | **137** |

- If each of them took the 1.9 µs that was the longest in an hour, this would be 260 µs. About 3 MB/s.
- So `vdp18_ctrl`, `_addr_mux` and the reading part of `_pattern` and `_sprite` would have to be written anew. Two rows of patterns and
  colors take about 2 M10K.
- **Programs would notice:** a change of the memory in the middle of a frame shows a row of characters later. Reading through port
  `$98` needs the next byte 50 clocks after the last one with `INIR`, and a read may take 95 clocks. So 8 bytes have to be read
  ahead, and the Z-80 has to wait for the first ones after a new address. Today it never waits.
- It saves something only after §13.1: about 14 of the 16 M10K.

## 14. References

- Intel, *Cyclone V Hard Processor System Technical Reference Manual* (683126), SDRAM Controller Subsystem:
  [Command and Data Reordering](https://www.intel.com/content/www/us/en/docs/programmable/683126/21-2/command-and-data-reordering.html),
  [Single-Port Controller](https://www.intel.co.uk/content/www/us/en/docs/programmable/683126/21-2/single-port-controller.html)
- The sources about the MiSTer's DDR3 port: `TEK4014_DESIGN.md` §12
