# Feature and Capability Requirements

This is the compact, actively-maintained requirements document. Detailed
historical debugging narrative (SDRAM bring-up soak tests, FSM deadlock
diagnosis, MMU widening steps, etc.) has been moved to `HISTORY.md` and is
not repeated here — consult it for *why* the current design looks the way
it does. This document describes *where things stand* and *what to do
next*.

See also:
- `HARDWARE.md` — the living I/O port map and memory-map reference. Keep it
  in sync with the code; don't duplicate its tables here.
- `HISTORY.md` — full narrative history through the 128 MB SDRAM bring-up,
  MMU widening to 256 MB, and the FORTH/front-panel work that followed.

## Background

The repository started as a port of Grant Searle's "MultiComp" project
(multiple 8-bit CPUs — Z-80, 6800, 6502, 6809 — on the MiSTer FPGA
platform). The goal of this project is to host the RomWBW Z-80/Z-180
software platform (CP/M 2.2, CP/M 3.0, and related 8-bit OSes) on MiSTer
hardware (Cyclone V + XSDS 128 MB SDRAM module). Getting there requires an
MMU, working paged/SDRAM memory, and eventually HBIOS changes to target
this board's peripherals.

Only the Z-80 CPU core is in scope going forward; the other CPU cores
inherited from the original MultiComp are legacy and had been removed
once the RomWBW port is under way (see "Legacy cleanup" below).

The project name has been changed from MultiComp to **MrZ80** to reflect
the shift from multiple microprocessor cores to a distinctly specific
Z80 core targeted to host the RomWBW software environment.  As such,
some file names have been changed to relfect that.

## Current architecture (summary)

- **MMU** (`Components/alancox/MMU.vhd`): 4 logical frames of 16 KB each,
  Z2-compatible mapping-register I/O window, plus a direct-access
  pointer/data port for physical memory access outside the 4 logical
  frames. Parameterized physical address width; currently instantiated
  with `physical_page_bits => 14` (28-bit / 256 MB physical space).
- **Physical memory map**: 128 MB SDRAM at the bottom of the physical
  space, with the 64 KB on-chip block RAM relocated to its own page
  (`block_ram_page`, physical `0x8000000`) just above it — no more
  shadowing between the two. Frame 0 resets to SDRAM page 0 when a `.BIN`
  has been loaded (`bin_loaded`), or to the block-RAM page for the
  block-RAM debug load. There is no built-in boot ROM: the CPU is held in
  reset until a `.BIN` boot image has been loaded. See `HARDWARE.md` for the exact address layout and reset
  mapping.
- **SDRAM controller + client FSM** (`MicrocomputerZ80CPM.vhd`): a 4-state
  FSM (`S_IDLE → S_REQ → S_DONE → S_GAP`) drives the CoCo3-derived
  `sdram2.sv` controller across a clock-domain crossing (`clk_sys` 50 MHz
  ↔ `clk_ram` 100 MHz). `S_GAP` and the read/write-strobe-keyed exit (as
  opposed to raw `MREQ`) were both added to work around, respectively, a
  back-to-back-request CDC deadlock and the Z-80 M1 opcode-fetch/refresh
  hazard. The FSM never releases the CPU wait on the `cpuClock` rising
  edge (phase guard), and the controller refreshes both SDRAM devices
  correctly; sustained access and execution from SDRAM now work (see item 1
  status). Project timing constraints live in `MrZ80.sdc`.
- **Loadable boot ROM / RAM disk**: OSD-loaded `.BIN` (boots at physical/
  logical `0x0000`) and `.DSK` (8 MB RAM-disk images, default top-of-SDRAM)
  streamed in over the HPS `ioctl` download path.
- **CamelFORTH** (`forth/`): an interim Z-80 monitor/test harness (not part
  of RomWBW), booted via the `.BIN` loader (the legacy BASIC/CP/M
  ROM is no longer in the core). Includes RAM-disk I/O primitives and MMU debug words built on top of
  the direct-access port. Presently uses the classic 7-instruction inline
  `NEXT` macro, **not** the custom `ED 27` opcode (see below).
- **Front-panel LED subsystem** (`Components/FRONTPANEL/`): WS2812/SK6812
  addressable-RGB blinkenlights display, driven by `FrontPanel_Subsystem.vhd`
  from one or more shift-register "capture chains" that snapshot CPU/bus
  signals. Currently wired into `MicrocomputerZ80CPM.vhd` and out to
  `USER_OUT[6]` on the MiSTer USER_IO connector.

## Active problems / requirements

### 1. Memory subsystem: sustained-access failures + new arbitrated/cached architecture

