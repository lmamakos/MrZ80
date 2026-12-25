# Front Panel Subsystem

A WS2812/SK6812 "blinkenlights" front panel for the MrZ80 core: 256 RGB
LEDs driven from a single FPGA pin, mirroring live CPU state — data and
address buses, plus every register of the T80, including shadow banks,
IX/IY, and interrupt state.

This document is the user guide and datasheet: what the hardware does,
the I/O map, the profile file format, and the current signal chain.
The CPU-side signal source is
documented in `../../doc/t80_reg_debug_vector.md`.

## Where it connects (current build)

| Item | Value |
|---|---|
| LED data line | `USER_OUT[6]` of the MiSTer `USER_IO` header |
| Subsystem I/O window | `$A0–$A7` (decoder: `cpuAddress(7 downto 3) = "10100"`) |
| Output latches feeding chain bits | `$F8`–`$FF` (write only, IMSAI style; a **read** of these ports returns the panel's switches and encoder, see `HARDWARE.md`) |
| Capture-chain length | `CHAIN_BITS => 384` at the `FrontPanel_Subsystem` instantiation |
| LED count | `NUM_LEDS = 256` |
| Refresh rate | 75 Hz (a `refresh_tick` every 666 666 clk at 50 MHz) |
| Sampling rate | every chain bit, continuously: one pass per `CHAIN_BITS`+2 clk plus 0–3 clk jitter (≈ 130 kHz, ≈ 1 700 samples per 75 Hz frame) — see *Duty-cycle display and lamp models* |
| Simulation (duty display) | `sim/tb_fp_duty.vhd` — duty accuracy, the three lamp models, the OSD override; `make -C sim fp-duty` |
| Simulation | `sim/tb_frontpanel.vhd` — decodes the WS2812 stream and checks every LED; run via `sim/run_frontpanel.sh` |

### Current behaviour notes

* Bits shift out of the capture chains **MSB-first**; with the default
  identity profile, LED *i* shows bit *i* of the chain in natural
  left-to-right order.
* Each LED shows the **duty cycle** of its signal over the last frame
  (≈ 13 ms), blended between its OFF and ON colors, by default as an
  LED wired to the signal would look (*lamp model* LED). An incandescent
  model (gradual warm-up and cool-down) and the old instant on/off
  *snapshot* are selectable — see *Duty-cycle display and lamp models*.
* **Global brightness (`+0`) is live**: each output channel is scaled by
  the classic 8-bit `scale8` rule (`out = ch * bright / 256`); `0xFF` ≈
  full, `0x00` fully off.
* Colors are handled as **plain RGB everywhere software can see**. The
  GRB byte reordering the WS2812 wire requires happens internally
  immediately before the PHY and never appears on a port.
* Profile RAM, the framebuffer and its colors **re-initialize on every
  reset** (~2050 clk for 256 LEDs × 8 profiles): profiles from the loaded
  file or the built-in defaults; the first refresh waits for it. This
  means Z-80 modifications to profiles deliberately do not survive a
  reset, and simulation (GHDL) matches hardware — no hidden
  power-up-only init.
* The global pointer auto-increments **wrap at `NUM_LEDS`**, so streaming
  any multiple of LED accesses is well-defined.
* Z80-side I/O strobes are edge-gated internally: one `OUT`/`IN` is one
  access regardless of how long the FPGA clock oversamples the bus cycle.

## Concept

If the CPU lives in an FPGA, every internal signal is observable — so
show them all, the way a real front panel would: every signal is sampled
continuously, and an LED glows in proportion to how much of the time its
signal is true, so a busy address line looks half-lit and a rarely
asserted strobe looks faint. Each LED has independent, programmable ON and OFF colors
(OFF is usually dim, not dark, so a register of all-zeros still glows
faintly), and the mapping from LED to signal bit is a per-profile RAM
table. Briefly-pulsed signals (interrupts, bus strobes) can be
*stretched* — held lit long enough to see — by the chain hardware
itself. Different profiles can paint the same panel completely
differently (all registers one frame, bus signals the next), switchable
by software or on the fly from the OSD.

## I/O register map

`FrontPanel_Subsystem` decodes 8 consecutive ports; the example build
places the window at `$A0–$A7` (the module itself only inspects `addr(2
downto 0)`, so the decoder sets the base).

| Offset | R/W | Function |
|--------|-----|----------|
| `+0` | R/W | Global brightness (scale8 factor; `0xFF` ≈ full, `0x00` off). |
| `+1` | R/W | **Map high**: write — bits 1:0 become map bits 9:8 for later `+5` writes (sticky; 0 after reset; the combined value saturates at the map-entry width, never wraps). Read — map bits 9:8 of the entry at the global pointer (read it *before* the `+5` read, which advances the pointer). Meaningless only for chains up to 255 bits; see *Long capture chains*. |
| `+2` | R/W | Global pointer (LED index used by `+3`, `+5`, `+6`). |
| `+3` | W  | Color stream, R,G,B order. Six bytes per LED: on-R,G,B then off-R,G,B. The pointer advances after the sixth byte. Writes the framebuffer color map when `+4` bit 0 is 1, else the active profile — see *Framebuffer mode*. |
| `+4` | R/W | Mode: bit 0 = 0 mirror capture chain (default), 1 = framebuffer. Bit 1 = refresh hold-off (default 1): see *Refresh hold-off*. Bits 3:2 = lamp model: `00` snapshot, `01` LED (default), `10` incandescent, `11` reserved (acts as LED): see *Duty-cycle display and lamp models*. Bits 7:4 read 0. Reset value `0x06`. |
| `+5` | R/W | Mapping-table entry of the profile at the pointer (low byte). Reads and writes auto-advance the pointer. |
| `+6` | R/W | Framebuffer bit at the pointer. Reads and writes auto-advance. |
| `+7` | R/W | Active profile number (low 3 bits, reads 0..7, 0 after reset). |

Pointer auto-advance on `+3`/`+5`/`+6` wraps at `NUM_LEDS` back to 0.

A second window, `$A8–$AF`, belongs to the 16 indicators of the screen's title line. They
are 16 more lamps, computed after the 256 LEDs, from the same samples and with the same
lamp model, but with their own map and without profiles, colors, brightness or
framebuffer. Their registers are in `HARDWARE.md`, "Title line".

### Framebuffer mode

With `+4` bit 0 set, each LED shows its own framebuffer bit (`+6`) instead
of a capture-chain signal, in colors from a separate **framebuffer color
map**: one ON and OFF color per LED, shared by no profile. It is yellow ON
(`#FFFF00`) and black OFF after every reset.

`+3` writes whichever colors are on show, so **enable framebuffer mode
before setting its colors**. Colors written while bit 0 is 0 go into the
active profile. The framebuffer colors are kept across mode switches until
the next reset, so a program that depends on particular colors should set
them. The profiles are left as they were, and clearing bit 0 brings the
signal display back unchanged.

### Refresh hold-off (`+4` bit 1, default on)

During its refresh cycles (M1 T3/T4, and HALT retries) the Z-80 puts the
refresh address I:R on the address bus. With the hold-off enabled, the
capture chain's input registers freeze for the duration of every refresh
phase, so no sample ever catches I:R — samples taken during a refresh
repeat the last real bus state (typically the address of the instruction
being fetched, or the halted PC), and the address LEDs' duty cycles
describe only real bus cycles. Sampling itself is unaffected: nothing
stalls, and the freeze lasts at most ~200 ns. Write `0` to bit 1 to let
the refresh addresses through (a real panel wired to the bus would show
them blended in). The setting is global, not per profile, and resets to
enabled. Mind bits 3:2 when writing the register: `OUT $A4,0x06`
(hold-off on, LED model, the reset value) or `OUT $A4,0x04` (hold-off
off, LED model); `0x02` and `0x00` select the Snapshot lamp model
instead. The SSP monitor reaches the same register
with its `O` (output) command, e.g. `O A4 06`.

## Duty-cycle display and lamp models

**Sampling.** `FP_Duty_Sampler` runs the capture chain's latch-and-shift
sequence back to back instead of once per frame: one *pass* is a latch, a
settle clock, `CHAIN_BITS` shifts and 0–3 idle clocks of pseudo-random
jitter — 386–389 clk for the shipped 384-bit chain, so every signal is
sampled at ≈ 130 kHz, all of them at the same instant of each pass. Per
chain position, a block-RAM accumulator counts the passes that saw a 1.
Each `refresh_tick` closes a *window* at the next pass boundary (≈ 1 700
passes at 75 Hz); the two accumulator banks swap, and the LED frame that
follows shows the frozen window while the next one accumulates. The
jitter keeps a program loop whose period is close to a pass length from
phase-locking with the sampling and beating.

What this resolves: a signal's duty cycle with a sampling noise of about
±1 % (one standard deviation, worst at 50 %; ±1–2 counts of 255 on the
LED), and anything above one sample per window (≈ 0.06 %). A 100 ns `/INT` pulse every 20 ms is 0.0005 % —
it reads 0, as it would on a real LED wired to it. Short *events* are
what the stretched and edge-strobe chain bits (276–283, 292–299) are
for; they work as before (see their sections below).

**Lamp models.** The renderer turns each LED's duty cycle *d* into a
light level *L* (0..1) and shows

    color = (ON × L + OFF × (1 − L)) × brightness

so an LED fades from its OFF color to its ON color, not from black.

| `+4` bits 3:2 | Model | Light level |
|---|---|---|
| `00` | Snapshot | 1 or 0: the signal's value in the window's **last** pass. The lamps switch on and off instantly, with no in-between. |
| `01` | **LED** (reset default) | *L = d*. An LED wired to the signal switches in microseconds; the eye averages its light, so it looks *d* bright. The WS2812's own PWM is linear, so no gamma correction is applied. |
| `10` | Incandescent | A per-LED thermal state *T* follows *d* with a first-order lag: each frame it moves ½ of the way to a higher *d* (generic `K_UP` = 1) and ⅛ of the way to a lower one (`K_DN` = 3); *L = T²*. At 75 Hz a lamp reaches 90 % light ≈ 60 ms after switch-on and drops to 10 % ≈ 115 ms after switch-off, and a lamp at 30 % power glows at 9 %. |
| `11` | reserved | behaves as LED |

In framebuffer mode each LED's bit is fed through the same model as a
duty of 0 or 100 %, so the incandescent fade works there too. A settled
lamp always lands exactly on its ON or OFF color.

**OSD.** The OSD item **Panel Lamps** (`Software`, `Snapshot`,
`LED`, `Incandescent`) overrides the lamp model on the fly, like **Panel
Profile**: `Software` (default) lets `+4` bits 3:2 decide; the
others force a model without touching what `+4` reads back. It is
sampled once per frame and saved in the MiSTer settings.

## Profiles

The subsystem holds **8 profiles**. A profile gives, for each of the 256
physical LEDs:

- the **map**: which capture-chain position drives that LED (chain
  position 0 is the first bit shifted out of the chain), and
- the **ON** and **OFF** RGB colors.

Brightness (`+0`), the mode (`+4`), the framebuffer (`+6`) and the
framebuffer color map are global, not per profile.

* **Selecting (software):** write the profile number to `+7`. The choice
  is latched at the start of each refresh frame, so a switch never shows
  a frame that mixes two profiles.
* **Selecting (OSD):** the OSD item **Panel Profile**
  (`Software`, `0`..`7`) overrides which profile the LEDs show, on the
  fly, without resetting or stalling the CPU — and invisibly to
  software: `+7` still reads back what the Z-80 wrote, and `+3`/`+5`
  writes still go to the Z-80's own selected profile. Picking a number
  also switches the panel from framebuffer mode back to mirroring (`+4`
  bit 0 reads back 0), which recovers the signal display after a program
  leaves a bitmap up; a program may switch it on again. `Software`
  (default) means no override. The value is sampled once per frame and
  is saved in the MiSTer settings.
* **Defaults:** with no profile file loaded, all 8 profiles are the
  identity map (LED *n* shows chain bit *n*) with ON = `#FF0001`,
  OFF = `#000009`.
* **Z-80 modifications** (`+3` outside framebuffer mode, `+5`) apply to
  the Z-80-selected profile and persist across profile switches — but **any reset**
  (including OSD Reset) re-initialises all profiles from the loaded
  file, or from the defaults.
* **Profile file:** the OSD item **Front Panel Profiles** (config-string
  `FC5`, extension `.FPP`) loads a file that initialises all 8
  profiles; the core resets after the download so it takes effect
  immediately. The file survives OSD Resets, is forgotten on the front-
  panel RESET button (like the boot `.BIN`), and is never written to
  SDRAM. A file with a bad header or wrong length is ignored (defaults
  stay in effect). File indices 3 and 4 are reserved for RAM-disk
  images.
* **Storage:** `FP_RAM_Store` holds the working RAM (`color_ram`,
  `map_ram`: 2048 entries addressed `{profile, led}`) plus a pristine
  copy of the loaded file (`pri_ram`) used to restore the working copy
  on every reset. The framebuffer's colors are in a separate 256-entry
  RAM (`fb_color_ram`).

### Signal colors (authoring-time)

The hardware keys colors to physical LEDs, but the profile *tool* lets
colors be authored per **signal** instead: a `signal_colors` table in
the YAML attaches ON/OFF colors to chain positions (by name, range or
number), and at build time each color is written into every LED whose
map selects that bit — see `tools/fpprofile.md` §
[`signal_colors`](tools/fpprofile.md#signal_colors). The binary file
and the core are unchanged (still v2, still per-LED). Two consequences
of baking:

- A Z-80 rewriting a map entry (`+5`) at runtime does **not** move the
  color with the new signal: the LED keeps whatever color was baked
  for the old one until the file is regenerated and reloaded.
- Color edits over the bus (`+3`) address LEDs, as before; there is no
  "edit signal *n*'s color" port.

### Long capture chains (up to 1024 bits)

`FrontPanel_Subsystem` has generic `CHAIN_BITS` (1..1024; the shipped
core builds 384): the LED string stays 256, but a profile map may select
any of `CHAIN_BITS` chain positions, so different profiles can paint
different slices of a longer chain (one for registers, one for bus
signals). A map value ≥ `CHAIN_BITS` renders that LED's OFF color.
Map entries are stored `ceil(log2(CHAIN_BITS+1))` bits wide (8..11) —
never merely wide enough for the indices — so the smallest beyond-chain
value is itself representable, and any write (port or profile file) of a
value wider than the entry **saturates** to all-ones, which stays ≥
`CHAIN_BITS` and still shows OFF; it never wraps onto a valid bit.
Cost: one `shadow_reg` flop per extra bit, a wider map RAM, and a
longer capture phase per frame. Framebuffer mode is unchanged (one bit
per LED, 256 max).

Z-80 access to map entries above 255: write the high bits (map 9:8) to
`+1`, then the low byte to `+5`; the high bits stay sticky for subsequent
`+5` writes — clear `+1` when done. Software that never touches `+1`
sees and writes maps 0..255 exactly as before (and `+1` itself saturates
against the entry width, so `+1`≠0 on a chain that cannot use those bits
selects beyond-chain = OFF, not a wrapped low bit). To read an entry back:
set the pointer, read `+1` (high bits), then `+5` (low byte, advances
the pointer).

### Profile file format

Version 2, exactly **16400 bytes** (all values are bytes):

| Offset | Size | Content |
|--------|------|---------|
| 0      | 4    | Magic `FPPF` (`46 50 50 46`) |
| 4      | 1    | Version, `02` |
| 5      | 1    | Number of profiles, `08` |
| 6      | 2    | LEDs per profile, little endian, `01 00` (256) |
| 8      | 8    | Reserved (ignored; the tool writes zeros) |
| 16     | 8 × 256 × 8 | Profile 0 LED 0..255, then profile 1, ... profile 7. Each record: `map low, map high, onR, onG, onB, offR, offG, offB` (map is 16-bit little-endian; ≥ `CHAIN_BITS` renders OFF, oversized values saturate — see *Long capture chains*). |

Version 1 files (1-byte maps, 14352 bytes) are no longer accepted by the
hardware; `fpprofile.py --dump` can still decode them.

### Building profile files — `tools/fpprofile.py`

The full user guide for the Python tool is **[`tools/fpprofile.md`](tools/fpprofile.md)**.
Quick reference:

    cd Components/FRONTPANEL/tools
    python3 fpprofile.py example_profiles.yaml -o example_profiles.fpp
    python3 fpprofile.py --dump example_profiles.fpp

Input is YAML (Python ≥ 3.9, PyYAML — Debian `python3-yaml`). Copy the
output to the MiSTer SD card and load it via the OSD. `tools/example_profiles.yaml`
is an annotated example for the development panel (8 × 32 matrix)
matching the signal chain below. Unit tests:
`python3 -m unittest -v test_fpprofile` in `tools/`.

## Current capture chain (`MicrocomputerZ80CPM.vhd`, 368 wired bits)

> Authoritative bit map: [`doc/SIGNAL-CAPTURES.md`](../../doc/SIGNAL-CAPTURES.md)
> — update that table whenever the chain changes. Summary below.

Chain positions below are also the LED numbers under the identity
profile, MSB-first throughout. The chain is built from nine daisy-chained
segments, in order toward the LED controller: `fpChainLatches` → `fpChainCache` → `fpChainStrobe` →
`fpChainEnd` →
`fpChainCPUctl` → `fpChainPhysAddrBus` → `fpChainRegs` →
`fpChainStaticTest` → `fpChain`. Source detail for the register bits is
in [`doc/t80_reg_debug_vector.md`](../../doc/t80_reg_debug_vector.md).

| Positions | Source |
|-----------|--------|
| 0–7 | `fpLatch` — the `$FF` output latch, bit 7 first |
| 8–23 | address bus A15..A0 |
| 24–31 | data bus `D7..D0` (bus contents; CPU-driven during writes) |
| 32–223 | CPU registers (exact order in the next table) |
| 224–251 | `mmu_phys_addr[27:0]` — MMU physical address, bit 27 first |
| 252–259 | CPU control, active-high: `/WR` `/RD` `/INT` `/NMI` `/BUSRQ` `/M1` `/HALT` `/BUSAK` (`/INT` is the combined request from the interval timer and both ACIAs, unmasked and unstretched; `/NMI` and `/BUSRQ` currently tied inactive) |
| 260–267 | reserved, tied 0 |
| 268–269 | `IFF1`, `IFF2` — the interrupt-enable flip-flops |
| 270–271 | `IM` — the interrupt mode (0, 1 or 2) |
| 272–273 | `/MREQ` `/IORQ`, active-high — transparent raw samples (the stretched copies are 282–283) |
| 274–275 | reserved, tied 0 |
| 276–279 | Interrupts — **stretched**: `INT_TMR` (IntervalTimer request), `INT_IO1` (video-terminal ACIA INT output), `INT_IO2` (serial ACIA INT output), `INT_CPU` (`INT` at the T80, after the SSP single-step mask). All three requests drive the CPU's `INT` pin; these lamps show which one is asking |
| 280–283 | `/WR` `/RD` `/MREQ` `/IORQ` — **stretched** (glow ≈ 50 ms per pulse) |
| 284–291 | `fpLatch` again (bit 7 first) |
| 292–299 | Edge-strobe copies of 276–283, same order: `INT_TMR` `INT_IO1` `INT_IO2` `INT_CPU` `/WR` `/RD` `/MREQ` `/IORQ` — `fpChainStrobe`, a `Strobe_Capture_Chain` with every bit strobed |
| 300–303 | Cache read hit, read miss, write hit, write miss — `fpChainCache`, one 100 ns pulse per event |
| 304–367 | The output latches at `$F8` (304–311) to `$FF` (360–367), bit 7 of each first — `fpChainLatches` |

The register region (32–223) mirrors the T80 `REG` export through the
symbolic `dbgReg_*` signals, in this exact LED order:

| Positions | Register | Positions | Register |
|-----------|----------|-----------|----------|
| 32–39 | `A` | 128–135 | `H` |
| 40–47 | `F` | 136–143 | `L` |
| 48–55 | `A'` | 144–151 | `H'` |
| 56–63 | `F'` | 152–159 | `L'` |
| 64–71 | `B` | 160–175 | `IX` |
| 72–79 | `C` | 176–191 | `IY` |
| 80–87 | `B'` | 192–207 | `PC` |
| 88–95 | `C'` | 208–223 | `SP` |
| 96–103 | `D` | | |
| 104–111 | `E` | | |
| 112–119 | `D'` | | |
| 120–127 | `E'` | | |

Notes:

* `B/C`, `D/E`, `H/L` are always the **current** bank and the primed
  names the alternate bank: after an odd number of `EXX`, the T80
  reports both banks correctly through this fixed layout (the `REG`
  vector re-orders internally; verified by `sim/tb_cpuregs.vhd`).
* The wired chain is 368 bits but `CHAIN_BITS => 384`: positions
  368–383 exist and read 0 (shifted in from the far `chain_in = '0'`),
  giving headroom for added segments. An identity profile map exposes
  bits 0–255 only — the upper bits at 256–367 (upper CPU control, the
  interrupt bits at 276–279, the stretched strobes at 280–283, the
  `fpLatch` echo, the edge-strobe copies at 292–299, the cache signals and the output latches) need a profile
  that maps them explicitly (maps are 16-bit).
* Edge-strobe bits (292–299) are the same eight signals captured by
  `Strobe_Capture_Chain` instead: only the rising edge counts, and the LED
  holds for a *minimum* of `HOLD_CYCLES` (20 ms at the default). Compare
  against the level-stretched copies at 276–283 — with a dense bus the
  level stretcher keeps the lamp permanently lit, while the edge strobe
  gives one flash per event. Under the duty-cycle display both kinds show
  the duty of their *stretched* signal: a 20 ms hold per 20 ms RomWBW tick
  makes `INT_TMR` and `INT_CPU` look steadily on, while the transparent
  `/INT` at 254 is the raw level and too brief to see.

## Capture-chain components

Three interoperable PISO capture entities share the same
`latch` / `shift_en` / `chain_in` / `chain_out` handshake, so any mix
daisy-chains into one logical chain. Since the duty-cycle display, that
handshake comes from `FP_Duty_Sampler`, which latches the chain once
per *pass* (every ≈ 7.7 µs for the shipped chain), not once per LED frame. Both capture `combined_data` and
shift it out **MSB-first**: bit `TOTAL_WIDTH-1` leaves first (right after
`latch`), bit 0 last — a source register's MSB reaches the first LED
position, matching left-to-right layouts rather than a bit-reversed one.

### `Transparent_Capture_Chain`

| Generic | Meaning |
|---|---|
| `TOTAL_WIDTH` | bits captured |

No counters, no stretching — use for the bulk of signals (buses,
registers).

### `Universal_Capture_Chain`

| Generic | Meaning |
|---|---|
| `TOTAL_WIDTH` | bits captured |
| `HOLD_CYCLES` | how long a captured 1 stays asserted |
| `STRETCH_MASK` | per-bit enable: 1 = stretched, 0 = transparent. Same width as `TOTAL_WIDTH`; read **MSB first** like the data (the leftmost character is the mask for the top bit, the rightmost for bit 0) |

A VHDL-2008 `if-generate` emits a hold counter only for bits with the
mask set, so cost scales with stretched bits, not chain width.
Stretching makes brief pulses (interrupts, strobes) visible to the eye.
Every bit is watched on every `clk`, so a pulse one clock wide is caught;
the hold does not depend on the panel's refresh rate. Use this entity only
where stretching (or mixed blocks) are actually needed.

The mask is written as a bit-string literal (`"00000011"`,
`x"0000_FF00"`, `b"...1111_1111_0000_0000"`). A literal given to an
unconstrained generic is *ascending* (`0 to N-1`), which once made the
entity read it backwards and stretch the wrong bits; the entity now
re-bases it to `(N-1 downto 0)`, so a literal reads the natural way and a
`downto` constant gives the same result. `sim/run_universal_chain.sh`
guards this.

### `Strobe_Capture_Chain`

| Generic | Meaning |
|---|---|
| `TOTAL_WIDTH` | bits captured |
| `HOLD_CYCLES` | minimum time a captured strobe stays lit, in `clk` cycles (default 1 000 000 = 20 ms @ 50 MHz) |
| `STROBE_MASK` | per-bit select: 1 = rising-edge strobe capture, 0 = transparent. Same width and MSB-first reading as `STRETCH_MASK` |

For narrow strobes that a level-stretcher would be wrong for. A `0 -> 1`
transition on a strobe bit is one *event*; the event

* sets a sticky flag that survives until a `latch` has snapshotted it, so
  no event is ever missed by the panel, and
* loads a per-bit hold counter, so the bit stays lit for at least
  `HOLD_CYCLES` even though `latch` clears the sticky flag (a refresh every
  ~13 ms would otherwise blank a 20 ms hold).

The bit reads 1 while the flag is set **or** the counter is running; a new
edge during the hold reloads it. (With the duty sampler latching every
pass, the sticky flag alone lasts ≈ 7.7 µs; the hold counter is what
keeps an event visible.) A signal that merely stays high is a
single event, not a lit lamp. An edge sampled on the same clock as `latch`
is reported by the next latch, not lost. The strobe must be present at a
`clk` rising edge (>= 1 clk, synchronous). `sim/run_strobe_chain.sh`
(`make -C sim strobe-chain`) covers all of this. Same handshake and bit
order as the other chains.

### Example wiring

Two segments in series — a transparent chain for bus signals and a
universal chain for two stretched control signals:

```vhdl
-- 24-bit transparent chain for bus signals
--   [23..16] address high   [15..8] address low   [7..0] data
U_BUS : entity work.Transparent_Capture_Chain
    generic map (TOTAL_WIDTH => 24)
    port map (
        clk           => sys_clk,
        reset         => sys_rst,
        latch         => fp_latch,
        shift_en      => fp_shift,
        combined_data => z_addr & z_dout,
        chain_in      => '0',
        chain_out     => bus_chain_to_ctrl
    );

-- 8-bit mixed chain for control signals; bits 1 and 0 are stretched
--   [7..2] status flags (transparent)   [1] IACK   [0] INT
U_CTRL : entity work.Universal_Capture_Chain
    generic map (
        TOTAL_WIDTH  => 8,
        HOLD_CYCLES  => 2500000,
        STRETCH_MASK => "00000011"      -- only bits 0 and 1 stretch
    )
    port map (
        clk           => sys_clk,
        reset         => sys_rst,
        latch         => fp_latch,
        shift_en      => fp_shift,
        combined_data => cpu_status,
        chain_in      => bus_chain_to_ctrl,
        chain_out     => serial_state
    );
```

The split keeps resource use minimal: the bus segment costs only shift
flops, and counters exist only for the two stretched bits. All capture,
stretching, and shifting happen on one clock, so the latch/shift
handshake is consistent across segments.

## LED string update rate

The WS2812/SK6812 bit time is fixed at 1.25 µs:

* bits per frame: 256 LEDs × 24 bits = 6 144 bits
* data time: 6 144 × 1.25 µs = 7.68 ms
* plus the reset low period (> 80 µs for SK6812)

⇒ one full-string update ≈ **7.76 ms**, so the physical ceiling is
1/0.00776 ≈ **129 Hz**. The design ticks a refresh every 666 666 clk
(75 Hz at 50 MHz), comfortably inside the budget. The renderer's
per-LED work (map, accumulator read, lamp model, blend, brightness) takes
≈ 25 clk against the ≈ 1 500 clk the PHY needs to send one LED, and the
sampler runs independently, so neither adds to the frame time. Keep the
tick faster than ≈ 32 Hz: a window is capped at 4 095 passes.
