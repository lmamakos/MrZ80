# Dazzler — design and implementation notes

For people working on the core: how the Dazzler peripheral is built, how it was
verified, and the decisions behind it. How it behaves, and how to program it, is
in [`DAZZLER.md`](DAZZLER.md). The two documents share one set of section numbers:
§1–§13 are there and §14–§22 are here, so a `§` reference in the source code
points to one place only.

Two orientation choices have names used below and in the RTL. **V-1**: the low
nybble of a byte is the left-hand cell (§6). **V-2**: the four quadrants of a 2 KB
picture run left to right, then top to bottom (§8).

---

## 14. Block diagram

```
 Z80 bus (in MicrocomputerZ80CPM.vhd, clk_sys 50 MHz)

                                 ┌───────────────── dazzler (new VHDL) ────────────────┐
                                 │  ┌────────────────┐                                 │
 N_RESET (= sys reset) ──────────┼─►│ control regs   │      ┌─────────────────────┐    │
 cpuAddress ───┐                 │  │ enable, base,  ├─────►│ renderer            │    │
 cpuDataOut ───┼── OUT $0E/$0F ──┼─►│ format         │      │ own 800×526         │    │
 n_WR, n_MREQ ─┤                 │  └────────────────┘      │ counters,           │    │
 n_IORQ ───────┤                 │  ┌────────────────┐      │ cell decode,        │    │
               ├── mem write ────┼─►│ FB RAM 2048×8  ├─────►│ palette             │    │
               │   (snoop window)│  │ written by     │      └──┬───────────────┬──┘    │
               │                 │  │ snoop          │         │ status        │       │
               │                 │  └────────────────┘         │               │       │
               └── IN $0E ◄──────┼─────────────────────────────┘               │       │
                                 └─────────────────────────────────────────────┼───────┘
                                                                               │ dz_show,
                                                                               ▼ dz_r/g/b [7:0]
 MrZ80.sv:  VGA_R/G/B = (dz_show && !ssp_vdu_show) ? dz_rgb : video_cleaner_out
```

All new logic is in the `clk_sys` (50 MHz) domain — the same domain as the
video terminal and the Z80 bus observation. No CDC, no SDRAM involvement.

## 15. New file: `Components/DAZZLER/dazzler.vhd`

One entity, VHDL (so the GHDL lanes can elaborate it):

```vhdl
entity dazzler is
    generic (
        NYBBLE_LEFT_IS_LOW : boolean := true;  -- V-1 flip candidates
        QUADS_ASCEND_LR_TB : boolean := true   -- V-2
    );
    port (
        clk, n_reset   : in    std_logic;              -- clk_sys, system reset
        -- I/O port side (qualified by the core's new chip-select; reads
        -- are a pure combinational decode of rdata, so no n_rd is needed)
        addr           : in    std_logic_vector(7 downto 0);  -- cpuAddress(7:0)
        wdata          : in    std_logic_vector(7 downto 0);  -- cpuDataOut
        n_wr           : in    std_logic;     -- asserted-low $0E/$0F strobe
        rdata          : out   std_logic_vector(7 downto 0);  -- status, for $0E
        -- write-snoop side
        mem_wr         : in    std_logic;    -- raw CPU memory-write cycle
        mem_addr       : in    std_logic_vector(15 downto 0);
        mem_wdata      : in    std_logic_vector(7 downto 0);
        -- video side
        show           : out   std_logic;    -- page request (see §17 for precedence)
        r, g, b        : out   std_logic_vector(7 downto 0)
    );
end entity;
```

Internals:

* **Register file** — `en`, `base[14:8]` (A15..A9), `mode[5:0]` ($0F D5–D0:
  x4, size, bw/color, int, B, G, R), all written on `OUT` cycles, cleared
  by `n_reset`.
* **Snoop** — capture condition:
  `en = 1 and mem_wr = 1 and (mem_addr − base) < size` using 16-bit
  arithmetic (gives the wrap of §4 for free); write-through into FB RAM at
  the offset. Sized for the CPU's worst-case write rate; one capture per
  cycle is plenty at `clk_sys`.
* **FB RAM** — 2048 × 8, 1R/1W, common clock (inferred altsyncram; same
  idiom as `Components/TERMINAL/DisplayRam2K.vhd`). One M10K block.
* **Renderer** — free-running `horizTick/line` counters with the terminal's
  constants (`CLOCKS_PER_SCANLINE=1600`, `HSYNC_CLOCKS=192`,
  `VERT_SCANLINES=525`, `VSYNC_SCANLINES=2`), **never reset**, started
  with the terminal at FPGA configuration — the R44 lock trick, so  `show`
  never breaks sync. The vertical wrap must match the terminal's off-by-one
  (`> VERT_SCANLINES-1` → 526 lines/frame). Derives its own ×2 pixel tick
  (CE_PIXEL is
  also available if simpler). Computes, per pixel tick: inside-picture-box?
  → cell (x, y) → inverse-map (§16) → FB byte → sub-cell nibble/bit →
  palette → `r,g,b`; outside the box (still on-page): black.