**Status (2026-10): the sustained-access failures are resolved.** They had
three causes, none of them the request/gap handshake itself: a same-edge
race on the wait line into the derived-clock T80, a T80 core bug (INI/OUTI
family never updated `HL`), and SDRAM device 0 never being refreshed while
it was in use. With those fixed, `sdramexec`, `sdramret` and CamelFORTH run
from SDRAM pass repeated runs. See `HISTORY.md` ("Session update — SDRAM
reliability fixes") and `SDRAM-review-handoff.md`. The arbiter/cache
architecture below is no longer needed for correctness; it remains a
performance/feature item (see item 4).

**Traceability (2026-10).** The front-panel examine/deposit port
requirement of this item is subsumed by the debug-monitor design in
`doc/SSP_DESIGN.md` (v1.0-draft; the subsystem is now **SSP — System Support Processor**, renamed from the inherited "ODT" label at R13): the RISC-V support CPU
(FemtoRV32 + Mecrisp-Quintus Forth, selected at R23) drives a cycle-accurate
`ssp_bridge` mastering engine, a parked physical-memory client
(`ssp_mem_client`, borrowing the existing SDRAM client wiring without
disturbing Z80 state), and a hardware front-panel engine — delivering
independent logical and physical examine/deposit without a dedicated new
port in the arbiter sketched below.  **Status (R40):** logical and physical
(SDRAM window, `0000000`–`7FFFFFF`) examine/deposit work from the monitor
(`E`/`D`, `PHY`/`LOG`) on hardware; physical access to the block-RAM page is
deferred, and the front-panel engine is P2.

**Rework decisions (2026-10, round R9; full record
`doc/SDRAM_REWORK_PLAN.md`).** The arbiter/cache architecture below is
dispositioned as follows: the **BRAM cache stays shelved** (item 4 steps
3/4 cut the SDRAM penalty to +0.7% — no performance case; RomWBW hot
banks instead go in block-RAM page 8192 via the MMU high-byte ports).
The **block-transfer engine (reserved slot 3 below) is retired** —
RAM-disk/bank copies use CPU-driven `INIR`/`OTIR` through the MMU
direct-access port (ordinary CPU-class traffic). **No burst transfers**
(complexity/risk unjustified by demand), and **loader streaming mode is
deferred** (current mount throughput adequate). The **arbiter** itself is
approved as a useful refactor, staged **A-then-B**: additive
borrowed-wiring muxes first (monitor P1/P2), extraction of a formal
`sd_arb` module as a dedicated milestone after monitor P2. The monitor's
only concurrent-while-running access (vid-port background reads, lowest
priority) deliberately enters the existing controller rather than the
future arbiter.

**Original symptom.** Individual memory probes (discrete byte read/write via the MMU
direct-access port, or through a mapped frame) succeed, but sustained
access patterns fail: instruction fetch out of SDRAM is unreliable, and
block-move access via the direct-access port using `INIR`-style repeated
I/O also fails. This points at the request/handshake path (the SDRAM
client FSM and its clock-domain crossing into the SDRAM controller), not
the SDRAM array itself.

**Requirement.** Design a new memory-access architecture rather than
continuing to patch the existing single-client FSM. Proposed shape:

- A single **arbiter/cache module** sits between clients and physical
  memory (SDRAM controller + block RAM), replacing the current scheme
  where the CPU/MMU path talks to the SDRAM FSM directly.
- **Multiple ports**, arbitrated with the CPU (via the MMU) at the highest
  priority:
  1. **CPU port** — the existing MMU-driven physical read/write stream.
  2. **Front-panel examine/deposit port** — a new capability, in the
     spirit of a classic front-panel switch register (e.g. Altair-style
     STOP/EXAMINE/DEPOSIT), allowing physical memory to be read or written
     independently of the running CPU. Needs a bus-request/hold mechanism
     (akin to a DMA/HALT request) rather than sharing the CPU's cycle
     timing.
  3. Reserved slot(s) for future clients (e.g. a block-transfer engine for
     RAM-disk I/O) — the arbiter should be sized for more than 2 ports
     from the start rather than hard-coded for exactly one.
     *(Retired 2026-10, R9: a dedicated block-transfer client is not
     needed — block moves use `INIR`/`OTIR` via the MMU direct-access
     port; see `doc/SDRAM_REWORK_PLAN.md` D-S2.)*
- **BRAM cache layer**: a small write-through cache (direct-mapped or
  2-way set-associative, short lines — e.g. 16–32 bytes) sitting in front
  of the SDRAM controller. Goals:
  - Absorb repeated/sequential access (loops, hot code, re-read data) so
    the majority of traffic never touches the raw SDRAM request path.
  - Reduce — but not by itself eliminate — exposure to whatever remains
    fragile in the SDRAM handshake; a cold miss still goes through the
    real controller, so the arbiter's request/gap sequencing must still be
    correct on its own merits.
  - Direct-access and front-panel writes must invalidate/update the cache
    the same way CPU writes do, so no port can observe stale data through
    a different port.
- The existing `S_IDLE/S_REQ/S_DONE/S_GAP` handshake and the M1/refresh
  hazard workaround should be re-examined (ideally reasoned about formally
  or exercised in simulation) as part of this rework, rather than patched
  further ad hoc as new failure modes surface.

**Diagnostics to build alongside the redesign** — extend
`testing/sdramtest.asm` (currently direct-access + MMU-paged-sweep phases
only) with a third phase that stresses sustained/block access specifically:

- Generate a test pattern in block RAM (BRAM).
- Copy it to an SDRAM-resident page using `LDIR` (a sustained,
  back-to-back memory-access instruction — this is exactly the access
  pattern suspected of failing).
- Compare byte-by-byte to confirm the copy succeeded.
- Repeat the comparison using `CPIR` (a sustained *read-only* access
  pattern) to check whether block-compare fails the same way block-copy
  does.
- The test program is small enough to use **frame 2 (logical
  `0x8000-0xBFFF`) and frame 3 (logical `0xC000-0xFFFF`)** as the two
  movable windows, mapping block RAM and/or SDRAM pages into them in
  different combinations (BRAM→BRAM, BRAM→SDRAM, SDRAM→SDRAM, SDRAM→BRAM)
  so a pass/fail split across combinations localizes whether the fault is
  specific to SDRAM-as-source, SDRAM-as-destination, or independent of
  which side is SDRAM.
- Note: `sdramtest.asm`'s existing Phase 2 comments/OUT sequence assume
  13-bit MMU page numbers (`physical_page_bits = 13`); the MMU is now
  instantiated with 14 bits (256 MB) with block RAM relocated to
  `block_ram_page = 8192` — the test should be updated to match before
  being extended.

### 2. FORTH `NEXT` instruction (`ED 27`) does not work

The custom Z-80 opcode implementing CamelFORTH's direct-threaded `NEXT`
primitive (see `Components/Z80/T80_MCode.vhd`) analyzes and elaborates
cleanly under GHDL, but fails when exercised. It is not currently used by
the working FORTH build (`forth/camel80.azm` still emits the classic
7-instruction inline macro).

**Requirement.** Write a small, standalone Z-80 assembly test — independent
of CamelFORTH — that isolates the instruction:

- Set up `DE` (IP) pointing at a known 16-bit cell in memory and a known
  sentinel in `HL`.
- Execute `DB 0EDh,27h` and check, in isolation: `HL` equals the cell that
  was at `(IP)`, `DE` has advanced by exactly 2, and control transferred to
  the address that was read (i.e. `PC` after the jump equals that value).
- Cover both the block-RAM and SDRAM-resident cases once the memory-system
  work above is in place, and cover the case where the target cell straddles
  a page boundary.
- Report pass/fail per sub-check over the serial console (matching the
  style of `testing/sdramtest.asm` / `testing/sdramexec.asm`), so a failure
  localizes to a specific register or timing assumption rather than a bare
  "it fails".

Only once this passes standalone should the CamelFORTH `next` macro be
redefined to emit the opcode and the FORTH test suite re-run.

### 3. Front-panel LED subsystem outputs all zero bits

**Symptom.** Oscilloscope inspection of the WS2812 serial line shows
correct bit timing and the correct total bit count, but every bit is 0 —
no LED ever lights.

**Fixed in HDL, hardware re-verification pending:**

- **Capture-chain bit order.** The root-cause suspect was *not* the WS2812
  PHY shift direction inside `FrontPanel_Subsystem.vhd` (which already
  shifted each 24-bit color MSB-first, matching the WS2812 protocol), but
  the **capture-chain** components (`Transparent_Capture_Chain.vhd`,
  `Universal_Capture_Chain.vhd`) that feed it, which shifted their
  `combined_data` input out LSB-first — backwards from what a physical
  LED-strip layout wants. Both variants now shift `combined_data` out
  **MSB-first** (`chain_out <= shift_reg(TOTAL_WIDTH-1)`, with a matching
  left-shift), so an 8-bit source register's MSB reaches the first LED in
  the chain, matching left-to-right register-bit order under the default
  identity mapping (see `FP_RAM_Store.vhd`).
- **Colour path simplified.** The per-LED gradual fade between
  programmable ON/OFF colors (`alpha_ram` ramp, `MATH_INIT`/
  `MATH_CHANNEL`/`MATH_BRIGHT` in `FrontPanel_Subsystem.vhd`) has been
  removed. Each LED now shows its RAM-stored on/off color directly and
  instantly, selected by the existing mapping-table/framebuffer logic
  (unchanged, fully retained). Global-brightness (`+0`) and fade-rate
  (`+1`) registers remain stored/readable for compatibility but currently
  have no effect; reintroduce fade/brightness incrementally once basic
  LED output is confirmed on hardware.

Both changes analyze/elaborate cleanly under GHDL `--std=08`. **Still
needed:** re-test on real hardware to confirm LEDs actually light; if they
still don't, the fault is elsewhere (PHY output enable, USER_IO pin
routing/muxing, or the WS2812 power/data wiring itself).

**Fixed: Z-80 I/O decoder re-triggering on every `clk` edge.** `clk` runs
far faster than the (divided-down) Z-80 clock, so `io_cs`/`iorq_n`/`wr_n`/
`rd_n` stayed asserted for several `clk` edges per Z-80 bus cycle. The
decoder's write/read blocks were gated on the raw signal *levels*, so a
single `OUT`/`IN` instruction caused pointer auto-increment, colour-stream
byte collection, and register writes to fire several times instead of
once. Fixed by deriving one-clk-wide `wr_pulse` (rising edge of the
write-active condition — data is already valid then) and `rd_done_pulse`
(falling edge of the read-active condition — deferred until after the CPU
has sampled `dout`, avoiding a read-ahead hazard) and gating all the
side-effecting logic on those pulses instead of the levels. The read
*data* mux is unchanged/level-sensitive so `dout` stays valid for however
long the CPU holds `RD` low. Verified with a standalone GHDL testbench
that holds `wr_n`/`rd_n` low for 6 `clk` cycles (simulating the slow
Z-80 clock) and confirms `global_ptr` advances by exactly 1 per access.

**Fixed: `FP_RAM_Store` colour/map RAM read back as zero on hardware.**
Root cause confirmed via `output_files/MrZ80.fit.rpt`: the Master
Controller's only consumers of the colour/map RAM's read port
(`r_col_b`, `r_map_b`) had been temporarily replaced with hardcoded
literals for testing (now commented out, not deleted, for easy restore),
so Quartus's optimizer eliminated `color_ram` entirely (it never appeared
in the fitter's RAM table) and collapsed `map_ram` down to a single read
port. Restoring the real `r_col_b`/`r_map_b` usage brings both RAMs back
into the build — confirmed by a fresh build: `color_ram` now appears as a
64×48 M10K Simple Dual Port block.

**Fixed: RAM contents now re-initialize on every reset, not just once at
FPGA power-up.** `color_ram`/`map_ram`/`fb_ram` used to rely on either a
Quartus-only `ram_init_file` attribute (a no-op in a plain VHDL simulator
like GHDL) or a VHDL default value (applied once at elaboration, not on a
later reset pulse) — neither gives reproducible behaviour across
repeated Z-80 resets. `FP_RAM_Store.vhd` now has its own small init
sequencer: on `reset`, it steps through every address for `NUM_LEDS` clk
cycles, writing the default identity map / default on-off colour /
all-off framebuffer, and holds a new `init_done` output low until it's
finished. `FrontPanel_Subsystem`'s Master Controller (`IDLE` state) waits
for `init_done` before starting the first refresh, so the very first
refresh after any reset only ever sees fully-initialized RAM. The old
external `colors.mif`/`mapping.mif` files were removed entirely — a
Quartus 17.0 build had already shown that once a signal has both a VHDL
default and a `ram_init_file` attribute, Quartus prefers the VHDL default
and auto-derives its own internal `db/*.hdl.mif` from it, never actually
reading the external `.mif` files — so `FP_RAM_Store.vhd`'s
`DEFAULT_COLOR` constant and `init` sequencer are now the single source
of truth for reset defaults.

**Changed: colour interface is now R,G,B, not the LEDs' native G,R,B.**
The `+3` colour-stream port and `color_ram`'s storage format used to
match the WS2812/SK6812 wire protocol's native G,R,B byte order directly,
requiring software to think in GRB. Both are now plain R,G,B (matching
how every other colour API works); the GRB reorder the LEDs actually
need happens only in a new `SCALE_BRIGHT` pipeline state, immediately
before the PHY, so software never has to deal with the LEDs' GRB quirk.

**Re-implemented: global brightness (`+0`).** Removed during the initial
bring-up simplification along with the fade ramp; brightness is back as
part of the same new `SCALE_BRIGHT` state, using the standard 8-bit
"scale8" convention (`scaled = (channel * global_bright) / 256`, e.g.
FastLED's `scale8()`) applied independently to each of the selected
colour's three channels. `global_bright = 0xFF` is ~full brightness (off
by <1 count vs. true /255 due to the `/256` convention), `0x00` forces
the LED fully off. The fade-rate (`+1`) register remains stored/readable
but inert; gradual fade *between* on and off colours is still future
work.

**Fixed while implementing the above: two write-path correctness bugs.**
- The `+3`/`+5`/`+6` pointer auto-increment updated `global_ptr` in the
  *same* cycle as the write commit (`we_col`/`we_map`/`we_fb` asserting),
  but `FP_RAM_Store`'s actual RAM write only takes effect one
  cross-entity clk edge later (the usual registered-signal handoff
  latency between two separate synchronous entities). By the time the
  write actually committed, `global_ptr` (and hence `addr_a`) had
  already advanced to the next value, so every auto-incrementing write
  silently landed one slot ahead of the address that was intended. Fixed
  by deferring the pointer update by one extra cycle (a new
  `pending_incr` signal) so `FP_RAM_Store` still sees the original
  address at the moment its write actually commits. The read-side
  auto-increment (`rd_done_pulse`, deferred until after the CPU samples
  `dout`) was already immune to this class of bug by construction.
- `global_ptr` could be driven past `NUM_LEDS-1` (trivially, e.g. by
  streaming exactly `NUM_LEDS` accesses through `+5`/`+6` in a loop),
  which is an out-of-bounds index into `color_ram`/`map_ram`/`fb_ram` —
  undefined address-truncation behaviour in synthesis, and a hard
  simulation failure under GHDL. The auto-increment now wraps at
  `NUM_LEDS` back to 0 instead.

All of the above (RAM re-init on a *second* reset, the RGB-in/GRB-out
colour path, brightness scaling at full/half/zero, and a write landing
at the correct pre-increment address) was verified with a dedicated GHDL
testbench before being folded into the committed HDL.

**Fixed: shift-in capture chain landed each bit one LED late (and lost
the last bit entirely).** Reported on real hardware after extending the
chain to 64 bits (`fpChain` + `fpChainStaticTest` + `fpChainEnd`, the
latter two both fed by the port `0xFF` `fpLatch` register): writing a
value to `fpLatch` put its MSB one LED position later than expected at
the *head* of the chain (LED 1 instead of LED 0), and at the *tail* the
same value's LSB was missing entirely, with its MSB also one LED late.
Root cause: `FrontPanel_Subsystem`'s Master Controller moved directly
from `LATCH_ST` to `SHADOW_SHIFT` the same cycle `latch` was presented
to the capture chains, but a capture chain's parallel load only commits
to its `shift_reg` one `clk` edge later (`chain_out` is combinational
off `shift_reg`, but `shift_reg` itself is an ordinary registered
update) — the same cross-entity registered-signal handoff latency
already documented for `FETCH_MEM`/`WAIT_MEM` above, here applied to
`latch`/`chain_out` instead of RAM `addr`/`dout`. The same latency
applies separately to the *first* `shift_en`-driven shift (advancing
from bit 0 to bit 1). `SHADOW_SHIFT` started sampling `chain_in` one
cycle too early on both counts, so bit 0 was captured twice (once
against stale pre-load data, once as a duplicate of the true bit 0)
while the true final bit of the whole 64-bit chain was never sampled at
all. Fixed with a new `LATCH_WAIT` settle state between `LATCH_ST` and
`SHADOW_SHIFT` that also raises `shift_en` a full state ahead of
`SHADOW_SHIFT`'s own first iteration, so both the parallel load and the
first shift have already committed by the time real capturing begins.
The existing 64-cycle `SHADOW_SHIFT` loop bound needed no change.
Verified with a dedicated GHDL testbench instantiating the full 3-stage
chain topology (matching `MicrocomputerZ80CPM.vhd`'s wiring exactly) and
checking all 64 `shadow_reg` bit positions against four different bit
patterns, including back-to-back refresh cycles (steady-state, not just
post-reset) — all 256 checks (4 patterns × 64 bits) pass.

**Also fix while in this code:** `MrZ80.sv` currently declares
`user_fpLED_serial` from `USER_OUT[4]` (a stale comment/declaration left
over from before the LED output was moved to a different pin) and
separately drives it via `assign ... USER_OUT[6]` — a leftover duplicate/
conflicting driver from the pin-swap commit. Clean this up so there is a
single, correctly-commented signal path from `FrontPanel_Subsystem` to the
physical pin.

**2026-12-04: the once-per-frame snapshot and the missing fade are both
superseded.** The chain is now sampled continuously and every LED shows
its signal's duty cycle, through a selectable lamp model (snapshot, LED,
incandescent with warm-up/cool-down) that blends the OFF and ON colours —
the gradual fade this item deferred. See `HISTORY.md` (2026-12-04) and
`Components/FRONTPANEL/README.md`.

### 4. Future: SDRAM execution performance (CPU clock and/or SDRAM cache)