* **Status bits** — `D7 = not cell_y(0)` sampled at the last vsync for
  stability; `D6 = not vblank[0..59]`-window during vertical back porch;
  `D5..0 = '1'`.

## 16. Cell decode (renderer inverse map)

With `n` cells/side (§9), `box = 384`, `cellpx = 384/n`:

```
x = (px − 288) / cellpx          y = (line − 83) / cellpx        (0..n−1)

2K modes:   q  = 2·[y ≥ n/2] + [x ≥ n/2]   (§8 order TL,TR,BL,BR)
            xq = x mod (n/2)               yq = y mod (n/2)     quadrant-local
512 modes:  q = 0,  xq = x,  yq = y                            whole screen

normal mode: off = q·512 + yq·16 + ⌊xq/2⌋    nibble = low if xq even else high
×4 mode:     off = q·512 + ⌊yq/2⌋·16 + ⌊xq/4⌋
             bit  = PATCH[xq mod 4][yq mod 2]   (§7 patch table)
```

Both modes use exactly 16 bytes per quadrant row, which is what makes the
`·16` term common to them (normal row = 32 cells = 16 bytes; ×4 row-pair =
64 cells = 16 bytes).

## 17. Integration — edits to existing files

1. **`MicrocomputerZ80CPM.vhd`**
   * One chip-select beside the others (§"CHIP SELECTS GO HERE"), covering
     the pair as a 2-port window (the peripheral distinguishes `$0E/$0F`
     from `addr(0)` itself):
     `n_dazzlerCS <= '0' when cpuAddress(7 downto 1) = "0000111" and (n_ioWR='0' or n_ioRD='0') else '1';`
   * Instantiate `dazzler` with `dz_mem_wr <= not n_memWR` — i.e.
     `n_WR = '0' and n_MREQ = '0'` (raw bus cycle — see note below),
     `addr => cpuAddress(7 downto 0)`, `n_wr => n_dazzlerCS or n_ioWR`,
     `n_reset => N_RESET`.
   * Add a leg to the `cpuDataIn` mux, above the memory legs:
     `dazzlerDataOut when n_dazzlerCS = '0' else …` (IN `$0F` reads
     `$FF` — the unclaimed-register leg).
   * New entity ports: `dz_show`, `dz_r`, `dz_g`, `dz_b` (out, 8-bit).
   * Note: the snoop deliberately uses the plain `n_WR ∧ n_MREQ` term, so
     MMU-promoted I/O writes (`$B0–$BF` data port) are *not* captured; the
     picture window is defined as ordinary memory writes only.
2. **`MrZ80.sv`**
   * Wire `dz_*` from the core instance; route `video_cleaner`'s outputs to
     `clean_r/g/b` wires instead of directly to the ports; final mux at the
     8-bit output, after the cleaner:
     `assign VGA_R = dazzle_show ? dz_r : clean_r;` (same G/B) with
     `dazzle_show = dz_show & ~ssp_vdu_show;` — SSP monitor outranks the
     Dazzler page (R48 ruling), and both keep sync continuous because they
     share the cleaner's timing inputs.
   * No change to `CE_PIXEL`/`hs`/`vs`/blank sourcing, keyboard routing, or
     the R44 pre-cleaner mux (terminal/SSP stay 2-bit as today).
3. **`MrZ80.qsf`** — `set_global_assignment -name VHDL_FILE
   Components/DAZZLER/dazzler.vhd` (mechanism 2 of `AGENTS.md`).
4. **`sys/` is not touched.**

Reset wiring gives the intended semantics for free: `N_RESET` is
`~(reset_sys | ~bin_loaded)` — the **system** domain. OSD Reset /
`RESET SYSTEM` (~1.3 ms) therefore clears enable, registers and the FB
RAM; the monitor's `RESET CPU` (vent + trampoline) does not touch the
Dazzler, so the picture survives a CPU reset exactly as it survived a
CPU-reset on the original board.

## 18. Resource estimate

~1 M10K block (FB) + a few hundred ALMs (decode + renderer). Negligible
against current usage (`doc/OVERVIEW.md` §8).
No timing risk: everything is single-clock at 50 MHz with the same
constraints the terminal already meets.

## 19. Verification plan

### 19.1 New GHDL lane — `make -C sim dazzler`

`sim/tb_dazzler.vhd` (run by `sim/run_dazzler.sh`) drives synthetic bus
cycles and clocks. Passing today: enable/`show`, cell colors and widths,
quadrant sample points, disabled-window write rejection, 16-bit wrap,
`IN $0E` low bits, and the vertical cell-scan regression (row 1 cell color
checked one cell-row below the top by line-period alignment — added after
hardware showed cell rows not advancing; the gate must be the line index,
not the box window, since a line-end lies outside the horizontal window),
and the frame-period lock (measuring the cell(0,0) burst gap across the
wrap gives exactly 521×1600 clks — the terminal's 526-line frame; this is
the check that would have caught the slow upward scroll seen in hardware).
The fuller matrix:

| # | Test |
|---|---|
| A | Power-on state: disabled, base 0, mode 0, `show=0` |
| B | Port writes/read-back; `IN $0E` values; `IN $0F` ⇒ `$FF` by the default leg |
| C | Base encoding vectors (`$80→$0000`, `$81→$0200`, `$88→$1000`) |
| D | Normal-mode capture: all 16 RGBI colors + 16 greys; FB byte checks + pixel assertions at sampled coordinates (edges/corners of the box) |
| E | ×4 capture: bit-patch geometry — each of D0..D7 alone lights exactly its documented cell |
| F | 2K quadrant routing: sentinel byte per quadrant, assert screen position (V-2 oracle) |
| G | Window edges: last/first byte in-window, out-of-window, disabled, 16-bit wrap; promoted-I/O writes ignored |
| H | `IN $0E`.D7 row-parity and D6 EOF timing against the raster; system reset clears; CPU-domain reset leaves state |
| I | Live mode/base switching mid-frame without sync disturbance; page `show` vs `ssp_vdu_show` precedence |
| J | Vertical cell scan at all three resolutions: cell color asserted at several cell rows (guard against the row-advance gate regressing) |

Mutation pass on the snoop window arithmetic and quadrant decode, in the
style of the existing lanes. Lane wired into the full `make -C sim` loop.

### 19.2 Synthesis

`tools/build.sh synth` clean (no new warnings beyond the standing 18010s);
record pre-fit utilisation.

### 19.3 Hardware — demo + bench checklist

`testing/dazzldemo.azm` (built with `tools/z80asm.sh`; commit the .bin
with it as a deliberate deliverable, per the `AGENTS.md` exception):
vertical RGBI bar field, grey wedge (same bytes in B&W), solid R/G/B/white
quadrants, cell checkerboard (white, `0Fh`/`F0h` byte rows — a flat `AAh`
fill would be uniform green, both nibbles being `Ah`), fine ×4 stripes at
512 B and 2 K,
and enable-toggle page swaps ×4 — all four modes, live base/mode changes.
(A moving-pattern animation is deferred; a live-busy sweep is trivial to
 add.) Bench checklist (new section in this document, run and signed like
 R47's §4.4) — hardware session 2026-11-06:

 * **PASS** page swaps are sync-stable, terminal content intact underneath
   (per-stage terminal flashes with stage tags, plus ×4 page swaps)
 * **PASS** V-1 and V-2 closed: bars unmirrored, quadrants
   TL=red/TR=green/BL=blue/BR=white, checkerboard seams aligned —
   orientation generics confirmed at their defaults
 * **PASS** `IN $0E` frame hooks usable by a timing-sensitive program
   (the demo's frame sync drives every stage delay)
 * **PASS** images stable — no scroll (required the renderer to mirror the
   terminal's 526-line vertical wrap; see §11)
 * **TODO** `RESET CPU` keeps the picture; `RESET SYSTEM` clears it; SSP
   monitor outranks the page
 * **TODO** Kaleidoscope / Life reference programs (owner originals, if
   ever located) as an independent orientation cross-check

## 20. Documentation updates to follow in the implementation round

`HARDWARE.md` port table (+ `$0E/$0F` rows and the picture-window note),
`doc/ARCHITECTURE.md` block + port map, `doc/OVERVIEW.md` feature line,
`README.md`; `build_id.v` re-stamped in its own commit per the AGENTS rule
(the core netlist changes). Nothing is pushed, per standing rule.

## 21. Open questions — all resolved (owner rulings, 2026-11-06)

* **OQ-D1 — CLOSED.** V-1 (nybble left = low) and V-2 (quadrant order)
  confirmed correct on hardware; generics stay at their defaults (kept as
  documented flip candidates).
* **OQ-D2 — CLOSED.** Owner confirms `$0E/$0F` are free; no need to
  re-open at RomWBW port time beyond a normal port-map sanity pass.
* **OQ-D3 — CLOSED.** No dedicated front-panel "Dazzler clear" function;
  the existing system resets already clear the page (per design §12:
  RESET SYSTEM clears, RESET CPU does not).
* **Cell aspect** — owner ruling: keep cells pixel-square exactly as
  specified (the ~20% vertical stretch is the 4:3 display chain's doing,
  not the core's); no aspect-compensated box.

## 22. References

* Cromemco, *TV DAZZLER Instruction Manual*, Rev. C, 1976 —
  `doc/cromemco_dazzler_manual_text.pdf` (in-repo primary source; ports
  p. 2–3, element coding p. 3–4, troubleshooting DMA structure p. 5+).
* Wikipedia / HandWiki, *Cromemco Dazzler* — ports 0E/0F, 1 Mbit/s DMA,
  mode matrix (secondary).
* WorldPhaco, *The Cromemco Dazzler, Re-born* (2020) — working modern
  reproduction; confirms `base = port[6:0]×$0200` ($81→$0200, $88→$1000),
  the 4×2 ×4 byte patch (bits D0,D1/D2,D3 then D4,D5/D6,D7), byte 0 =
  top-left, non-sequential quadrants, and the timing quirks quoted in §12.
* Steve Ciarcia, "The Cybernetic Crayon," *BYTE*, Dec 1976 (referenced by
  the manual; not re-checked here).