**Status.** SDRAM is now functionally reliable for sustained access and
code execution (wait-release phase guard, T80 INI/OUTI fix, refresh fix,
project SDC — see `HISTORY.md`, "Session update — SDRAM reliability
fixes"). It is, however, slow: a CamelFORTH benchmark takes 13.0 s from
block RAM vs 19.3 s from SDRAM (stock kernel), and 9.0 s vs 13.4 s with the
custom instructions — roughly 30% slower from SDRAM. Every SDRAM access
pays the `clk_sys` → `clk_ram` 2-FF request synchroniser, the controller
latency, the `clk_ram` → `clk_sys` completion synchroniser, the `S_DONE`
phase guard and the 3-cycle `S_GAP`, all rounded up to whole ~100 ns T80
T-states. Acceptable for now; revisit either or both of:

1. **Clock the T80 from `clk_sys` with a clock enable** instead of the
   fabric-derived `cpuClock` register (`SDRAM-review-handoff.md` step 3b):
   - expose `CEN` on `T80s` (currently tied `'1'`) and gate `T80s`' own
     strobe/`DI_Reg` process with it; generate a one-cycle `cpu_cen` pulse
     from `cpuClkCount`;
   - removes the derived clock and with it the whole class of same-edge
     races (the `cpuClkCount` wait-release guard, the hold relaxations and
     the residual peripheral-read hold violations in `MrZ80.sdc`); all
     CPU paths become single-domain and STA-checked, using
     `set_multicycle_path` (setup 5 / hold 4) where needed;
   - allows `WAIT_n` to be sampled on the exact enable cycle, so an SDRAM
     access no longer has to be rounded up to whole T-states plus a guard
     cycle, and the `S_GAP` dead time can be re-derived;
   - re-check the peripherals that use CPU strobes as clocks
     (`n_RomActive` on `n_ioWR`, `bufferedUART`, SD controller, front
     panel) and whether the MMU `cpu_wait` pulse is still needed.

   **Investigation findings (2026-10).**
   - The T80 core is already clock-enable ready: every clocked process in
     `T80.vhd` and `T80_Reg.vhd` is gated by `CEN`/`ClkEn`, with no
     falling-edge logic. Only `T80s.vhd` ties `CEN <= '1'`, and its
     strobe/`DI_Reg` process ignores `CEN`.
   - `SBCTextDisplayRGB`, `bufferedUART` and `sd_controller` clock
     registers on `n_rd`/`n_wr` edges, and `n_RomActive` is clocked by
     `n_ioWR`. Those strobes are T80 flip-flop outputs and remain so (now
     in the `clk` domain), so these peripherals keep working unchanged.
   - The MMU's one-`clk` `cpu_wait` pulse on port +12 is shorter than a
     T-state and is never seen by the T80, before or after this change.
     It is harmless (the SDRAM FSM wait does the real stalling); document
     it rather than change it.

   **Agreed plan (deferred until the benchmark timer peripheral, item 5,
   exists — now implemented — so runs can be timed precisely).**

   *Step 1 — straight conversion, cycle-identical behaviour:*
   - `T80s.vhd` (`LOCAL MOD`): add a `CEN` input port defaulting to `'1'`
     and wrap the strobe/`DI_Reg` process body in `if CEN = '1'`.
   - `MicrocomputerZ80CPM.vhd`: clock `cpu1` from `clk` with
     `CEN => cpu_cen`, where `cpu_cen` is a register high for exactly the
     `clk` cycle in which `cpuClock` rises today (`cpuClkCount = 2`), so
     the CPU still runs at 10 MHz with identical wait-state timing and
     the SDRAM/peripheral logic sees strobes change on the same `clk`
     edges. Delete the `cpuClock` register. Convert `n_RomActive` to a
     `clk`-domain edge detect. Keep the `S_DONE` guard for this step.
   - `MrZ80.sdc`: remove the `cpuClk` generated clock, all the
     `-hold -start 1` relaxations, the `cpuClk` → memory multicycle and
     the "accepted peripheral-read" note. Add a T80 → T80
     `set_multicycle_path` setup 5 / hold 4 (valid because both ends
     only change/sample on `cpu_cen`; covers paths through the address
     decode, MMU read-back and `cpuDataIn` mux). All other paths
     (peripheral data, `sdramReadData`, wait, block-RAM q → T80) become
     ordinary 20 ns single-clock paths with normal, skew-free hold
     checks. Retarget the front-panel `captured_bits` false path.
   - Re-sync `sim/MicrocomputerZ80CPM_sim.vhd`, run `sim/run.sh`.
   - Full build, STA at all corners, hardware regression (`sdramexec`,
     `sdramret`, `backtoback`, CamelFORTH benchmark — times should be
     unchanged).
   - Leave the strobe-clocked processes inside the component files as
     later clean-up (record them as follow-ups).

   *Step 1 status: implemented (HISTORY.md, "T80 clock enable, step 1").*
   GHDL bus trace identical to before; full build: hold met at all
   corners, setup only fails on the known `SBCTextDisplayRGB` path. The
   T80 → block RAM / ROM setup 4 / hold 3 multicycle was kept (still valid,
   and needed). Hardware: `sdramexec`, `sdramret`, `backtoback`,
   `timertest` pass; CamelFORTH `bench` times unchanged from block RAM and
   SDRAM; CP/M boot (port `$38` ROM disable) not yet re-tested. Follow-ups: the strobe-clocked
   processes in `SBCTextDisplayRGB`, `bufferedUART` and `sd_controller`
   (still reported as the `T80s|IORQ_n` ripple clock).

   *Step 2 — reduce the SDRAM penalty:* with `WAIT_n` sampled only on the
   enable cycle, remove the `cpuClkCount` guard, release wait on the
   cycle the read data arrives (combinational bypass) instead of one
   `clk` later, re-derive `S_GAP`, and consider launching the SDRAM
   request one `clk` earlier. Measure each change with the benchmark
   timer. The remaining SDRAM penalty sets the value of the cache
   (item 4.2).

   *Step 2 status: implemented (HISTORY.md, "SDRAM penalty reduction,
   step 2"); hardware tests pass. CamelFORTH `bench`: block RAM
   29271 ms (unchanged), SDRAM 43692 -> 36942 ms (penalty +49% -> +26%).* Combinational release on the
   completion pulse plus a direct `ram_byte` → `cpuDataIn` path: an SDRAM
   read now costs 1 wait T-state instead of 2 (writes still 1); guard
   removed; `S_GAP` re-derived (costs nothing, kept); a one-clk earlier
   launch was shown to gain nothing. Measured in simulation with the new
   `sim/run_perf.sh` (payload -13% T-states).

   *Steps 3/4 status (speculative reads + posted writes): implemented
   (HISTORY.md, "speculative SDRAM reads and posted writes"); hardware
   tests pass. CamelFORTH `bench`: SDRAM 29465 ms vs block RAM 29271 ms
   (+0.7%; was +49% before item 4.1). This removes the performance case
   for the SDRAM cache (item 4.2), which is shelved.* Cache shelving
   re-confirmed 2026-10 (R9), together with no-bursts and deferred
   loader-streaming — memory-subsystem rework roadmap:
   `doc/SDRAM_REWORK_PLAN.md`.

   Steps 3/4 as originally proposed:
   - *Speculative read at T1*: the T80's address is valid for the whole
     of T1, a full T-state before RD_n/MREQ_n fall. Starting SDRAM reads
     there (from the T80's `TState`/`MCycle`/`NoRead`/`Write`/`IORQ`
     decode, exposed by `T80s`; verifying the address when RD_n falls, and
     keeping the strobe-triggered path as a fallback) would complete a
     read before the T80 samples `WAIT_n` at the end of T2: 0 wait states,
     i.e. block-RAM speed for opcode fetches and reads apart from refresh
     collisions. Not applicable to writes (`DO` is only loaded at the end
     of T1).
   - *Posted writes*: release the CPU as soon as the write is registered
     (latching address/data in `clk_sys`), and make the next SDRAM access
     wait for completion: writes at 0 wait states except back-to-back
     SDRAM writes. This is the one-entry write buffer planned for the cache
     anyway.
   Together these would remove most of the SDRAM penalty and may make the
   cache (4.2) unnecessary; measure first.
2. **SDRAM cache** (block RAM), so that hits — loops, hot FORTH
   inner-interpreter code, the return/parameter stacks, the RomWBW common
   bank — complete at block-RAM speed without crossing into `clk_ram`.
   This is the cache part of the arbiter/cache architecture in item 1.
   **Do item 4.1 (clock enable) first**: the hit/miss decision must drive
   `WAIT_n` within the T-state, which is only safely STA-checkable once the
   T80 is in the `clk_sys` domain; 4.1 also determines the remaining miss
   penalty and therefore how much a cache is worth.

   Design direction (agreed, to be validated by a trace study):

   - **Physical cache, after the MMU.** Tagged by physical address, so MMU
     remapping / bank switching needs no flush.
   - **Write-through, no write-allocate, update-on-hit**, with a one-entry
     posted write buffer so most writes do not stall. SDRAM is therefore
     always up to date.
   - **Direct-access port (MMU +12) accesses bypass allocation.** The MMU
     already flags them (`map_io_to_direct`):
     - port *reads* go to SDRAM and never allocate a line (serving a hit
       from the cache is optional — write-through makes both correct);
     - port *writes* take the normal write path (write-through,
       update-on-hit, no allocate), so no separate invalidate path is
       needed.

     Bank-to-bank copies and disk-sector transfers done with `INIR`/`OTIR`
     through port +12 therefore do not pollute the cache. This is simpler
     than per-frame/per-page "non-cacheable" marking: no new
     software-visible state, and the snoop-on-write logic is needed anyway.
     The RomWBW MrZ80 platform code should use port +12 for
     `HB_BNKCPY`-style copies and RAM/ROM-disk sector moves to benefit;
     copies done through frame mapping still go through the cache (4-way
     LRU limits the damage). A per-page "don't cache" attribute can be
     added later if the trace study shows a need.
   - **Ordering:** any SDRAM read (miss fill or port read) first drains the
     posted write buffer.
   - **Never cached:** I/O and block RAM.
   - **Invalidate-all** on reset and on any OSD download into SDRAM (the
     download writes SDRAM directly, behind the cache). Hold the CPU in
     reset until the clear completes, or use a valid-generation scheme.
     Any future DMA / front-panel memory writer must snoop as above.
   - **Cache-disable control** (OSD option and/or a spare MMU port such as
     +13) for A/B benchmarking and debugging.
   - **Hits at 0 wait states** (block-RAM equivalent): tag and data M10K
     looked up in parallel, with hit/miss resolved before the T80 samples
     `WAIT_n`.
   - **Line fill:** 16-byte lines; use SDRAM burst length 8 (currently 2,
     `sdram2.sv`) or back-to-back accesses, optionally critical-byte-first.
     Refresh keeps priority over fills; the per-device refresh interval
     guarantee must still hold.
   - **Size / associativity:** start from 64 KB, **4-way set-associative**
     with LRU (~64 data + ~8 tag M10K). Under RomWBW, the user TPA bank,
     the HBIOS bank and the common bank are all hot at once and alias in a
     direct-mapped or 2-way cache, so a direct-mapped 64 KB cache is not
     adequate; 64 KB 4-way (or 128 KB 2/4-way) is expected to be. Budget
     against block RAM: 384 KB BRAM + 64 KB cache is ~528/553 M10K (tight);
     128 KB cache needs BRAM ≤ 256 KB.
   - **Validate before building:** capture physical-address traces (GHDL
     or a Z80 emulator running CP/M, CamelFORTH and RomWBW) and run a small
     cache simulator over size / ways / line size; measure the FORTH
     benchmark before/after on hardware.

   Alternative or complement for RomWBW: with a 384 KB block RAM, place
   the hot RomWBW banks (HBIOS, user, common, AUX — 128 KB) in block RAM
   and leave ROM image / ROM disk / RAM disk in SDRAM. Block RAM starts at
   page 8192, so the MrZ80 HBIOS memory-manager code must also write
   the MMU page high-byte ports (+4..+7).
3. Optionally reduce CDC latency on its own: run the SDRAM client FSM
   directly in `clk_ram` with a single request/acknowledge crossing, or
   pick `clk_ram` as an integer multiple of `clk_sys` so the crossing can
   be made synchronous (treat any `clk_ram` change as an SDRAM read-capture
   timing change — see `SDRAM-review-handoff.md` section 6.1).

Use the same FORTH benchmark (block RAM vs SDRAM, stock and custom-
instruction kernels) as the before/after measure, and regress with
`testing/sdramexec`, `sdramret`, `backtoback` and `sdramtest`.

**Recorded 2026-11-04, and deliberately not scheduled: the `clk_ram` tap.**
`MrZ80.sv` defines `SDRAM_CLK_100`, so the SDRAM controller runs on the PLL's
100 MHz tap, not the 112 MHz `outclk_1` the CoCo3 `sdram_32r8w` controller was
ported for — the timing-closure fallback. Whether the fallback is still needed has
not been re-measured since the reliability and wait-release fixes above. Undoing it
is a small job: comment the define, confirm the PLL actually emits the 112 MHz tap
(`rtl/pll.v` declares `outclk_0/1/2` today, but `MrZ80.sv` warns that the stock IP
emits only `outclk_0`, so regenerate in MegaWizard if it turns out to be missing),
check STA on the SDRAM read-capture paths, then re-run the benchmark. Expect part
of the per-access latency to shrink with the controller clock; the two CDC
synchronisers and `S_GAP` live on `clk_sys` and will not move. The controller
itself is fine at either frequency — its refresh constant is derived for 112 MHz,
so 100 MHz only makes it more conservative. Owner decision, 2026-11-04: leave as it
is, no work at this time. Current state of every build macro: `HARDWARE.md`
§"Build configuration: conditional compilation".

### 5. Benchmark timer peripheral (implemented 2026-10, hardware test pending)

Replace stopwatch timing of benchmark runs with an on-chip timer.
`Components/TIMER/BenchTimer.vhd`, I/O ports `0xC0`-`0xCF` (detail in
`HARDWARE.md`):

- free-running 32-bit millisecond and microsecond counters from the 50 MHz
  `clk`, never reset after FPGA configuration (monotonic across CPU
  resets);
- four independent channels of four ports each: ch0/ch1 = 1 ms/tick,
  ch2/ch3 = 1 µs/tick. `OUT` to any port of a channel snapshots its
  counter; `IN` reads the snapshot one byte per port (little-endian, no
  side effects, no hidden byte pointer, so concurrent users cannot
  corrupt each other's reads).

Done:
- `testing/timertest.asm` passes on hardware.
- `MS@`, `US@` and the `27-bench.fth` helpers (`D+`, `D-`, `UD.`, `timed`,
  `utimed`, `times`, `bench`) tested on hardware: work as expected.
- CamelFORTH words `MS@ ( -- ud )` and `US@ ( -- ud )` (`forth/io-multi.azm`,
  embedded kernels only, not the CP/M variant). Each latches a channel
  (ch0 / ch2) and returns the 32-bit count as a double, low cell below,
  high cell on top. ch1 and ch3 are left free for other programs. Tested
  under GHDL (fake timer ports) on both `camel80.bin` and `camelf.bin`.

- `forth/blocks/27-bench.fth` (added to `blocks/Makefile`) defines `D+`,
  `D-`, `UD.` (the kernel has none), `timed` / `utimed` ( xt -- ud )
  (elapsed ms / µs of one execution) and `times` ( xt n -- ) (prints each
  run and the total in ms); `bench` runs the loop benchmark 50 times
  through `times`. Verified under GHDL with fake timers that wrap, on both
  kernels.

Remaining:
- run `bench` on hardware from block RAM and from SDRAM, stock and
  custom-instruction kernels, and record the baseline numbers (replaces the
  stopwatch figures in item 4) before starting item 4.1.

### 6. Stereo PSG audio (two YM2149 instances) — implemented 2026-11-03, on hardware 2026-11-04

**Implemented 2026-11-03** (detail in `HARDWARE.md` "PSG sound"). Decisions
taken against the open points below:

- **Basis:** the vendored [epsilon537/YM2149_PSG_system](https://github.com/epsilon537/YM2149_PSG_system)
  (`Components/YM2149`, unmodified): two jt49-derived PSGs with 10-bit DAC
  tables and a programmable left and right mixer (BrianHG/nockieboy
  enhancements of jt49). Quartus 17.0 needed one replacement file
  (`Components/PSG/BHG_jt49_exp_q17.sv`, generated, identical tables).
  The GPL-3.0 licence reconciliation noted below is still open.
- **Z80 I/O:** one SELECT/DATA pair per chip, chosen for software
  compatibility rather than a window: device 1 at `$50`/`$51` (RomWBW
  `AYMODE_COLECO`), device 2 at `$68`/`$60` (vibetune's "EB" second card).
  No write mirroring; mono-only software uses device 1.
- **Stereo:** not one chip per side; both chips feed both mixers, and the
  OSD "PSG Stereo" option picks Mono, ABC or ACB panning (3:1 side split).
  Software can reprogram the mixers through device-1 SELECT `$80`-`$99`.
- **Clock and output:** 1.7897725 MHz from the 50 MHz `clk`; signed 16-bit
  `AUDIO_L`/`AUDIO_R`, DC filter in the mixers, `AUDIO_MIX` off. Both chips
  are silent out of reset (mixer output held at 0 for 200 ms while the DC
  filter settles).
- **Verification:** `make -C sim psg` (Verilator) covers the ports, readback,
  deselection, pan modes, reset silence and tone pitch/panning.
  **On hardware (owner, 2026-11-04):** the core boots, `testing/psgtest.bin`
  probes both devices and plays the motif, and RomWBW with the new HBIOS plays
  audio through `TUNE.COM`.
- **RomWBW:** `cfg_MRZ80.asm` enables the stock `ay.asm` (`AYMODE_COLECO`,
  `AY_CLK=1789772`); the ROM builds with `AY: MODE=COLECO, IO=80` and plays on
  hardware (`TUNE.COM` with `-coleco`, and with `--hbios` through the driver).
  `TUNE.COM` also probes the chip itself, reading the value back from the RIN
  column of its config table; every Coleco row there uses `$52`, the RC Sound
  Module's read port, which this core does not decode, so the platform-29 row
  added for the MrZ80 uses `RIN=$51` - and the plain, no-switch path does
  detect it, confirmed on hardware 2026-11-04 with
  `TUNE VICTORY.PT3` -> `MrZ80 YM2149 PSG (50H/51H), timer mode`.

Remaining: vibetune single-chip and dual-chip (EB), checking the OSD pan modes
by ear, and the licence point.

Original note (2026-11-02, owner): Two YM2149/AY-3-8910 sound chips, one per stereo
channel, so "chiptunes" player applications can use six voices with hard
left/right placement. Roadmap entry in `doc/OVERVIEW.md` (§ "Room to grow").

- **Basis:** [jotego/jt49](https://github.com/jotego/jt49) (Verilog, YM2149
  compatible, tested against an AY-3-8910 model for periods, noise and all 16
  envelope shapes), unless something better turns up; evaluate alternatives
  before committing (e.g. the YM2149 modules in other MiSTer cores) on
  accuracy, size and licence. jt49 is **GPL-3.0**; the repository's own
  licence terms (README "License") must be reconciled before it is vendored.
  Vendor it unchanged (as `ssp/fw/mecrisp/multitask.fs` was) and add its
  `.qip`/files to `MrZ80.qsf` per `AGENTS.md`.
- **Interface:** `jt49` (simple ports) or `jt49_bus` (AY-3-8910 `BDIR`/`BC1`
  bus, includes the two 8-bit I/O ports). `clk_en` must never be held at 1
  (at least one idle clock between enables), and the chip needs an input
  clock of about 1-2 MHz equivalent: derive `clk_en` from the 50 MHz `clk`,
  not from the CPU clock enable, so the pitch is independent of CPU speed.
- **Outputs:** per-channel `A`/`B`/`C` (8-bit) and the mixed `sound` (10-bit)
  from each instance. Left and right instances feed `AUDIO_L`/`AUDIO_R` in
  `MrZ80.sv` (currently tied to 0; `AUDIO_S` unsigned, `CLK_AUDIO` is
  24.576 MHz), so a clock-domain crossing, scaling to 16 bits and a DC block
  or mix with `AUDIO_MIX` are needed. Per-channel A/B/C panning (ABC vs ACB
  stereo, as on the ZX Spectrum 128K / Atari ST) is a design choice to make.
- **Z80 I/O:** a port window is needed (free windows: `$D0`-`$DF`,
  `$E0`-`$EF`, `$F0`-`$FE`; decide when starting, then record it in
  `HARDWARE.md`). Open: one register-select/data pair per chip (the usual
  AY style) vs. a combined window, and whether a write to a register is
  mirrored to both chips for mono compatibility.
- **Software:** a CamelFORTH/CP/M player (PT3/YM-style register-dump
  player) and an OSD or build option for the stereo mix. Verification: a
  GHDL/Verilator bench comparing register writes to expected waveform
  samples; no audio hardware in simulation, so the final check is by ear.

### 7. Programmable interval timer / interrupt source (implemented 2026-11-02, hardware test passed)

Requested 2026-11-02 (owner). A real-time interval timer that interrupts the
Z80 every *n* milliseconds: the first real source for `n_INT`, which was tied
inactive. `Components/TIMER/IntervalTimer.vhd`, I/O ports `0xD0`-`0xD7`
(register detail in `HARDWARE.md`). It is separate from the free-running
benchmark timers (`$C0`-`$CF`, item 5) and the DS12887 calendar RTC
(`$70`/`$71`).

Decisions (owner: Z80 interrupt mode 1, RomWBW polls the interrupt sources):

- **Mode 1, polled.** `INT` is a level; the handler at `0038h` reads STATUS
  (INTREQ) to see whether this timer is the source. Mode 0 also works
  (the acknowledge read floats to `FFh` = `RST 38h`); mode 2 and a vector
  register are not provided.
- **Registers:** INTERVAL (16 bits, ms, two ports); CONTROL (levels: RUN, IE,
  AUTO) and COMMAND (strobes: RESET, ACK, CLROVF) on separate ports so an
  acknowledge never has to restate the levels; STATUS (EXPIRED, OVERFLOW,
  RUNNING, INTREQ, IE, AUTO) read from either port. EXPIRED clears with ACK,
  which releases `INT`; OVERFLOW (a second expiry before ACK) clears with
  CLROVF.
- **Exact timing:** counted from the 50 MHz `clk` (`n * 50000` clocks per
  expiry, no drift when periodic), independent of CPU speed and waits.
- **Reset:** a Z80 reset clears the timer; the SSP monitor-only reset is not
  involved. The existing single-step mask `n_INT_ssp` gates the line; the
  timer keeps counting while masked.

Hardware (owner, 2026-11-02): section 6 of `testing/timertest.asm` passes on
the board. It times the timer against the BenchTimer microsecond counter
(periodic, one-shot, 16-bit interval, RESET, stop, OVERFLOW) and checks
interrupt modes 0 and 1, IE as a mask and the `HALT` wake.

Verified in simulation: `sim/run_interval_timer.sh` (unit bench, exact
periods, ACK before/with/after an expiry, mutants killed) and
`sim/run_itimer_z80.sh` (a Z80 program in modes 0 and 1 through the real
`MicrocomputerZ80CPM` fabric: wake from `HALT`, interrupts held while `DI`,
OVERFLOW, one-shot, IE as a mask).

Extension (owner request, 2026-11-28): a 32-bit **TICK** counter at `0xD4`
(window widened to `0xD0`-`0xD7`; `0xD5`-`0xD7` reserved, read 0). It counts
elapsed interval ticks: one increment per expiry independent of IE and ACK;
zeroed by any write to INTERVAL -- same value included -- and by a Z80
reset; a write to `0xD4` latches it and reads of `0xD4` then return the
latched bytes LSB-first through a wrapping byte pointer. No rollover flag.
Simulation: both lanes above extended (unit bench + tick sweep, fabric lane
codes 12/13) and `testing/timertest.asm` gained test 6i; not yet run on
hardware.

Remaining:
- Full build timing report.
- Wire the ACIA interrupt outputs (`n_int1`, `n_int2`) into `n_INT` (an AND
  with `n_int_itimer`) once RomWBW's ACIA driver is checked against it. They are
  still unconnected.
- RomWBW HBIOS: use the timer as the system tick (platform driver work).

### 8. Future: MuxLink serial/GPIO expansion to an ESP32-S3 (design proposal 2026-11-16)

Repurpose the user port's RTS and CTS pins (`USER_IO[2]`/`[3]`) as a reliable,
multiplexed 1 Mbaud link to an ESP32-S3. The Z-80 gains four 6850 ACIA ports
(two ESP32 hardware UARTs, one TCP connection, one web console) and GPIO; the
ESP32 is managed, upgraded and used as a browser terminal over Wi-Fi.
Requirements R1–R12, protocol, FPGA and firmware design are in
`doc/MUXLINK_DESIGN.md`. Nothing is implemented.

### 9. Future: migrate `sys/` to the current MiSTer template (analysis 2026-12-13)

**Status.** Not started; scoped only. `sys/` is MiSTer-devel/Template_MiSTer
commit `539dbf1` (2024-12-09, "CMD24 ... fix"), synced in `4ef031e` (an exact
file-hash match), plus one local edit: `6fa7088` added the `MRZ80_SD_IGNORE_CD`
and `MRZ80_SD_FORCE` options to `sys/sys_top.v`. The template at analysis time
was `d6324f2` (2026-11-20): 33 commits touching `sys/`, 13 files, +713/-220
lines. Estimated effort: one or two sessions plus a hardware regression pass.

Upstream changes and their impact on MrZ80:

- **`emu` ports (required edit to `MrZ80.sv`).** `HPS_BUS` narrows from
  `[48:0]` to `[45:0]` (scanline/framebuffer status moved into `sys_top`); new
  ports `HDMI_BOB_DEINT` (output, tie to 0) and `LFB_FMT/BASE/WIDTH/HEIGHT/STRIDE`
  (inputs, unused). The port list now lives in `sys/emu_ports.vh`; replace the
  hand-written list in `MrZ80.sv` with `` `include "sys/emu_ports.vh" `` so
  later syncs need no port edits.
- **`hps_io.sv` ioctl handshake (main risk).** `ioctl_download` now rises after
  the start command, with the address already set, and the address
  bookkeeping is new (`7768007`, `3dcffc4`). New parameters (`F12KEYMOD`, `FFB`)
  and joystick ports default off; the instance compiles unchanged apart from
  the bus width. All five download paths in `MrZ80.sv` depend on the edges of
  `ioctl_download` and on `ioctl_addr`: .BIN, .DSK, SSP ROM mount, SSP source
  file (`ssp_filedl`), front-panel profiles. No simulation lane covers
  `hps_io`, so these need a hardware retest.
- **SD routing in `sys_top.v` (conflicts with the local edit).** `fa4c17a`: with
  no MCP23009, `SW[2]`=ON now forces "card present", which also stops card
  detect from gating `SD_MISO`. That covers most of `MRZ80_SD_IGNORE_CD`, but
  `SD_MISO` is still gated by `VGA_EN` and the pins still follow `av_dis`,
  which `MRZ80_SD_FORCE` overrides on the QMTech clone. Test stock upstream on
  that board with `SW[2]`=ON. If the socket works, drop both macros (from
  `MrZ80.qsf`, the `AGENTS.md` macro table and `HARDWARE.md`) and keep `sys/`
  pristine; otherwise re-apply the edit on the new code.
- **`ascal.vhd`.** Bob deinterlacing, 2304/2560-wide output modes, `o_state`
  reset at vsync (the gray-counter rework was reverted). This module holds the
  tightest path in the design: 0.572 ns `pll_hdmi` setup at slow -40 C as of
  2026-12-13. Recheck it in the multi-corner summary.
- **Transparent.** `audio_out.v` -> `.sv` with volume boost; registered analog
  audio outputs with `FAST_OUTPUT_REGISTER` (`sys_analog.tcl`); `SDRAM_DQ[0]`/`[1]`
  pin swap in `sys.tcl` (transparent to our own controller, but rerun
  `sdramstress`); Y/C and composite subcarrier rework; `arcade_video` buffering
  fix; `mcp23009` mode debounce; `osd.v` `OSD_HEADER` -> `MENU_CORE`; frame
  counter; `HDMI_TX_INT` to HPS; one SDC false path narrowed.

Work plan:

1. Sync `sys/` to the latest template, keeping the local `sys_top.v` change in
   view. `MrZ80.qsf` keeps sourcing `sys/sys.tcl`, `sys/sys_analog.tcl` and
   `sys/sys.qip`; their names are unchanged.
2. `MrZ80.sv`: adopt `emu_ports.vh` and tie off `HDMI_BOB_DEINT`.
3. Resolve SD routing as above.
4. Full build. Check the multi-corner timing summary, especially `pll_hdmi`
   and the cold-corner hold paths noted in `HISTORY.md`.
5. Hardware regression: every OSD load (.BIN, .DSK, SSP ROM, SSP source file,
   front-panel profiles), `sdcardtest.asm`, `sdramstress`, HDMI at the usual
   resolutions, analog video and audio, OSD.
6. Record the new template base commit in `HISTORY.md`; commit `build_id.v`
   with the change.

### 10. Future: persistent storage for the Forth environments (design agreed 2026-12-20)

**Status.** Design discussed and agreed with the owner; nothing implemented.
Card capacity on the `$88` controller is the one open question (below).

**Goal.** Give the four Forth environments storage that survives a core reload,
and a common way to load source from it:

| Environment | Storage today | Storage to add |
|---|---|---|
| CamelFORTH, bare metal (`io-multi.azm`) | RAM disk in SDRAM (FC2, volatile); its SD words are stubs | Forth partition on the S0 image (`$90`) or the physical card (`$88`) |
| CamelFORTH, RomWBW ROM application (not yet written) | — | HBIOS disk units, then the Forth partition (later; not an initial requirement) |
| CamelFORTH, CP/M (`io-cpm.azm`) | CP/M block file | CP/M files only, initially |
| SSP Mecrisp monitor | FC7 source file in an SDRAM window (`ssp_filedl`, `loader.fs`) | new S1 image slot; physical card while the Z-80 is held in reset |

The secondary SD card is shared with RomWBW. Only RomWBW `hd1k` layouts (with an
MBR partition table) are supported; the older `hd512` layout is not.

#### 10.1 Layout on disk

- **Forth partition.** One MBR entry with a type byte of our own (to choose:
  unassigned, and not RomWBW's `0x2E` or a FAT type). The same layout is used on
  the physical card, the S0 image and the S1 image. The S1 image is a whole disk
  (MBR + partition), not a bare partition, so one discovery routine serves every
  device.
- **Reserved area.** The first 1 MB of the partition holds metadata. With a
  1 MB-aligned partition, every slice then starts on a 1 MB boundary.
- **Slices.** After the reserved area, 8 MB slices (16384 sectors, 8192 Forth
  blocks), the same size as RomWBW's. Slice *s* starts at
  `partition start + 2048 + s * 16384` (sectors). Block 0 of every slice stays
  usable, so `0 LOAD` keeps working.
- **Metadata area** (1024 Forth blocks):

  | Metadata block | Contents |
  |---|---|
  | 0, first sector | header: magic, version, reserved-area size, slice size, slice count, flags, CRC |
  | 0, second sector, onward | slice table: one 32-byte entry per slice — 16-byte label, 32-bit generation number, flags, spare |
  | after the table, to 1023 | reserved for later use (e.g. a startup source file per unit) |

  All multi-byte fields are little-endian. 512 slices (a 4 GB partition) need
  16 KB of table.
- **Generation numbers** are reserved in the slice table now; the two-copy scheme
  that uses them is deferred. On the host side the MiSTer main program opens
  writable images with `O_SYNC`, so a block the core has written is on the card
  when the write completes.

#### 10.2 Forth block interface

Layered so that units and slices can be added later without changing the words
programs use. Layers 2–4 are one shared source for CamelFORTH and Mecrisp
(uppercase; written like `forth/disasm/z80dis.fth`, with a per-environment port);
only layer 1 differs per environment.

1. **Sector drivers**, `( lba addr -- ior )` for read and write, 512 bytes: RAM
   disk, `$88` card, `$90` image, SSP S1, SSP S2 (snapshot image, §10.6), SSP
   physical card; later HBIOS and CP/M file.
2. **Unit table**: unit number → driver, base LBA, size, filled by scanning the
   MBR for the Forth partition or fixed (RAM disk, CP/M file). Unit numbers are
   small integers per environment; they need not match across environments.
3. **Volume**: `VOLUME ( slice unit -- )` selects the current slice; `BLOCK n`
   counts from its start. Slice `META` (-1) is the 1 MB metadata area, so all
   block words — the editor, dumps, the loader — work on it. Block buffers record
   the volume as well as the block number (or are flushed when it changes).
4. **Blocks and loading**: `BLOCK BUFFER UPDATE FLUSH LOAD THRU`, the line loader
   (§10.3), and metadata words that read and write only through `BLOCK`:
   `SLICES`, `LABEL@`/`LABEL!`, `GEN@`/`GEN!`, `SFLAGS@`/`SFLAGS!` (names
   provisional).

Partition management, also in Forth (the host tool, §10.7, is the main way to
partition a card):

- **`MKPART ( nslices unit -- )`** creates the Forth partition's MBR entry. It
  checks the `55 AA` signature; refuses a GPT disk (`0xEE` entry), an existing
  Forth partition, a full table or too little free space; places
  1 MB + `nslices` × 8 MB in a 1 MB-aligned gap inside the device; and writes only
  that 16-byte entry (CHS fields set to the usual "use LBA" values), leaving the
  boot code, disk signature and other entries untouched. It never resizes
  another partition. Writing a new MBR on a disk with no signature needs an
  explicit force argument.
- **`FORMAT ( nslices unit -- )`** writes the header and an empty slice table; it
  does not clear the slices. It refuses a partition whose type byte is not ours,
  and, unless forced, one that already holds a valid header. The slice count
  comes from the MBR partition size; discovery reports a mismatch between header
  and MBR rather than guessing.

Portability: LBAs and generation numbers are double cells on CamelFORTH (16-bit
cells) and single cells on Mecrisp. The shared source uses explicit field
accessors; Camel's `2@` puts the high cell first in memory and does not match
the little-endian field layout. Error results use standard `THROW` codes.

#### 10.3 Line loader for CamelFORTH

Bring `ssp/fw/apps/loader.fs` to CamelFORTH: classic 16 × 64 blocks and delimited
text lines (CR/LF or LF) up to an end-of-file character (`^Z` in CP/M text
files), nested loads, and an error report naming the block and line. Make it the
shared source of §10.2 layer 4 over the port `ld-read`/`ld-size`/`ld-gen`/
`ld-flags`, with a check target that runs it in both `tools/z80sim.py` and
`tools/qforth.py`.

- CamelFORTH has `DEFER` but no `CATCH`/`THROW`, and `QUIT` cannot be redirected
  (`camel80h.azm`). The Mecrisp loader relies on `hook-quit` to report the error
  position and unwind nested loads. Add `CATCH`/`THROW` to the Camel kernel.
- Mecrisp's loader buffers 4 levels × 260 bytes (about 1 KB); check that this
  fits the bare-metal Camel memory map.
- Port differences to absorb: Mecrisp's `0 variable` and `buffer:` against
  Camel's `VARIABLE` (no initial value).

#### 10.4 SSP: S1 and S2 image slots and block device

- Raise `VDNUM` to 3 in the `hps_io` instance (a parameter; nothing under `sys/`
  changes). Slot 0 stays the Z-80's image (`$90`, RomWBW); slot 1 is SSP storage;
  slot 2 is the `.mrz` snapshot image (§10.6). Add `CONF_STR` entries such as
  `SC1,IMG,SSP Storage;` and `SC2,MRZ,SSP ROM Snapshot;` (`C` makes the main
  program remember the file, as on the `F` entries) and S1/S2 mount lines to
  `MrZ80.mgl`.
- A new SSP-side block device serving slots 1 and 2 (one unit each): a register
  block in the SSP map (in the regmap CSV) and a 512-byte buffer the RISC-V core
  addresses directly. Unlike today's `ld-read`, it needs no Z-80 park.
- An image may be mounted after the SSP firmware has started: the device reports
  a mount generation per slot, like `SSP_FILE_STAT` does for FC7 autoload.
- Simulation: a model of the `hps_io` block interface backed by a host file on the
  Verilator lane, so source and blocks load without feeding characters through
  the console.

#### 10.5 SSP: physical card

- Rule: the SSP uses the physical card only while it holds the Z-80 in reset
  through `ssp_z_reset_n`.
- `sd_controller` is reset by the board reset (`reset_sys | ~bin_loaded`,
  `MrZ80.sv:656`), not by the SSP's Z-80 reset. So the controller keeps working
  while the SSP holds the Z-80, but it is held in reset while no boot ROM is
  loaded, and an OSD reset kills a transfer in progress. Consider releasing it
  from the `~bin_loaded` term.
- Investigate a second, SSP-only port on the controller: a multiplexer on its
  register address, data in/out and read/write strobes, switched by "SSP holds
  the Z-80 in reset" (expected to cost tens of LEs). It avoids depending on
  bridge I/O requests while the T80 is in reset and one bridge request per byte.
  Give it the same registers as the §10.4 device so one SSP driver serves both.
  Check whether the controller's clock and the SSP register clock differ (if so,
  the crossing needs synchronisers).

#### 10.6 SSP: snapshot of the monitor ROM as an `.mrz` image

Capture the 128 KiB MROM (kernel plus the dictionary grown with
`compiletoflash`) as an image FC6 can load. It is taken from the monitor prompt,
never in the middle of a definition. Code and the initial values of variables
persist; the current values of variables do not. Because the kernel is part of
the image, a dictionary always travels with the kernel it was built against.

The firmware reads all of MROM already, so no new MROM port is needed. Two
destinations, both written through the §10.4 block device:

- **The FC6 file itself, mounted on slot 2.** The same `.mrz` file is named by
  FC6 and mounted as a disk image on S2 (an `MrZ80.mgl` entry for each, pointing
  at one file). An `.mrz` image is exactly 128 KiB (256 sectors), so the snapshot
  overwrites it in place; the next FC6 load, or the next launch through the MGL
  file, loads the new image. The firmware refuses a slot-2 image that is
  read-only or not exactly 128 KiB.
- **A slice the SSP can reach**, as 128 Forth blocks preceded by a one-block image
  header (magic, length, kernel hash, CRC). The slice copy is for handling on the
  host (extract, archive, turn into an FC6 file); it is never loaded back into
  MROM from the slice.

Mechanisms ruled out (checked against the Main_MiSTer source, `master` at
`61378e4`):

- `ioctl_upload_req`: the main program polls it only for arcade cores
  (`menu.cpp`, `MENU_SAVE_CHECK`: `is_arcade() && spi_uio_cmd(UIO_CHK_UPLOAD)`),
  so a computer core's request is ignored.
- The `S` letter on an `F` entry (`F[S][C][#]`, e.g. `FSC6`): after the load it
  creates `saves/MrZ80/<name>.sav` and mounts it on block slot 0, which would
  replace the RomWBW image at every FC6 load. It also never writes the loaded
  file itself.

This reverses part of D-32/D-35 and answers OQ-13: record it as a decision in
`doc/SSP_DESIGN.md` when implemented.

#### 10.7 Hardware and host changes

- **LBA3** in `sd_controller` and `hps_blockdev`: write-only at register offset 5
  (the write side is free in both; reads there stay `dbg_state` and `SIZE0`),
  cleared on reset and left at zero unless written, so existing drivers are
  unaffected. This lifts the 8 GB (24-bit LBA) limit. `hps_blockdev`'s 24-bit size
  report stays: host image files will not exceed 8 GB.
- **Host tool**: create an S1 image; partition a card or image; format;
  list/label slices; put and get blocks, text files and `.mrz` images; copy a
  partition between an image and a card. Add it and an empty S1 image to the
  `make dist` layout and `doc/BUILDING.md`.

Open question: `sd_controller` does not report the card's capacity, so on `$88`
`MKPART` cannot tell where the card ends. Either it places the partition after
the last existing one and trusts the requested size, or the controller gains a
way to read capacity from the card's CSD register.

Work plan (step 1 is independent; 3 and 4 build on 2; 5 on 4):

1. Line loader and `CATCH`/`THROW` for CamelFORTH.
2. Block interface (units, slices, `META`), MBR discovery, `MKPART`, `FORMAT`;
   RAM disk and CP/M units.
3. LBA3, CamelFORTH on the Forth partition via `$90`/`$88`, and the host tool.
4. S1 and S2 slots, SSP block device and its simulation model; MROM snapshot to
   the slot-2 image and to a slice.
5. SSP-only port on the physical card.

When user-visible behaviour lands, update `USER.md` and the reference documents
(`HARDWARE.md` for ports and registers, `doc/ARCHITECTURE.md` and
`doc/architecture/block.dot` for the new block device).

## Next milestone: RomWBW port

Once the three items above are resolved (reliable sustained memory access,
a working `NEXT` instruction to accelerate the FORTH inner interpreter used
for interactive testing, and a basic working front-panel LED display for
hardware visibility into the system), resume the top-level goal: port
RomWBW to this platform.

### Legacy cleanup (do alongside/after the RomWBW port begins)

As RomWBW's HBIOS takes over boot and memory management, strip out
remaining Grant Searle MultiComp legacy elements that RomWBW does not need,
notably:

- ~~The port-`0x38` boot-ROM-disable trigger (`n_RomActive`/`n_basRomCS` in
  `MicrocomputerZ80CPM.vhd`)~~ — done: the built-in boot ROM, `n_RomActive`
  and `n_basRomCS` have been removed; boot images now come only from the HPS
  ("Boot Rom Image") and the CPU is held in reset until one is loaded.
- ~~Any remaining non-Z-80 CPU support (6800/6502/6809 cores and their mux
  logic)~~ — done: the OSD CPU selector and the `cpu_type`-indexed signal
  muxes in `MultiComp.sv` have been removed; the Z-80 core connects directly.
