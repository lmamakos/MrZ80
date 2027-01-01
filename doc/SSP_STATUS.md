# SSP_STATUS — state, plans and hand-off for the System Support Processor

Updated: **2026-12-28** (R58 and R59 confirmed on hardware, owner: 96 KB of RAM, the monitor beside a running Z80, hooks, the profiler, `^]` on both
serial ports; the new monitor's message on an older core is tested in simulation only, by the owner's choice) · **2026-12-27** (a second serial port at `$84`: the SSP's serial console is the port at `$82`, and its RTS stays on while
the monitor reads it, `ssp_top.ser_own`; `HISTORY.md`, "Two serial ports") · **2026-12-27** (**96 KB of RAM for the SSP** (R59), registers only by name, the profiler in RAM; new core build with the current
monitor built in; needs the new `.mrz` and core together — §4.11) · **2026-12-27** (**the monitor works beside a running Z80** (R58): entry on the video terminal without a park,
`RUN`/`STOP`, breakpoint hooks served by a background task at every prompt, the profiler as a background task with
a view opened on demand; user manual `doc/SSP_MANUAL.md`; simulation only, firmware only, no core change — §4.10) · **2026-12-27** (a Z80 profiler as a loadable Forth source, `ssp/fw/apps/profile.fs`: a
prototype, works on hardware, owner — §4.9) · **2026-12-25** (branch `perf-scrollback`, confirmed on hardware, owner: the monitor has words
for the performance counters at port `$D9`, and `BP-PERF-START`/`-STOP`/`-LAP`/`-BREAK` hooks
that measure any program between two breakpoints; its own screen scrolls back 48 lines; `T80s`
now drives its `MC`/`TS` exports, which `STATUS` had always read as 0) · **2026-12-23** (the monitor's screen has a title line, `OSC 0`/`OSC 2` set its text, and the 16
indicators; `doc/TERMINAL_DESIGN.md` §16, confirmed on hardware) · **2026-12-23** (the serial relay used with Serial Escape On lost most of a
burst sent without pauses; fixed in `ssp_uart.v`; `vttest` runs without visible losses on hardware with Serial
Escape On, owner; ZMODEM transfers work with Serial Escape Off, 2026-12-27; with it On, a `^]` in the data
is taken as the escape — `SSP_DESIGN.md` §17 R56) · **2026-12-23** (branch `vt220-terminal`: `ssp_vdu` is now a second
`Components/VT220/vt_core.vhd`, same byte ports; `doc/TERMINAL_DESIGN.md`,
confirmed on hardware with V1 and V2) · **2026-12-22** (the monitor image is compiled in an emulator, in
seconds, and no longer part of the FPGA build — §7.1, `SSP_DESIGN.md` §17 R55) ·
**2026-12-22** (the Life bench moved out of the monitor into a source
file, `forth_rom.mif` rebuilt; `T`, `PANEL`, `R name value` and SSP Source File
run on hardware, owner) · **2026-12-20** (the source loader's core moved to the shared
`forth/storage/loader.fth`; monitor behaviour unchanged — §4.7) · **2026-12-10** (**Forth source loader** (R53): OSD "SSP Source File" / "SSP
Autoload", `ssp_filedl.v`, `ssp/fw/apps/loader.fs`, `tools/mkforthlib.py`;
simulation only, not on hardware — §4.7) · **2026-12-09** (Life benchmark, SSP leg rewritten: 32 board cells per
word, Dazzler x4 mode, four fixed cases; 7.8 / 3.8 ms per generation on the
Dazzler (soup / R-pentomino) and 1.2 / 0.49 ms on the panel on the p1a lane,
`lifebench_check.py` green; `forth_rom.mif` rebuilt; not on hardware.  All
targets are tabulated in `bench/life/README.md`: Z-80 assembly 33.8 ms,
CamelFORTH `camelf` 337 / `camel80` 544 ms, BASCOM 1236 ms, MBASIC 18.9 s
(Dazzler soup, emulation).  It stays part of the monitor until the SSP Forth can load text --
owner) · **2026-12-09** (Conway's Game of Life benchmark, SSP leg -- `bench/life/ssp/`:
a port of the CamelFORTH bit-plane + front-panel engine (blocks 50-63), same
SEED/RNDX/SPARK so seed 1234 gives the same board on every target; verified
end-to-end on the p1a lane by `lifebench_check.py` (36 checks green: Dazzler 64x64
and panel 32x8 engines, guards, suites, timing calibrated to ~12.6 ms/gen Dazzler
and ~5.6 ms panel -- native RV32 is ~25x faster than interpreted Z80 CamelFORTH on the
same engine). monitor.fs now includes the bench and `forth_rom.mif` is regenerated
-- §7) · **2026-12-02** (the **instruction history** and the monitor's `T` command:
a hardware ring of the logical and physical address of every executed instruction,
with a repeat count, plus `A F BC DE HL SP IX IY` for the newest 1024 -- D-45;
simulation-green, not on hardware, not committed — §4.6) · **2026-11-23** (every `PANEL` lever also answers to its function's name
-- `PANEL EXAMINE`, `DEPNEXT`, `RUN`, `RESET CPU`, ... -- owner directed; firmware
only, simulation-green, not committed — §4.5) · **2026-11-21** (R51: a **virtual front panel** -- the SSP drives the switch
interface through bridge registers, monitor command `PANEL`, so the panel engine is
testable and demonstrable before the board exists; simulation-green, not on
hardware, committed `3cf6628` — §4.5, D-44, §17 R51) · **2026-11-16** (R50: breakpoints and
the front-panel macro sequencer built and simulation-green, committed `b108669`, not
on hardware; the board pin is ignored by `FP_LIVE` = 0 until the board exists — §4.3,
§4.5, §5; the R49 review that preceded it is §17 R49) ·
previously **2026-11-06** (R47 monitor `RESET CPU` / `RESET SYSTEM` + command-prefix
matching), **owner-checked on hardware and committed** · Everything through R46 is committed on `main` locally (R39–R46, merged
from `r24-p1b`; **not pushed**), and so is R47 (still **not pushed**) · Phase **P1b**; M4 (single-step) and M3 (physical
memory) done in simulation and **reported working on hardware** (owner,
2026-10-31); R43 owner-checked on hardware (2026-11-01).

## 0. How to use the SSP documents

There are two SSP documents. Each has a different job and a different update
rule:

| Document | Answers | Update rule |
|---|---|---|
| `doc/SSP_DESIGN.md` | **What and why.** Architecture, decision table (D-xx, §2), register model (§6, with the generated `doc/SSP_REGS.md`), semantics (§7–§11), requirements ↔ benches (§13), open questions (§14), phasing (§15), and the round log (§17). | Edit spec sections only when a design decision changes, marking superseded text with `[Rn erratum: …]` (never rewrite history). Append one §17 entry per round recording decisions, rationale and results. Section numbers §1–§15 are cited from source files — keep them stable. |
| `doc/SSP_STATUS.md` (this file) | **Now, next, how.** Current state, the active milestone's plan and checklist, the next milestone's plan, backlog, owner questions, hazards, commands, conventions, environment. | Rewrite freely: it must always describe the present. Update §1–§5 at the end of every session (it is the hand-off). When a milestone completes, record its outcome as a §17 round in the design doc and shrink its plan here to a one-line entry in §1. |

Companions (stable references): `doc/SSP_REGS.md` (generated from
`ssp/regs/ssp_regs.csv`, never hand-edit), `doc/SSP_PANEL_UX.md` (panel UX,
P2), `doc/t80_reg_debug_vector.md` (T80 `REG` vector), `doc/SDRAM_REWORK_PLAN.md`
(SDRAM client roadmap), `doc/SSP_RISCV_REVIEW.md` (historical review).
Planning documents are not kept outside `doc/`.

**Reading order for a new session:** this file §1–§6, then `AGENTS.md`
(project rules), then the `SSP_DESIGN.md` sections the active milestone cites.

---

## 1. Current state

### 1.1 Milestones

| Phase / milestone | State |
|---|---|
| P0 core bake-off | Closed R23: FemtoRV32-gracilis (D-37), `ADDR_WIDTH=30` (D-34); picorv32 vendored as fallback |
| P1a "first light" | Closed R35: on hardware, escape → park → examine/deposit → resume; OM-off transparency proven |
| R36 | Terminology pass ("Z80" not "guest", "RV RAM" not "DTCM") |
| P1b M1 (R37) | Done: monitor `I`/`O`/`MAP`/`PHY`/`LOG` + color stubs; port I/O independent of address mode; smoke Part E |
| P1b M2 | **Shelved R38**: direct MMU frame taps + `MAP_CHANGED` IRQ (regmap slots reserved, read 0) |
| P1b M4 single-step (R39) | **Done**, owner-checked on hardware (details: `SSP_DESIGN.md` §17 R39) |
| P1b M3 physical memory client (R40) | **Done**, owner-checked on hardware (details: `SSP_DESIGN.md` §9.2 "as landed", §17 R40) |
| R41 monitor `U` (unassemble) | **Done**, owner-checked on hardware (2026-11-01). Shared source with CamelFORTH: `forth/disasm/` (§17 R41) |
| R42 `S` shows the next instruction | **Done**, owner-checked on hardware (2026-11-02). A deferred hook keeps `S` independent of the disassembler (§17 R42) |
| R43 MROM 128 KiB + OSD ROM mount | **Done**, owner-checked on hardware (2026-11-01): OSD mount, Reset SSP, words compiled with `compiletoflash` survive the reset. Simulation: `dl-path`, 5 mutants killed; full suite green; Quartus build reviewed (§17 R43) |
| R44 video console + OSD entry; terminal + ACIA work for RomWBW | **Done**, owner-checked on hardware (2026-11-02). Simulation: `vdu`, `terminal` (14 mutants killed); Quartus build reviewed (§17 R44) |
| R46 cooperative multitasker (vendored Mecrisp `multitask.txt`) | **Done**, owner-checked on hardware (2026-11-02): `F`, `task:`, `multitask` echo fine, and a 500 ms port-`FF` blink task leaves terminal output smooth. Simulation: `smoke-p1a` Part I; qemu. The watchdog task is next (§4.2) |
| R45 monitor colors; LF-scroll fix; build tooling | LF-scroll fix **done, on hardware** (part of the owner's R44 test, 2026-11-02). Monitor colors **done**, owner-checked on hardware (2026-11-02): operator input bright green, monitor output bright blue (`col-*` in `monitor.fs`). `make -C ssp/fw` builds the image and factory ROM |
| R47 monitor `RESET CPU` / `RESET SYSTEM`; command-prefix matching | **Done**, **owner-checked on hardware (2026-11-06)** — the §4.4 checklist passed. `RESET CPU` reuses the `G 0` vent (no new RTL); `RESET SYSTEM` is new: `CTRL.SYS_RST_REQ` (bit 10) → `ssp_top.sys_rst_req` → the `ssp_sys_reset` stretch in `MrZ80.sv` (`STATUS.SYS_RST`, bit 22, reads it back). Every command now also answers to a unique prefix; ambiguous words list their candidates. Simulation: `smoke-p1a` Parts J–J5 (50 checks), `seam-check` +4 assertions, 13 of 14 mutants killed (§17 R47) |
| R50 breakpoints + front-panel engine (D-43) | **Built, simulation-green; not on hardware; committed (`b108669`).** Breakpoints: `ssp_bp.vhd` (physical compare, JR $ injection), T80 `insn_start` export, bridge hit hand-over, monitor `B`/`BC`/hit report/`G` over a breakpoint. Panel: `fp_capture.v` (framing, signature, debounce, encoder) stubbed by `FP_LIVE` = 0, `fp_engine.v` (every lever but S28/S29) working with the RV in reset, sense ports `$F8-$FF`. Benches: `make -C sim bp`, `make -C sim panel`, smoke Part K; 29 mutants, all killed (§17 R50) |
| R51 virtual front panel (D-44) | **Built, simulation-green, Quartus-clean (17,005 ALMs, all slacks positive); run on hardware (owner, reported 2026-12-22); committed `3cf6628`.** Since 2026-11-23 every lever also has a name (`PANEL EXAMINE` = F1+, ...; firmware only, not committed). Bridge `FP_VCTRL` / `FP_VFRAME0-2` feed `fp_capture`'s scanner in place of the board pin (same checks, debounce, encoder, engine, sense ports); `FP_SCAN` / `FP_RAW0-2` diagnostics; ~2 s dead-man on the virtual escape toggle; monitor `PANEL`. Benches: `make -C sim panel` (+14 virtual-board checks), smoke Part L |
| Instruction history, monitor `T` (D-45) | **Built, simulation-green, Quartus-clean (17,338 ALMs, 381 of 553 RAM blocks, all slacks positive); run on hardware (owner, reported 2026-12-22); not committed.** `ssp/rtl/ssp_hist.v` records every instruction start (logical + physical address, repeat count; 4096 entries) and `A F BC DE HL SP IX IY` for the newest 1024, passively from `ssp_bp`'s `istart` pulse and the T80's existing `REG` export -- no T80 change. Bridge `HIST_CTL/STAT/IDX/ENT0-5`; monitor `T [n] [R]`, `T CLEAR/ON/OFF`. Benches: `make -C sim hist`, `bp` cases 10-13, smoke Part M. §4.6 |
| Breakpoint hooks (D-46) | **Built, simulation-green, works on MiSTer hardware.** `B n aaaa [t] WORD` runs a Forth word on a hit and lets the Z80 go; bridge `BP_HOOK` (0x184) keeps the Z80's console with it; word called as `( n type paddr pc by -- )`, `BP-STOP` makes the hit interactive. ~33 us hold per hit (p1a lane). Smoke Part N. Limits: not served at the `F` prompt; `^]` is not recognised while the Z80 is parked (§4.3) |
| Performance counter words and hooks | **Built, simulation-green, Quartus-clean (24,678 ALMs, 476 of 553 RAM blocks, all slacks positive); confirmed on hardware (owner, 2026-12-25).** `ssp/fw/apps/perf-port.fs`, `perf-hooks.fs`, shared core `forth/perf/perf.fth`; smoke Parts S, T. A hook word can have a word run once after the `BREAK` line (`m-hafter`). The built-in monitor (`forth_rom.mif`) does not have the words: mount `mrz80-ssp.mrz` |
| R53 Forth source loader (D-47) | **Built; works on hardware, autoload included (owner, 2026-12-22).** OSD index 7 file → SDRAM `0x7000000` without a reset; blocks and delimited text; autoload. Benches: `make -C sim filedl loader`, smoke Parts O, P. §4.7 |
| R54 Z80 register write, monitor `R name value` (D-48) | **Built, simulation-green, Quartus-clean (18,093 ALMs, all slacks positive); run on hardware (owner, reported 2026-12-22); not committed.** T80 `DIRSet`/`DIRUnhalt`/`DIR` port (after Sorgelig's MiSTer T80 in the Amstrad PCW core, with the EXX permutation, write-back drop and NOP-end state added); bridge `WR_REG0..6` + `REG_CTL` with a hardware settle (one injected NOP step, PC/R restored); `ssp_bp` `nop_inj`; monitor `R name value`, `*HALT*` in `R`. Benches: `make -C sim regwrite` (real T80, 8 cases, 6 mutants killed), smoke Part R; every other lane green. Factory ROM regenerated. §4.8 |
| R52 SSP core RV32IMC fixes | **Built, simulation-green, Quartus-clean (17,441 ALMs, all slacks positive); not on hardware.** Local derivative `Components/RISCV/femtorv32_gracilis_mrz80.v`: `MULHSU` signedness; `ECALL`/`EBREAK`/`C.EBREAK` trap to `mtvec`, `WFI` no-op, `MRET` exact, writable `mepc`, `mcause` codes. Mecrisp cycle-identical. §9.1, `SSP_DESIGN.md` §17 R52 |

### 1.2 What is on hardware

The owner rebuilt and flashed through R40 and reports the M1 (`I`/`O`/`MAP`/
`PHY`/`LOG`), M4 (`S`) and M3 (physical `E`/`D`) commands working
(2026-10-31). The committed factory ROM (`ssp/fw/forth_rom.mif`) was
regenerated for R42 (adds `U` and the `S` mnemonic), and again for R43 (same
monitor on the 128 KiB map, window `0x5000..0x20000`). The owner confirmed `U` on
hardware (2026-11-01). R43 is **owner-checked on hardware** (2026-11-01): the
OSD **SSP Monitor ROM** mount works, **Reset SSP** works, and words compiled
into the ROM with `compiletoflash` survive the reset.
**R44 and R42 are owner-checked on hardware (2026-11-02):** the video console
and OSD entry, the Z80 terminal's keyboard (with the LF-scroll fix applied),
RomWBW with two consoles, and the mnemonic on each `S` line. R45 monitor colors and R46 multitasker are
owner-checked too (2026-11-02, mount of `build/mrz80-ssp.mrz`, no bitstream
rebuild): colors as specified; `task:`/`multitask` at the `F` prompt, and a
background task toggling Z80 port `FF` every 500 ms (via `m-io!`, Z80 parked) with
terminal output unaffected.
The key-break path of a long `U` is still not in the smoke. Not exercisable on
hardware yet: real INT sources (none exist; the step-time INT mask is proven in
simulation only). R44 Quartus build (reviewed): 14,191 ALMs (34 %), 345/553
M10K (62 %), 49 % of block-RAM bits; no negative slack; clk_sys setup slack
2.2 ns (R43 fits ranged 1.3-2.5 ns: fit-to-fit variation, watch it).

**R47 (resets, prefix matching) is owner-checked on hardware (2026-11-06):** the
§4.4 checklist passed — `RESET CPU` restarts the Z80 with the MMU map, ports and
memory kept, `RESET SYSTEM` restarts the whole core with the loaded image
restarting by itself, and the refusals (`RESET`, `RES`, `RE`, `RXYZ`, `B`, junk
after a target) and the prefix forms all behaved as specified. Rationale, the
panel contract and the round's log: `SSP_DESIGN.md` §7.3, §10.2b, §17 R47. The
factory ROM `ssp/fw/forth_rom.mif` has been regenerated for it. `RESET CPU` needs
only that image to be mounted (it reuses RTL already in the field); `RESET SYSTEM`
needs the new bitstream — in the R46 RTL `CTRL` is 10 bits wide, so a write of
bit 10 is silently ignored and the monitor will print `SYSTEM RESET FAILED`.
R47 `tools/build.sh synth`: successful, 0 errors, 112 warnings — all the pre-existing
`18010` power-up class from `jt49`/front-panel registers; nothing about the new
`sys_rst_req` seam. Pre-fit estimate 16,153 ALMs (compare post-fit figures only
with post-fit runs).

### 1.3 Repository and build facts

- Register map: `ssp/regs/ssp_regs.csv` is canonical (75 regs / 165 fields
  at R50). `make -C sim regmap regmap-check` regenerates and drift-checks.
- RTL: `ssp/rtl/` (`ssp_top.v`, `ssp_bridge.v`, `ssp_uart.v`, `z80_bus_mux.vhd`,
  `ssp_tramp.vhd`, `ssp_sdp_ram.vhd`, generated `ssp_regs.vh`/`_pkg.vhd`),
  integrated in `MicrocomputerZ80CPM.vhd` and `MrZ80.sv`; T80 park gate in
  `Components/Z80/T80.vhd` (R25).
- Firmware: Mecrisp-Quintus port in `ssp/fw/`; monitor in
  `ssp/fw/apps/monitor.fs` (`E D G R I O MAP PHY LOG S U F ?`, plus
  `RESET CPU` / `RESET SYSTEM` and unique-prefix matching since R47, `B` / `BC`
  since R50, `PANEL` since R51, `T` instruction history since D-45).
  monitor.fs may
  contain `\ @include <repo-relative file>` lines, expanded by
  `sim/ssp/dictbuild.sh` (the shared disassembler core, the multitasker and
  the source loader). The Life bench `bench/life/ssp/lifebench.fs` is a separate
  source file since 2026-12-22, loaded with OSD "SSP Source File".
- Verification: Verilator lanes in `sim/ssp/`, GHDL lanes in `sim/`
  (commands in §7).

### 1.4 Known gaps

- **R54 register write is simulation-only.**  The T80 side is proven on the real
  core (`make -C sim regwrite`); the bridge settle sequence and the monitor run only
  against the BFM twin (smoke Part R), and the bridge-to-T80 path through
  `MrZ80.sv` is covered statically (`seam-check`).  Hardware check: §4.8.

- **R52 core fixes are simulation-only.** The derivative changes no instruction
  Mecrisp executes in normal operation (cycle-identical on the p1a lane), so the
  hardware check is a smoke boot plus, optionally, the trap test in
  `SSP_DESIGN.md` §17 R52. Remaining RV32IMC gaps (no misaligned or
  non-`SYSTEM` illegal-instruction traps, absent CSRs) are listed in
  `Components/RISCV/PROVENANCE.md`.

- **The instruction history (D-45) is simulation-only.**  The event stream and the
  registers are proven on the real T80 and MMU (`make -C sim bp`, cases 10-13:
  prefixes, `DJNZ`/`LDIR` iterations, HALT, interrupt wake, remapped addresses,
  every register including right after the instruction that wrote it); the buffer by
  `make -C sim hist`; the monitor path against the Z80 BFM (smoke Part M, which
  models only A and SP).  Not stored: `R`, `I`, `IFF`, `IM`, the shadow `AF'/BC'/DE'/HL'`
  (only the active set), and `PC` beyond the address itself.  The block-RAM page is
  not reachable by physical address, so a `T` line for code there reads its bytes by
  logical address, and says `(NOT MAPPED NOW)` if the map has changed since -- the
  SDRAM branch of that logic is not exercised by any simulation (the BFM's code is
  all on the block-RAM side), only the physical read path it uses is (Part G).

- **R51 is simulation-only** (the virtual panel, D-44): smoke Part L drives it through
  the real `fp_capture` and `fp_engine` against the Z80 BFM; nothing has run on the
  CPM core with the real T80 yet (the sense-port path itself is covered by
  `integ-core`).  The p1a model now contains `fp_capture`, which makes every p1a lane
  ~28 % slower per simulated cycle (measured 14.7 s vs 11.5 s for 20 M cycles).
- **R50 is simulation-only.** Breakpoints need a new bitstream and the regenerated
  factory ROM (or a mount of `ssp/fw/build/mrz80-ssp.mrz`) for the §4.3 check.  The
  panel engine cannot meet hardware until the board exists: `FP_LIVE` = 0 keeps every
  panel input inactive, and the framing in `fp_capture.v` rests on an assumed
  one-shot (OQ-27).  The p1a lane's breakpoints are a behavioural twin in
  `z80_bfm.v`; the RTL itself is proven only by `tb_bp` (real T80 + MMU) -- the
  bridge-to-T80 path through `MrZ80.sv` is covered statically (`seam-check`).
- **R50: a park shows a register loaded from memory one instruction late** (T80
  write-back in the next M-cycle's T1; §17 R50).  `R` after a data breakpoint on a
  load shows the old value.

- **Dictionary space and REPL speed.** The monitor dictionary is 24,244 bytes (R46);
  since R43 the window is 110,592 bytes (`0x5000..0x20000`). Mecrisp searches
  the dictionary linearly for every token, so typing in the raw Forth (`F`) is
  slower and a dictionary build takes longer (~3 min) as it grows. Monitor
  commands themselves are compiled and unaffected.
- **R44 video console limits.** The monitor's screen is exclusive (not a
  mirror of the serial console). If the monitor firmware hangs while it owns
  the video console, the Z80's screen and keyboard stay hidden until **Reset
  SSP** (the park itself is released by WDG_PARK; the D-13 question in §5 also
  covers console demotion). Simulation covers the byte port with a model and
  the terminal RTL separately (`terminal`); the screen switch in `MrZ80.sv` is
  covered statically (`seam-check`) and on hardware only.
- **R43 mount limits.** A mount replaces the ROM completely (no copy of the
  factory image is kept: recovery = mount another file or reload the core).
  Words compiled into the ROM on the board are lost at core reload or the next
  mount; there is no way to save the ROM back to the SD card (MiSTer core
  uploads are core-specific in Main). A mounted image built against an older
  register map is not detected (no image header, owner ruling R43).
- `U` shows branch targets as their low 16 bits (logical); under `PHY` that is
  the low 16 bits of the physical address, not a Z-80 address (the core is
  address-space agnostic; documented in `forth/disasm/README.md`).
- The `S` mnemonic is installed into a RAM vector (`m-after-step`) by `init`
  (`m-dis-reg`), not while the dictionary is built: a RAM variable set during the
  build is lost at power-up. A section that registers itself must be called from
  `init`.

- **WDG_PARK expiry** only latches `park_dead_l`; D-13 says it also demotes
  the console and releases the firmware hold. Awaiting an owner ruling (§5).
- Physical examine/deposit works on the SDRAM window only (§3); the monitor
  UX for it (modal PHY/LOG vs per-command verbs) is deliberately still open
  (OQ-24).
- **R47 `RESET SYSTEM` is proven against a behavioural twin of the reset latch,
  not the real one.** `sim/ssp/p1a_sim_top.v` models the `ssp_sys_reset`
  stretch; `sim/check_seam.py` guards statically that the real net sets that
  latch, that `reset_sys` contains it and that `ssp_top.rst_n = ~reset_sys`.
  The ~1.3 ms stretch on the board (65,535 `clk_sys`) and the auto-restart of the
  loaded image are hardware-only until the owner runs them.
- **R47 `RESET SYSTEM`'s failure path deafens the monitor for 100 ms** (a
  `TICK_US` busy wait, because there is no timer/IRQ for it). On the p1a lane the
  128-byte RX FIFO overruns if the harness keeps typing, so Part J4 paces with
  `+QUIET=5500000`. Real-world effect: an ignored request costs 100 ms of console.
- **R47 surviving mutant:** `ungated` (`sys_rst_req = ctr[...]` instead of
  `ctr_eff[...]`) is not caught by any console-level test, because the RV is the
  only CTRL writer on this core, so the sovereignty gate (`ssp_active &&
  rv_ctrl_ok`) has no observable effect from the monitor. The gate is kept as
  defence in depth — the same reasoning and the same status as R39's `int_hold`
  survivor.

### 1.5 Baseline: what exists and where

| Area | State |
|---|---|
| Cores | FemtoRV32-gracilis (selected; since R52 the build compiles the local derivative `femtorv32_gracilis_mrz80.v`, the vendored file stays verbatim) and picorv32 (fallback, no longer simulated: the P0 stub lanes were retired R43) in `Components/RISCV/`, provenance in `PROVENANCE.md` |
| Firmware base | Mecrisp-Quintus 1.1.2a port in `ssp/fw/` (no flash device; 128 KiB MROM whose window `0x5000..0x20000` is the `compiletoflash` dictionary, D-32/D-35 rev R43). Kernel source referenced in place from `~/mecrisp-quintus` (GPLv3; compliance per H-3/R16). Build: `cd ssp/fw && make` → `ssp/fw/build/mecrisp-ssp.hex` (build dir git-ignored). Monitor image (D-35): `make -C ssp/fw image` → `ssp/fw/build/mrz80-ssp.mrz` (also leaves `mecrisp-ssp-app.{bin,hex}`, `dict.{bin,hex}`); factory image `make -C ssp/fw rom` → committed `ssp/fw/forth_rom.mif` (D-38); plain `make -C ssp/fw` does both |
| SSP RTL | `ssp_top.v` (core + MROM/RV RAM + decoder + bridge + UART + console mux), `ssp_bridge.v` (register file, park controller, D-30 sequencer for FW mem/IO kicks, WDG×2, `TICK_US`, R39 step sequencer), `ssp_uart.v` (8N1, 128-byte RX FIFO, escape recognizer, OQ-22 byte relay), `z80_bus_mux.vhd` and `ssp_tramp.vhd` (instantiated in the CPM core since R33) |
| T80 changes (R25) | `T80.vhd`/`T80_Pack.vhd`/`T80s.vhd`: `would_boundary` export + boundary park gate (BusAck only when the next state is M1; prefix-gated). Wired since R33: `n_BUSRQ <= ssp_busrq_n`; `FREEZE_req_n` is a dead port (R28 finding). With the SSP idle the core is unchanged (P-B) |
| GHDL integration benches | `integ-park` (R-40: every park on an instruction boundary vs an unparked reference), `integ-mux` (R-42: mux + real T80 + engine model), `integ-core` (R-42 against the real SDRAM/BRAM/MMU fabric), `cycle-golden` + `engine-golden` (engine strobes == real T80, per T-state; committed `sim/ssp/golden_cycles.txt`), `tramp` (`G aaaa` vs the real T80, 176 checks) |
| Verilator lanes | `p1a`: real `ssp_top` + behavioural Z80 (`sim/ssp/z80_bfm.v`, T80-contract model since R39) + pin-level serial + a mock physical client (R40) + an OSD mount model (R43) + an OSD-entry and SSP-terminal byte-port model (R44); `smoke-p1a` Parts A–H; `dl-path` (R43); `vdu` (R44); `tramp-p1a`; `uart-fifo` |
| GHDL terminal bench | `terminal` (R44): the real video terminal's registers and keys + `ssp_vdu` + the serial ACIA: master reset, transmit, receive, flow control (`sim/tb_terminal.vhd`); screen contents, titles and the title line: `vt220`; its indicators from a Z80 program: `indicators` |
| Hygiene | Build dirs and waveform dumps untracked and ignored. History was purged once (R26; old→new hashes `513a539`→`9ef7346`, `ba6cc92`→`d3a8b33`, `07a4ee9`→`12ad50b`) |

---

## 2. M4 single-step (R39): done

Spec `SSP_DESIGN.md` §7.2c; results, review findings and mutation outcomes in
§17 R39. Owner rulings: M4 before M3; INT masked for the whole step sequence;
on timeout keep the request asserted and report `STEP ERR`; `S` / `S n` /
bare-CR repeat, `T` reserved.

### 2.1 Hardware check: passed

Owner-checked 2026-10-31 (escape, deposit a loop, `G aaaa`, escape, `S`,
`S n`, bare CR repeat, key break). Real clock-tick INT masking cannot be
exercised until an INT source exists.

### 2.2 Verification tooling added (reuse for later milestones)

| Tool | Use |
|---|---|
| `sim/tb_integ_park.vhd` `step_once`/`step_window` | bridge-exact step sequence on the real T80; `STEP_OBSERVE=false sim/run_integ_park.sh` is the no-observe mutant |
| `sim/tb_integ_core.vhd` INT-gate block | forces `n_INT` via external name, watches `n_INT_ssp` |
| `make -C sim seam-check` (`sim/check_seam.py`) | `MrZ80.sv` seam wiring; run after any top-level or port change |
| `PARTS=F sim/ssp/p1a_smoke.sh` | run selected smoke parts only (default `ABCDEFGHIJKLMNOPQR`; Part R: `R name value`) |
| `z80_bfm.v` T80-contract model | cen-sampled request, release ends boundary, `halt_n`, `+STEPHANG=<n> +STEPHANG_CLKS=<c>` |
| harness `0x02` eager key, `+BRKTX=<n>` | send a key mid-output |
| `[p1a-step]` events (`p1a_sim_top.v`) | kick / regrant (fetches, pc) / int_hold edges / timeout |
| `STEP_TIMEOUT_T` parameter | `ssp_bridge`/`ssp_top`; p1a lane uses 1M clocks |

### 2.3 Known limitations (documented, accepted)

- Z80 serial output from stepped instructions is dropped (the monitor owns
  the console TX).
- Stepping an `EI; HALT` wait loop shows `HALTED` indefinitely: the masked INT
  cannot wake it. `G` lets it run.
- Block instructions step once per iteration; step-over (`X`) needs P2
  breakpoints or the trampoline.
- MCYCLE/TSTATE modes are reserved (rejected `STEP_ERR`) until the
  `freeze_any` milestone.
- The step logic lives in the Verilog bridge, not the VHDL side D-33
  specifies (rationale `SSP_DESIGN.md` §7.2c); hence the two-half proof.
- `R` typed while a step is hung waits (up to ~200k polls) for the late park
  instead of saying NOT PARKED (monitor `m-parked?`).
- The monitor defines the address of every register, but only the field masks it uses
  itself; `tools/ssp_loadable.py` puts the others into loadable files as numbers.

---

## 3. M3 physical memory client (R40): done

Spec `SSP_DESIGN.md` §9.2 ("as landed (R40)"), results and mutation outcomes in
§17 R40. SDRAM window only (phys 0000000..7FFFFFF); the block-RAM page is
rejected; `z80_bus_mux` untouched. **Owner ruling (R40): the monitor UX stays
open** -- modal `PHY`/`LOG` (current) or explicit per-command verbs (OQ-24). The
FW isolates the choice behind `m-pa`/`m-amask`/`m-a.`/`m-arg-a`/`m-next@`/
`m-next!` (`monitor.fs`, PHY/LOG section); a verb UX changes only where `m-pa`
and `MD` come from. RTL needs no change either way.

### 3.1 Hardware check: passed

Owner-checked 2026-10-31 (`PHY`, physical `E`/`D` round trips, `?` for the
block-RAM page, cross-check against `MAP`). Quartus Analysis & Synthesis passed
at R40.

### 3.2 What was added (reuse)

| Item | Use |
|---|---|
| `ssp/rtl/ssp_mem_client.vhd` | the client; generics `ADMIT_TO`, `OP_TO`, `GAP`; in `MrZ80.qsf` |
| `make -C sim mem-client` (`sim/tb_mem_client.vhd`) | unit bench; `CLIENT=<file> sim/run_mem_client.sh` for mutants |
| `tb_integ_core` physical ops | real fabric + CDC model; aliases phys 0800+ad with logical C800+ad |
| p1a mock client (`p1a_sim_top.v`) | `+PHDELAY=n`; `ph=N(addr,data) phe=E` on the `[p1a] done:` line |
| smoke Part G (`PARTS=G`) | physical E/D, window, stalls, watchdog |

### 3.3 Known limitations

- BRAM page (phys 08000000+) is not reachable physically (owner ruling R35);
  reach it logically.
- Parked physical access only; no background reads (`ssp_sd` is P2).
- `E`/`D` ranges that cross 7FFFFFF stop with `RD ERR`/`WR ERR` (the client's
  reject), not a pre-check.
- A sovereignty loss (RV reset, WDG_RUN) mid-op lets the in-flight SDRAM
  transaction finish while the Z80 is released; the op is reported as an error.
  Accepted: it needs a fault during a ~1 us window.

---

## 4. Backlog after M3 (P1b remainder)

Owner priorities from P1a first light (R35), with status:

- **(a)** Physical 28-bit examine/deposit → **done** (M3, R40): SDRAM window only.
- **(b)** Z80 I/O port commands → **done** (M1, R37).
- **(c)** MMU inspection → **done**: `MAP` reads the `$B0..$BF` engine path,
  permanent per R38 (direct frame taps and `MAP_CHANGED` shelved; regmap
  slots reserved). Reactivation path if a live-running consumer ever appears:
  the tap.
- **(d)** `U` unassemble on the monitor, sharing the disassembler with CamelFORTH →
  **done**, owner-checked on hardware (R41); `S` shows the next instruction (R42).
- **(e)** MROM 128 KiB + OSD ROM mount with monitor-only reset → **done**,
  owner-checked on hardware (R43). `MPKG` deferred.
- **(f)** SSP console on video + keyboard, OSD entry (D-19) → **done**,
  owner-checked on hardware (R44).
- **(g)** Monitor colors → **done in simulation** (R45): operator input bright
  green (`ESC[1;32m`), everything the monitor prints bright blue (`ESC[1;34m`),
  `ESC[0m` before the console is handed back.
- **(h)** Reset controls from the monitor → **built, simulation-green (R47)**:
  `RESET CPU` (Z80 only, no new RTL) and `RESET SYSTEM` (whole core, ~1.3 ms,
  via `CTRL.SYS_RST_REQ`), plus unique-prefix matching for every command.
  Awaiting the owner's hardware check. The front-panel F6 pair gets the same two
  functions later (P2) — contract in `SSP_DESIGN.md` §7.3, switch map §11.2.
- **Shelved (owner, 2026-11-02): T-state / machine-cycle stepping** and the T80
  MC/TS/ALT export completion it needs (`freeze_any`). Deferred to an
  unscheduled later time; `S` stays instruction-granular.
- Remaining P1b scope (`SSP_DESIGN.md` §15): `PR`/mailbox, reset stretcher,
  watchdog completion (§5), ODT skin, `MPKG` (deferred, §5).
- Bridge board design (OQ-09) runs in parallel.

**Side quests, outside the SSP (owner, 2026-11-02):** a stereo pair of YM2149
sound chips (jt49 as the basis; `REQUIREMENTS.md` item 6, not started) and a
programmable millisecond interval timer driving the Z80 `INT` in mode 1 (item 7:
`IntervalTimer.vhd`, ports `$D0`-`$D3`, done, hardware-tested by the owner 2026-11-02).
The timer interacts with the SSP: `n_INT_ssp` (`ssp_int_hold`) masks `INT` during
`S` (the timer keeps counting), and the Z80 is the only thing that acknowledges it.

### 4.1 Deferred and unscheduled (owner decisions, 2026-11-02)

| Item | Decision | Revisit when |
|---|---|---|
| **Watchdog completion** (`WDG_PARK` release/demote, D-13/R-24) | **Deferred, and the solution changes shape:** a Forth multitasker with a dedicated watchdog task that judges liveness (§4.2), instead of kicking from the key-wait loop. Until then `WDG_PARK` only latches; recovery is OSD **Reset SSP**. Background and the old options A/B/C: `SSP_DESIGN.md` §17 R45 | after the multitasker has been exercised (§4.2) |
| **`MPKG`** (OSD index 7 source packs, R-29 "MPKG auto-eval", P2 "MPKG auto-eval polish") | **Superseded by R53:** index 7 is now the source-file loader (§4.7), which covers the need without a pack format | — |
| **T-state / machine-cycle stepping** and T80 MC/TS/ALT export completion | **Shelved**, unscheduled | no trigger; `S` stays instruction-granular |

### 4.2 Forth multitasker (R46): integrated; watchdog task is next

**Done in simulation (R46, 2026-11-02).** Mecrisp's cooperative multitasker
(`common/multitask.txt`: round-robin list; `task:`, `activate`, `background`,
`stop`, `wake`, `idle`, `insert`, `remove`, `catch`/`throw`, `multitask`/`singletask`)
is **vendored unchanged** (header comment only) as `ssp/fw/mecrisp/multitask.fs` and
pulled into the monitor dictionary by a `\ @include` in `monitor.fs`; the include
mechanism was not extended outside the repo. A task switch happens only in `pause`,
which runs the `hook-pause` vector; the kernel's `serial_key` and `serial_emit` waits
(`ssp/fw/terminal.s`, bridge and qemu variants) now call `pause`, through
`pause_safe`, which saves `x1, x5-x7, x10-x13` (callers such as `accept` keep their
state in `x10`-`x12` across `key`/`emit`, and `pause` is a Forth word that may clobber
them). `hook-pause` is a RAM vector reset to `nop` at every boot, so the firmware
starts single-task; nothing changes until someone runs `multitask`.

- **Cold boot:** `up` and `boot-task` (the `flashvar-here`/`nvariable`/`variable`
  initialisation under `compiletoflash`) survive a cold boot of the shipped image
  with no help from `init` (smoke Part I checks `up @ boot-task =` and the self-link).
- **Test (smoke Part I, p1a lane):** from a cold boot, a heartbeat task and a task
  that writes the park-watchdog kick register both run next to the boot task, one
  beat per `pause` round (`lap` = 100 `pause`s gives exactly 100), they also run while
  the monitor idles in `key`, `singletask` freezes them and `multitask` wakes them.
  Same checks on the qemu kernel (`tools/qforth.py`).
- **Cost:** about 500 cycles per task switch, so a `key` wait lap with two extra tasks
  is about 1,500 cycles against 4,342 per serial character; the 128-byte RX FIFO
  (D-41) absorbs the rest. More tasks lengthen the lap, so keep the task count small.
  Dictionary: +1.7 KB (24,244 B used).
- **[R58: multitasking is on from boot; the service task, `pause` in the listings and the loader: §4.10.]**
- **Not done:** `multitask-debug.txt`'s `tasks` listing (needs `dictionary-tools.txt`);
  no monitor command knows about tasks; the monitor's own long loops (`S` trace, long
  `E`/`U` listings, the engine waits) do not call `pause`, so tasks stall during them.
  A blink task (500 ms `delay-ms` on `SSP_TICK_US`, `m-io!` to port `FF`) measured
  500.015 ms per toggle on the model and worked on hardware; it needs the Z80 parked.

**Next: design the watchdog task.** What it samples (each task's progress counter,
bridge `STATUS`, the monitor's command loop), what it kicks (`WDG_RUN_KICK` /
`WDG_PARK_KICK`; today only the `serial_key` wait loop kicks `WDG_PARK_KICK`, which
the task would replace), and what happens when the check fails. Design points: a
**cooperative** scheduler cannot run the watchdog task while the watched task is
stuck in a loop without `pause`, so the hardware timeout (`WDG_PARK_T`) remains the
backstop and the task's value is that it kicks only on evidence of correct operation
(all tasks checked in), not merely because the key-wait loop is reached. A
**preemptive** variant needs a timer interrupt, and the firmware is polled (D-27);
Mecrisp has a preemptive example (`gd32vf103cb/multitasking-essentials`) and a FemtoRV
interrupt file. Treat preemption as a later question. Per-task stacks are 128 cells
each by default (`stackspace`) plus the task header, in RV RAM (64 KiB).

### 4.3 Breakpoints: status and decisions

**R50: built and simulation-green (D-43, `SSP_DESIGN.md` §17 R50); not on hardware.**
Everything below up to the R49 review is the pre-R50 record; the R49 rules were
adopted as written, with B9 decided as built ($BC direct-access cycles never match;
an `S n` trace stops on a data hit, a hardware multi-step does not).

**Hooks (D-46):** `B n aaaa [t] WORD` -- a hit of a hooked slot runs `WORD ( n type paddr pc by -- )`
with the Z80 parked, then releases it; the Z80's console is not taken (`BP_HOOK`).  Example, count
the hits of a slot and stop after a thousand:

```
F
0 variable hits
: tally  2drop 2drop drop  1 hits +!  hits @ 1000 = if bp-stop then ;
mon
B 0 100 X tally          \ B0 X-- 0100 -> 0080100  HOOK tally
G
```

`BP-X`, `BP-R`, `BP-W` (1, 2, 4) name the types.  Cost to the Z80: ~1,670 clk_sys cycles (~33 us at
50 MHz) per hit for the empty `tally` above, step-off included (p1a lane, simulation); about 0.2 %
on code run once per 20 ms tick, but a loop hit tens of thousands of times a second is visibly slowed.
The word's own run time adds to this one for one.  A word
may run up to ~0.4 s (park watchdog, kicked per hit).  **Hardware check to add:** a hooked slot
on a loop that runs while a serial program prints -- the output must be undisturbed, `hits @ .`
at the `F` prompt must grow, and `B` must list the `HOOK` word (done on hardware 2026-12-02).  Remember that a logical
address is translated through the MMU map in force when the slot is set: under RomWBW the escape
usually parks the CPU inside the HBIOS bank (`MAP` shows lower frames of pages `$20`/`$21`), not the
TPA bank, so use `PHY` and the user bank's physical address (`MZINFO.COM`, `utils/`, prints it).  Known limits: hooks are served
only from the monitor's idle wait (not at the `F` prompt); `^]` is not recognised while the Z80 is
parked, so on a near-continuously hit address use the OSD Enter SSP Monitor or `BP-STOP`; Reset SSP
turns hooked slots back into plain breakpoints.

**Hardware check to run (needs the new bitstream AND the regenerated
`ssp/fw/forth_rom.mif`, or mount `ssp/fw/build/mrz80-ssp.mrz` with the new bitstream):**
1. Escape, `B` lists four `OFF` slots; `B 0 aaaa` on an address in a running loop,
   `G`: the monitor comes back by itself with `BREAK 0 X @ppppppp PC=aaaa`; `R` shows
   that PC and the registers as they were before the instruction.
2. `G` again: one more lap, the same report (the instruction under the breakpoint
   ran once).  `BC 0`, `G`: it runs freely.
3. A data slot (`B 1 aaaa W`) on a variable a program writes: the report shows
   `BY` = the writing instruction and `PC` = the next one.
4. Under RomWBW with banking: a slot set while one bank is mapped does not stop the
   same logical address in another bank (`MAP` shows the frames).
5. With slots set, OSD **SSP Monitor** off: the Z80 is never stopped and runs
   straight through the breakpoint addresses (no injection without a park, B1).
   Back on, the slots (kept in the bridge) are live again.

**Pre-R50 record:** nothing was built beyond register slots (the plan puts breakpoints in P2,
`SSP_DESIGN.md` §8, D-25, R-41). Present: `BP0..BP3` (EN + 16-bit address),
`BP_SKIP`, IRQ bits and `HALT_REASON=2` in the register map, all inert; the
reset-vector trampoline (`ssp_tramp.vhd`) is the existing data-mux injection
mechanism that would be generalised. Not present: any address compare, the
`JR $` injection (`18 FE`) at a matching M1, the resume-skip logic, monitor
commands, tests.

**Decided (owner, 2026-11-02, `SSP_DESIGN.md` D-42):**
- Execute (fetch), data **read** and data **write** breakpoints, any combination per
  slot (a type mask).
- **Always physical.** The monitor accepts a logical address and translates it through
  the current MMU map when the breakpoint is set (or takes a physical one in `PHY`
  mode); the hardware compares the MMU's physical output for each Z80 memory cycle.
  No false hits from other banks; a page mapped twice matches through either frame.
- Fetch breakpoints stop **before** execution (self-loop injection); data breakpoints
  stop **after** the accessing instruction (the access cannot be undone). Z80 CPU
  cycles only. Translation is not redone when the MMU map changes.
- Proposed register layout `BPn = {X, W, R, EN, ADDR[27:0]}` (32 bits; change
  `ssp_regs.csv` and regenerate when implementing; the CSV still says 16-bit).

**To build:** the compare and injection RTL at the CPM boundary (after the MMU) with
hit latches (address, type); resume-skip; firmware commands (set from a logical or
physical address, list showing both, clear, continue past a hit, hit report); the
R-41 bench against the real T80 and MMU, plus mutation testing. **Open (OQ-25):**
physical address timing for the fetch injection, the exact tap, OQ-05 restated
physically, `S` versus watch hits, a hit during a step or `G aaaa`. Later: panel
breakpoint gestures (OQ-18, P2), step-over and conditional breakpoints (P3).
**Order:** the multitasker (§4.2) first; breakpoints are not yet scheduled against it.

**R49 review (2026-11-16): proposals, not yet ruled on (OQ-26; full text
`SSP_DESIGN.md` §17 R49, B1–B9).** OQ-25(a) looks settled: the MMU's physical
address is combinational and stable for several `clk_sys` before the T80 samples
data (confirm in the R-41 bench). Rules to fold into the design **before** RTL:
- No injection unless a park can follow: effective slot enable gated like the park
  request (else a dead or disabled SSP leaves the Z80 spinning on `JR $`).
- Fetch matches only on an instruction-start M1 (new local T80 export); a match on
  the byte after a DD/FD/CB/ED prefix would drop the prefix.
- Fetch matches only with `HALT_n` high.
- Data matches suppressed during the injected instruction.
- Continue = one `S` (fetch matches off while `step_busy`) then release; retire
  `BP_SKIP`.
- A hit takes the hold bit and the console in hardware, like the escape path.
- Registered compare; instruction-start address latch; sticky per-slot hit bits.
- Open: MMU direct-access (`$BC`) cycles; a hit during a multi-instruction step; the
  p1a Z80 bus model needs a behavioural breakpoint for monitor smoke tests.
- The panel BP gesture and lamp page 5 are still 16-bit and no longer fit D-42.

### 4.4 Monitor resets (R47): built, and owner-checked on hardware (2026-11-06)

`RESET CPU` (Z80 only, reuses the `G 0` vent — no new RTL) and `RESET SYSTEM`
(`CTRL.SYS_RST_REQ` → `MrZ80.sv`'s `ssp_sys_reset` stretch ≈ 1.3 ms, the OSD
**Reset** depth) are built, along with unique-prefix matching for every command
(`SSP_DESIGN.md` §10.2b, log §17 R47). Simulation is green and mutation-tested,
and **the owner ran the checklist below on hardware on 2026-11-06 with the new
bitstream and the regenerated ROM: passed.**

The checklist (kept as the record of what was verified; needs the new bitstream
*and* the regenerated `forth_rom.mif`, or mount `ssp/fw/build/mrz80-ssp.mrz` for
the `RESET CPU` half):

1. Boot an image, `^]` to the monitor, `R`: PC in the running program.
2. `RESET C` → `CPU RESET`; the program restarts from `$0000`; `R` shows PC back at
   the boot code; MMU map still there (`MAP`), ports still answer (`I`), memory
   contents unchanged. `^]` gets the monitor back.
3. `RESET CPU` again, same result.
4. `RESET SYSTEM` → `SYSTEM RESET`, output stops for the reset (~1.3 ms), the boot image runs again on
   its own (no re-mount); `^]` re-enters the monitor; `MAP`/`I`/`E` still work.
   Expect the front-panel profile to be back at its default (the panel RAM
   re-initialises on any reset, as it does after OSD **Reset**), and the image's
   own start-up clean after the 1.3 ms stretch.
5. Refusals: `RESET` → `? RESET: CPU SYSTEM`; `RES` → `? RES: RESET`;
   `RE` → `? RE: REGISTERS RESET`; `RESET X`, `RESET CPUX`, `RESET S 5`, `RXYZ`,
   `B` → `?`; nothing restarts.
6. Prefixes: `EX 100 4`, `exam`, `DEP`, `PHy`, `LOGI`, `REG`, `MA`, `ST` (+ bare CR
   repeats `S`, but not after another command), glued `E100 4`. `P` and `L` now
   execute (they used to be `?`) — expected, R47.
7. Against an **R46** bitstream, `RESET SYSTEM` must print `SYSTEM RESET FAILED`
   after ~100 ms and stay usable (bit 10 does not exist there).

**Not built (deliberate):** no confirmation prompt, no `RESET` default target, no
panel switches (P2 — contract in §7.3), no `hard_reset_req`-depth reset (OQ-10), no
`RESET CPU` variant that keeps the Z80 parked afterwards.

### 4.5 Front panel: readiness for the board (R49 review; R50 build)

**R50: the core side is built and simulation-green (D-43), behind `FP_LIVE` = 0.**
`ssp/rtl/fp_capture.v` (switch interface: framed bursts, frame checks, debounce,
encoder), `ssp/rtl/fp_engine.v` (every lever except S28 BP-ARM / S29 FREEZE; works with
the RV in reset), the bridge's panel port and sovereignty split (OQ-28 done), the
sense ports `$F8-$FF`, `FP_EVT`.  Still not built: the `*` console commentary in the
firmware, the `SSP_CHAIN` lamp export and page layouts, the profile-7 interlock, the
BP-ARM and FREEZE modifiers (UX rulings, §5).  **To go live:** build the board with
the signature inputs (frame bits 71:68 = 0101) tied, check its one-shot against the
framing in `fp_capture.v` (OQ-27), set `FP_LIVE` = 1 in `MrZ80.sv`, rebuild.

**R51: until then, the virtual panel (D-44).** The firmware writes switch positions to
`FP_VFRAME0-2` and sets `FP_VCTRL.EN`; `fp_capture` scans them in place of the pin, so
every lever, the toggles, the encoder and the escape toggle reach the engine and the
sense ports exactly as the board's will.  From the monitor:

```
PANEL ON              plug the virtual board in (status line follows)
PANEL F5+ 1234        set S15..S0 = 1234, flick LOAD ADDRESS
PANEL F1+             EXAMINE           -> F1+ EXAMINE DONE AR=1234 DR=26 PR=00
PANEL F2+ 5A          DEPOSIT 5A at AR
PANEL SW C0DE1234     set all 32 toggles (the Z80 reads them on $FC-$FF)
PANEL ENC 3 / ENC -1 / PUSH     the encoder; PUSH commits the cursor (SSP_CTRL.PAGE)
PANEL F8+             STEP;  F7- STOP;  F7+ RUN (hands the console to the Z80, like G)
PANEL EXAMINE / EXNEXT / DEPOSIT / DEPNEXT   F1+ F1- F2+ F2- by name; every name
PANEL INPUT / INNEXT / OUTPUT / OUTNEXT      F3+ F3- F4+ F4-   takes [xxxxxxxx] like
PANEL ADDRESS / PORT / RESET CPU|SYSTEM      F5+ F5- F6+ F6-   its lever; typed in
PANEL RUN / STOP / STEP / STEPCYC            F7+ F7- F8+ F8-   full, no prefixes
PANEL MMUEX / MMUDEP                         F9+ F9-
PANEL ESC             escape toggle on for ~2 s: monitor off, Z80 runs, then back
PANEL OFF
```

Hardware check (R51, §4.3 style): flash the new bitstream, escape into the monitor,
`PANEL ON` (expect `VIRTUAL ON  PRESENT SW=00000000 ...`), then the sequence above;
`I FC` .. `I FF` should read the `PANEL SW` value byte by byte, and `I FB` the
encoder cursor.  `FP_RAW0-2` / `FP_SCAN` (read from `F`) are also the first thing to
look at when the real board is connected.

Pre-R50 record (R49):

**Built:** only the link pins — `USER_IO[5]` free-running 500 kHz clock out
(measured 2026-11-13) and `USER_IO[4]` data in, synchronised as `user_sw_sr_in`,
no consumer. **Not built:** `fp_capture`, `fp_engine`, sense ports `$FB..$FF`,
the `SSP_CHAIN` export, the LED port-A path and the profile-7 interlock (register
definitions only); `panel_stop` is tied 0.

**For the board, before the PCB is frozen (OQ-27, with OQ-09):**
- Presence signature: an absent board (or DIP `SW[1]` on) reads all ones — escape
  asserted and every lever thrown. Tie spare shift-register inputs to a fixed
  pattern; the core also rejects frames with both sides of a lever active and
  treats the first valid frame after a reset as a no-edge baseline.
- Clock edge quality: the high half-cycle is the FPGA's ~30 kΩ pull-up; fit a
  stiff pull-up or a Schmitt-trigger buffer.
- Framing: the README's inactivity one-shot needs a gated clock burst from the
  FPGA, not the present free-running clock. Gap, clock count (68–72) and sample
  phase depend on the one-shot circuit, which is not in the repo
  (`Hardware/PCB` is empty).

**Core work, in order (all proposals):**
1. Write the link contract into `HARDWARE.md` and `SSP_DESIGN.md` §11.1 (the pin
   erratum is already marked there).
2. `fp_capture` (burst, shift-in, debounce, signature check) with a behavioural
   74HC165 + one-shot model; then `FP_SW`/`FP_FN`/`FP_ENC_*` and the `$FB..$FF`
   sense ports. First hardware milestone: `IN $FC` reads the toggles.
3. Bridge gating split (OQ-28a): panel-originated park/engine/vent requests must
   not depend on `rv_ctrl_ok`, or nothing works with the RV in reset.
4. Macro sequencer and the panel input (the queue today is one-deep, FW-kick only,
   parked-only), including park–operate–release for a running CPU.
5. Lever functions: STOP/RUN, LOAD, EXAM/DEP, ports, STEP, RESET pair (OQ-10),
   START-AT-A, MMU pair. Then the UX layer (pages, chrome, commentary, lock).
Language for `fp_capture`/`fp_engine`: OQ-28b. Chain reserve: the P1a plan's
"Step 4 — Top-level integration", item 3, allotted bits 300–355 to the 64-bit export.
The cache lamps (300–303) and the output latches (304–367) have them now, and 368–383 is
too little: the export needs a larger `CHAIN_BITS` (up to 1024) and starts at 368.

---

### 4.6 Instruction history (D-45): built, simulation-green

`T [n] [R]` lists the last `n` (hex, default 16) executed instructions, oldest first, the
newest last.  A line is `back-count logical physical bytes mnemonic [Xrepeat]`; with `R`
each entry gets a second line `A=.. F=.. BC=.. DE=.. HL=.. SP=.. IX=.. IY=..` -- the state
when that instruction started -- for the newest `REGS` entries (`T CLEAR`, `T ON` and
`T OFF` show the fill and `REGS`).  An instruction that repeats in place is one line with
its count (`X1023` saturates); a loop of several instructions is not collapsed.  After a
breakpoint stop the last line is the instruction the breakpoint is on (it has not run);
after `S`, `G` or a panel step it has.  The Z80 must be parked, as for `U`.

```
.T 3 R
0002 0606 EEFC606  C3 00 06      JP 0600h
     A=26 F=00 BC=0000 DE=0000 HL=0000 SP=FFFE IX=0000 IY=0000
0001 0600 EEFC600  3A 34 12      LD A, (1234h)
     A=26 F=00 BC=0000 DE=0000 HL=0000 SP=FFFE IX=0000 IY=0000
0000 0603 EEFC603  32 35 12      LD (1235h), A
     A=26 F=00 BC=0000 DE=0000 HL=0000 SP=FFFE IX=0000 IY=0000
```

**Tuning.**  `ssp_top` parameters `HIST_AW` (log2 of the entries, 12) and `HIST_RW` (log2
of how many of the newest also keep registers, 10; 0 = none) are set on the instance in
`MrZ80.sv`; M10K cost is about 4 x 2^(AW-10) for the addresses and 12 x 2^(RW-10) for the
registers.  Registers for all 4096 would be about 64 blocks.  `HIST_STAT` reports both.

**Quartus 17.0 full compile** (build_id 261202): 17,338 ALMs (41 %), 381 of 553 RAM
blocks (69 %), 3.07 M of 5.66 M block-memory bits; worst setup slack 0.82 ns (the HDMI
framework clock), the two PLL clocks the core runs on 2.24 and 2.27 ns, hold, recovery,
removal and pulse-width all positive.  The history is 16 + 12 of those blocks.

**Hardware check** (§4.3 style): flash the new bitstream, escape into the monitor,
`T CLEAR`, `G` and escape again after a second: `T` should show the program's real loop,
`T R` its registers, `T CLEAR` the fill `ENTRIES=` / `REGS=0400`.  Things only hardware can
show: that the registers are settled at the sample point at the board's real clock (the
bench proves it on the T80 at the production 1-in-5 enable), and that no `T` line reads
`(NOT MAPPED NOW)` or `RD ERR` for code in SDRAM.


### 4.7 Forth source loader (R53, D-47): works on hardware, autoload included (owner, 2026-12-22)

OSD index 7 → `ssp/rtl/ssp_filedl.v` → SDRAM `0x7000000` (8 MB). The download
asserts BUSRQ (core `ext_busrq`/`ext_grant`), holds the SSP bus engine
(`z_hold`) and resets nothing. `FILE_BASE/LEN/STAT` (0x188-0x190).
The loader's core is `forth/storage/loader.fth`, shared with CamelFORTH
(REQUIREMENTS.md item 10, `forth/storage/README.md`); `ssp/fw/apps/loader-port.fs`
fits it to the downloaded file and `ssp/fw/apps/loader.fs` adds `block`,
`file-info` and the automatic load. `ld-read` over the physical client and the
autoload hook are in `monitor.fs`. Behaviour is unchanged by the split
(2026-12-20; `sim/ssp/loader_test.py` green).

Run on hardware by the owner on 2026-12-22: a `mkforthlib.py` library loaded
by hand and by autoload after **Reset SSP**, the `AUTOLOAD FAILED` banner, and
the loadable Life bench at its simulated speeds.

Hardware checklist, items not reported one by one, with CP/M running: load a file and see CP/M carry on and
earlier SSP words survive; reload a changed file; core restart with the file
and **SSP Autoload** remembered; `*` file filter in the OSD; a large file.

Limits: needs a boot image loaded (`ssp_mem_client` is in reset without one);
no autoload at the `F` prompt; read only. Next, if wanted: a TAR member as an
extent (`ld-extent`), and the same words for CamelFORTH.

The Life bench moved out of the monitor into a loadable file on 2026-12-22
(`bench/life/ssp/lifebench.fs`, shipped as `games/MrZ80/ssp/lifebench.fs`).
The monitor dictionary is now 57,384 of 110,592 bytes (was 65,719). Simulation
green: p1a smoke parts A-R and `lifebench_check.py`, same timings as before.
Not yet run in that form on hardware. `tools/mkforthlib.py` now also makes
libraries for CamelFORTH (disk image, or after `forth.ram`) and ships in `dist/`;
test: `forth/storage/test/lib_check.py`. Since 2026-12-25 text also ends at a Ctrl-Z, and
`load-until` / `list-until` are gone (not yet on hardware).

### 4.8 Z80 register write (R54, D-48): built, run on hardware (owner, reported 2026-12-22)

`R name value` in the monitor.  The T80's direct register load (`DIRSet`, the
write side of `REG`, `doc/t80_reg_debug_vector.md` §5) is driven by the bridge
(`WR_REG0..6`, `REG_CTL` at 0x194-0x1B0).  The first set on a park runs
`REG_CTL.SETTLE`: one injected-NOP step lets the instruction the Z80 stopped
after finish its overlapped write-back, then PC and R are restored, so the
values shown and loaded are exact.  `LOAD` is refused until then.

Hardware check (bitstream + factory ROM, or a mount of `build/mrz80-ssp.mrz`):
stop CP/M, `R` then `R BC 1234`, `R HL' BEEF`, `R AF 12FE` and see each in the next
`R`; `R PC` to a `JP $` loop poked with `D`, `G`, escape, `R` shows that PC;
`D` a `HALT` somewhere, `G aaaa`, escape (`*HALT*`), `R PC` elsewhere, `G` runs
there; stop on `LD A,(nn)` with a data breakpoint, `R A 00` and `G`: the program
continues with A = 00, not the loaded byte; `T` shows no entry for the settle.

Follow-up, if wanted: `R`/`S` could settle before they display, which would end
the "loaded one instruction late" display effect (§5) at the cost of the EI shadow.

### 4.9 Z80 profiler (prototype, R57): works on hardware (owner, 2026-12-27)

`ssp/fw/apps/profile.fs` (+ `z80class.fs`, the instruction classes), made into one loadable file by
`tools/ssp_loadable.py` (`make ssp` → `ssp/fw/build/profile.fs`, shipped as `games/MrZ80/ssp/profile.fs`).
No RTL and no monitor change. Use: `USER.md` §12.6; reasons and measurements: `SSP_DESIGN.md` §17 R57.
Tests: `make -C sim ssp-profile`; the load of the real file on the RTL, about ten minutes, only by name:
`sim/ssp/profile_test.py load`.

**On hardware (owner, 2026-12-27):** loaded, `profile` run, and the program on the serial console resumed and worked as
usual. Changed since, simulation only: **Enter SSP Monitor** during a profile now ends it (it sets the park bit
but, unlike `^]`, no `IRQ_PENDING` bit, so the profiler had missed it).

**Hardware checks still to report (1 is done):**
1. With a program on the serial console and **SSP Console** = Video: load the file, `profile`. The serial
   session must stay usable, both ways, while the screen updates every second.
2. A known loop: the time shares must follow the T-states (wait states included).
3. A program idling in `HALT`, and RomWBW at its prompt: the hot spots must be the idle code.
4. `prof-arm` with the two hooks around a routine; a plain breakpoint; `^]` on the serial port.
5. A large program: how many addresses it uses, and whether `no room` stays 0.
6. Load the file twice (the second must be refused), **Reset SSP** (the words must be gone), load it again.

If this works out and data collection needs more room, the next step is more block RAM for the SSP (owner); figures in R57.

**Superseded in part by §4.10** (R58): it is a background task now, `prof-more` is gone (`prof-on`), `Q` closes the view only, and
**Enter SSP Monitor** no longer ends a profile. Checks 1 to 6 are to be read with that in mind.

**Later:** totals by routine or by page, and labels from the `.sym` files on the PC, for which `prof-dump` prints the data.

### 4.10 The monitor beside a running Z80 (R58): works on hardware

Firmware only: `monitor.fs`, `terminal.s` (`key-wait`), `loader-port.fs`, `perf-port.fs`, `profile.fs`. **Needs the new
`mrz80-ssp.mrz`**; the new `profile.fs` does not run on an older monitor, nor the old one on this. The monitor in the bitstream
(`forth_rom.mif`) is the old one until the next core build (`make -C ssp/fw rom`). Reasons: `SSP_DESIGN.md` §17 R58, D-49.

**What there is**
- *Service task* (`z-serve`, `z-tell`): multitasking is on from boot; hits, `^]` and **Enter SSP Monitor** are dealt with
  wherever something calls `pause`: both prompts, the listings, the loader (once a line), the idle wait.
- *Park control*: `z-op` (the operator wants it stopped), `z-take`/`z-give` (short, nested). `m-funpark` and its guess from `CONSOLE_OWN`
  are gone. `gc@ gc! m-io@ m-io!` park by themselves, so all commands but `S` and `R name value` work on a running Z80.
- *Entry*: video lets the Z80 go at once (parked about 10 to 16 us on the lane); serial and `^]` park as before. `STOP`, `RUN`; `G` gives the console back.
- *Loader*: 32 bytes per park (longest 0.35 ms, was 5 ms).
- *Profiler*: a task with short turns; longest park 0.16 ms. `hist-busy` is the owner flag of the history, shared with `T`.

**Tests:** `make -C sim ssp-live` (entry, hooks at the prompts, break, escape, serial, an error in a hook, loading, and the examples of the
manual), `make -C sim ssp-profile`, smoke Parts A-T, `vdu`.

**Hardware checks:** all passed, 2026-12-27 and 28, owner. For 3, a loop of 1,000 passes in CamelFORTH between `BP-PROF-START` and `-STOP`: 181 addresses, the
busiest at 1.8 % of the instructions each; in the emulator 54 instructions share 99.7 %, and the rest, with the timer interrupt, makes 214 addresses.
1. New `.mrz`; program on serial, **SSP Console** = Video, **Enter SSP Monitor**: the program must not stop. `E`, `U`, `R`, `T` beside it; `STOP`, `S`, `RUN`, `G`.
2. Load `profile.fs` while a program prints on the serial port; `profile`, `Q`, `mon`, `G`, enter again, `prof-view`.
3. A hook (`tally`) while at the `F` prompt; `BP-PROF-START`/`-STOP` around a routine.
4. `^]` on the serial port while the monitor is on the video terminal: it must move to the serial port, the Z80 parked.

**Next core build:** done, §4.11. Still open: an RTL entry that never sets `Z_BUSRQ_N` on the video route would remove the last
10 us; the front-panel switch as a way in.

### 4.11 96 KB of RAM for the SSP (R59, D-50): works on hardware

RAM `0x1000_0000`..`0x1001_7FFF`, registers still at `0x2000_0000`, everything between kept for the RAM. `ssp_top.RAM_BYTES`; the places that
must agree are checked by `make -C sim ssp-map`. All 104 register addresses are words of the monitor; no Forth source, and no test that has the monitor, uses a number.
`forth_rom.mif` is refreshed, so the built-in monitor is the one of §4.10.

**Core and monitor go together:** the new `.mrz` does not run on the old core (it says so; `make -C sim ssp-ram`). The old `.mrz` runs on the new core,
but the new `profile.fs` needs the new `.mrz`.

**Core build:** 2026-12-27 (`build_id` 261227), 24,781 ALMs (59 %), 511 of 553 M10K (92 %), no negative slack. Worst setup slack (the build before): PLL outputs 0 and 2 0.85 (1.13) and 2.20 (3.07) ns, HDMI 0.57 (0.50) ns; worst hold 0.064 (0.109) ns.

**Free memory** (bytes): fresh monitor 42,568 ROM, 92,376 RAM; with the profiler (all in RAM) 42,568 and 43,080.

**More RAM later:** 128 KB is `RAM_BYTES` = `28'h0020000` and the places `ssp-map` names; it takes 32 M10K more and would have left 10. Since 2027-01-01 there is more room: the
video terminal's text is in DDR3, which freed 29 (`TERMINAL_DDR3_DESIGN.md` §6). Nine more could come from
`vt_keys`, whose nine small tables (`Mux14`..`Mux52`) take a block each for 256 to 512 bits.

**Hardware:** a fresh monitor shows the figures above on the board (2026-12-27, owner). Fresh means **SSP Autoload** Off and **SSP Monitor ROM** picked again:
words compiled into the ROM survive a **Reset SSP**. With the profiler there, some 26,000 and 59,700 are left.

## 5. Owner questions outstanding

| # | Question | Blocks |
|---|---|---|
| — | **Deferred (2026-11-02):** `WDG_PARK` expiry semantics. Reshaped around a Forth multitasker with a watchdog task (§4.1, §4.2) | the multitasker work |
| — | **Deferred (2026-11-02):** `MPKG`. Pending need (§4.1) | a user who needs it |
| OQ-24 | Physical-access command surface: modal `PHY`/`LOG` (current default) vs explicit physical verbs. (R47 landed the word names `PHYSICAL`/`LOGICAL` and prefix matching; the modal choice is unchanged) | M3 FW surface (no RTL impact) |
| — | `U` UX (R41): default count $10 and a pointer shared with `E`/`D` (a bare `U` continues after the last `E`/`D`/`U`) -- keep, or give `U` its own pointer? | nothing (FW only) |
| OQ-10 | Exact "Reset System" scope. R47 built the OSD **Reset** depth (`reset_sys`: Z80 + peripherals + MMU + panel + terminals + the SSP; the loaded boot image and SDRAM contents survive). `hard_reset_req` depth (also clear `bin_loaded`, re-init the SDRAM, hold the CPU until an image is chosen) is **not** offered. Which one does the front-panel *Reset System* lever want? | P2 panel (the monitor already ships `reset_sys` depth) |
| OQ-18 | Board-freeze UX values | P2 |
| OQ-27 | Panel link contract (§4.5): the core side is built to the R49 proposal; the board must tie the signature bits (frame 71:68 = 0101), buffer the clock (stiff pull-up or Schmitt) and have its one-shot checked against the framing (72 pulses at 500 kHz, sample at the end of each low phase, 40 us released gap) | `FP_LIVE` = 1 |
| — | `[R51; names answered 2026-11-23: every lever has one]` Virtual panel (D-44): should the virtual board stay available once the real board is live (today it overrides the board while on)? | nothing (FW only) |
| — | `[new R50]` Panel UX still open: the BP-ARM gesture (D-42 slots are 28-bit physical with a type) and lamp page 5; FREEZE; the `*` commentary format. And: should a hardware multi-step (`STEP_CTL` N > 1) stop on a data hit? (the monitor never asks for N > 1) | panel UX pass |
| — | `[new R50]` The T80 shows a register loaded from memory only after the NEXT instruction starts, so `R`/`S` right after a load (or a data breakpoint on it) show the old value (§17 R50). Accept and document in the monitor help, or report the loaded value some other way? `[R54: REG_CTL.SETTLE now makes the park exact -- R/S could settle before display (ends an EI shadow); see §4.8]` | nothing (display only) |

Settled this period (R50): OQ-26 (the breakpoint rules -- adopted and built, D-43)
and OQ-28 (sovereignty split by originator; panel engine in Verilog). Earlier (R47): routine commands keep their one letter *and* answer to
any unique case-insensitive prefix of their name; an ambiguous prefix prints the
candidates instead of guessing; `?` keeps its HELP alias; a **serious** command
(code ≥ 20 — the resets) must be spelled in full, `RESET` always takes a target
word, never defaults, and gets no confirmation prompt (the two-word form is the
safeguard); `RESET SYSTEM` is `reset_sys` depth (the OSD **Reset** item), which
leaves the panel's choice of depth open (OQ-10). Earlier (R44): D-19 built as an
exclusive second terminal (not a
mirror, not engine I/O to the Z80's terminal); OSD trigger + Serial/Video
option; serial escape always routes serial; RomWBW uses the stock ACIA driver
with both devices emulating the 6850 master reset; keyboard Esc = 1B and
VT100/xterm sequences. Earlier (R43): MROM 128 KiB, RV RAM unchanged; dictionary window
`0x5000..0x20000` as one parameter checked by `ssp-map`; on-board
`compiletoflash` supported; no image self-ID header and no `V` command; mount
clears the ROM first and resets the monitor only; SignalTap off by default; P0
stub lanes retired; the SSP no longer waits for a Z80 boot image. Earlier:
M4-before-M3, INT masked while stepping, step timeout
policy, `S` letter semantics (R39); MMU tap shelving (R38); port I/O
address-mode independence (R37). Full open-question list: `SSP_DESIGN.md` §14.

---

## 6. Hazards and lessons (read before debugging)

- **Mecrisp-Quintus has no autocorrect** or any input-rewriting feature.
  Confirmed by grep of the kernel source. If console output looks
  "rewritten", suspect harness echo (`+ECHO`) interleaving with the kernel
  echo.
- **Probe the CPU-visible node.** The R26 RXDATA bug hid behind a probe of an
  internal register that "should" have matched. For bridge reads, check
  `u_dut.mem_rdata` in the cycle after `rd_fire` (the `POPD` probe now does).
- **Launch-edge capture:** `ssp_bridge` captures `q_reg` into `q_hold` on
  the launch edge. Anything that updates on the same edge (pops, read-clears)
  must feed `q_reg` combinationally.
- **Verilog `$display` goes to stdout**, interleaved with console bytes;
  harness messages go to stderr. Separate them when reading output.
- **Bridge register lanes (R28):** byte lane *n* of a multi-byte register
  takes `mem_wdata[8n+7:8n]` (`w1/w2/w3`), never `w`. A test that writes
  such a register with `sw` and reads it back is the only thing that catches
  this; `p1a_tramp.sh` covers TRAMP_ADDR and CTRL.
- **Mecrisp line latency:** ~170k cycles per input line (each token is a full
  dictionary search). Input is buffered by the 128-byte RX FIFO (R29/D-41: ~11 ms of line-rate
  input, ~3 lines), so a script of a few lines needs no `+RXGAP` pacing; for
  longer scripts pace with `+RXGAP=<cycles>`. Put an in-band pause (byte `0x01`, `+PAUSE=<cycles>`, default 400000)
  before an escape that follows a command, or the late-executing line
  overwrites the escape's hardware hand-over (hold/own).
- **`+DBG` is noisy:** the `p1a-mt3` probe in `p1a_sim_top.v` prints on
  every cycle while the monitor TX sits at the end of a byte (thousands of
  lines). Redirect to a file and grep; consider tightening that probe.
- **Edits can silently not land** (seen in earlier sessions with batched
  parallel edits). Grep-verify each edit before rebuilding.
- **RX FIFO is 128 bytes (R29, D-41; was 8).** A sender that outruns the
  polled FW for more than ~11 ms still overflows (`STAT.RX_OVERRUN`, byte
  dropped, no RTS/CTS). The p1a harness waits for TX quiet before the rest of
  the input; `+RXGAP=<cycles>` paces bytes. The depth is `ssp_uart.FIFO_LOG2`
  (7); the array must keep its MLAB `ramstyle` hint (async head read) --
  re-measure with `bakeoff/uartfifo128` if the FIFO logic changes. Unit bench:
  `make -C sim uart-fifo`.
- **A Forth routine called from assembly may clobber `x5-x7` and `x10-x13`.** The
  kernel's `key`/`emit` hooks must not (`accept` holds its state in `x10`-`x12`), so
  `serial_key`/`serial_emit` call `pause` through `pause_safe` (R46). Anything else
  that calls Forth from a hook needs the same wrapper.
- **`dictbuild.sh` flags only the kernel's own messages** (`not found`, `Stack
  underflow/overflow/not balanced`, `Flash full`, `Ram full`): the word `stack` in
  vendored source (`stackspace`, comments) is echoed back and used to trip a bare
  `stack` match.
- **Long scripts into Mecrisp need `+LINEWAIT=1`** (waits for each line's
  `ok.`), the monitor `+LINEWAIT=2 +QUIET=<cycles>` (TX quiet). Without them
  a slow line lets the sender run ahead and overflow the RX FIFO, which shows
  up as characters silently missing mid-line. The harness takes the **first**
  occurrence of a plusarg, so put overrides before defaults.
- **A `variable` in `compiletoflash` needs an initial value** (`0 variable x`);
  without it Mecrisp reports `Stack underflow` and the rest of the build
  derails.
- **Before `console_own` drops, drain the UART** (`m-drain` in `monitor.fs`):
  the last characters are otherwise cut off.
- **Monitor silent until escape** (R25): with `+OM=1`, nothing from the FW
  appears on the pin before the escape byte; that is correct.
- **um80 ignores `.PHASE`/`.DEPHASE`** (see `AGENTS.md`).
- **Do not commit intermediates** (`AGENTS.md` "What not to commit"). Stage
  files by name. `ssp/fw/build/` is ignored; the p1a lane reads
  `ssp/fw/build/mecrisp-ssp.hex`, so build the FW first on a fresh clone.
- The REVERTED SDRAM fix noted at the `S_DONE` state must not be retried
  (`SDRAM-review-handoff.md`).
- **A firmware timing change moves where an escape lands in a running Z-80
  loop.** Smoke Part F had a hard-coded `PC=5001` that depended on this; R41's
  larger dictionary exposed it. It now checks `R` against the last step line
  (relative). Do not reintroduce absolute PCs for a free-running loop.
- **Forth definition order:** Mecrisp needs every word defined before it is
  used. `make ssp` reports a forward reference as `not found` (R39 review B6).
- **Both simulation halves stub the seam:** a wiring or polarity bug at the
  `ssp_top` ↔ CPM boundary (R39 B1/B2) is invisible to the Verilator *and*
  GHDL lanes. Check top-level connectivity explicitly.

---

## 7. Commands and simulation facts

### 7.1 Command reference

```sh
# Firmware
make ssp                          # = make -C ssp/fw: build/mrz80-ssp.mrz, the monitor the OSD loads (~4 s)
make -C ssp/fw rom                # forth_rom.mif, the committed monitor built into the core; not a routine step
make -C ssp/fw check install      # does monitor.fs compile / scp the image to the MiSTer
make -C ssp/fw boot-check         # boot the image on the p1a model (seconds)
make -C ssp/fw ssp                # kernel only -> build/mecrisp-ssp.hex (silicon map)
make -C ssp/fw qemu run-qemu      # qemu smoke variant

# Register map (after editing ssp/regs/ssp_regs.csv)
make -C sim regmap regmap-check

# Shared Z-80 disassembler (CamelFORTH + SSP), ~6 s: assemble-back check of all
# 1,784 encodings in both environments + byte-identical diff between them
make -C forth/disasm check

# Verilator lanes (run from repo root)
make -C sim lint-ssp              # ssp_top + bridge + uart + gracilis lint
make -C sim smoke-qemu dict-qemu
make -C sim seam-check ssp-map    # MrZ80.sv seam; one SSP memory map everywhere (R43)
make -C sim ssp-ram               # a monitor image on a core with too little SSP RAM says so (~1.5 min)
make -C sim p1a                   # P1a lane -> sim/ssp/obj_p1a/ssp_p1a
make -C sim p1a-vcd               # traced twin, +VCD -> sim/ssp/p1a.vcd
make -C sim tramp                 # G aaaa: ssp_tramp vs the REAL T80 (GHDL, 176 checks)
make -C sim tramp-p1a             # G aaaa: FW-side handshake on the p1a lane
make -C sim uart-fifo             # ssp_uart RX FIFO unit bench, depths 8 and 128 (iverilog)
make -C sim dict-rtl              # compile the monitor on the RTL, require the same image (over 20 min)
make -C sim smoke-p1a             # operator-session smoke (Parts A-M: session, transparency, escape, park, I/O+MAP+PHY, S, physical E/D, U, multitasker, R47 matcher + RESET CPU/SYSTEM, R50 breakpoints, R51 virtual panel, M instruction history T)
make -C sim hist                   # ssp_hist unit bench (buffer layout, repeats, wrap, hold, clear, register ring; Verilator, seconds)
make -C sim dl-path               # OSD ROM mount (R43, R-29), ~10 s
make -C sim vdu                   # SSP video console + OSD entry (R44), ~10 s
make -C sim terminal              # video terminal + ssp_vdu + serial ACIA (GHDL, R44), ~15 s
make -C sim cpu-speed             # OSD CPU speed on the whole machine; 10 MHz for the SSP (GHDL), ~1.5 min
make -C sim sdram-cache cache-sys # SDRAM cache: alone; whole machine, every CPU read checked (GHDL), ~1.5 min
make -C sim speed-port            # CPU speed port $D8 (GHDL), ~20 s
make -C sim perf-count            # performance counters $D9 + cache lamps vs an independent model, random parks (GHDL), a few minutes
make -C sim perf-words            # their Forth words in both Forths (seconds)
make -C sim direct-port           # MMU direct-access port at the three CPU speeds (GHDL), ~1.5 min
# (make -C sim fw-rom / mrom-install / fw-rom-check are aliases of the ssp/fw targets above;
#  tools/ssp_image.py is the script behind `image`, usable directly: --check, -o FILE, --install)
make -C sim integ-park integ-mux cycle-golden   # GHDL, real T80 (seconds each)
make -C sim regwrite              # R54 T80 direct register load (DIRSet/DIR) vs the real T80s, 8 cases (GHDL, ~1 min)
make -C sim bp                    # R50 breakpoints vs the real T80 + MMU + latency sweep (GHDL, ~1 min)
make -C sim panel                 # R50 fp_capture (production params, + R51 virtual board) + every lever, RV in reset (Verilator, ~1 min)
make -C sim engine-golden         # real bridge engine vs the golden T80 waveforms
# Conway's Game of Life bench (SSP leg, bench/life/ssp/): rebuilds the monitor
# image if stale, then escape -> F -> 0 LOADT -> the four cases on the p1a lane, checked against bench/life/lifecommon.py.
make -C sim ssp-profile            # the Z80 profiler: classes (qemu) and the whole of it on the p1a lane
make -C sim ssp-live               # R58 the monitor beside a running Z80, and the examples of doc/SSP_MANUAL.md
python3 bench/life/ssp/lifebench_check.py

# P1a interactive run (escape = ^] = 0x1d)
printf '\x1d1 2 + . cr\r' | ./sim/ssp/obj_p1a/ssp_p1a \
  +ROM=ssp/fw/build/mecrisp-ssp.hex +OM=1 +MAXCYCLES=12000000 \
  +IDLE=2000000 +ECHO=0
# expected tail: "1 2 + . cr 3" / " ok."

# GHDL lanes (from repo root)
sim/check_sync.sh
sim/run.sh; sim/run_cpuregs.sh; sim/run_ixmin.sh; sim/run_ixstack.sh
sim/run_forth.sh; sim/run_frontpanel.sh

# Quartus (remote, tycho)
tools/build.sh synth              # analysis & synthesis
tools/build.sh                    # full compile -> output_files/MrZ80.rbf
make install                      # scp rbf to host 'mister'
```

**p1a plusargs.** Harness (`tb_p1a_main.cpp`): `+MAXCYCLES=` `+IDLE=`
(stop after this many cycles of TX silence once input is exhausted)
`+RXAT=` (send the first input byte at this cycle; default 400000)
`+ECHO=0/1` `+PAUSE=` (length of an in-band `0x01` input pause) `+VCD` (traced build only); env `TXTRACE=1` stamps each TX
byte. RTL (`p1a_sim_top.v`): `+ROM=` `+DUMP=` `+OSD_OK=0/1` `+OM=0/1`
`+WAIT` (engine wait-state injection) `+RVRST` `+RVRST_AT=` `+NOGUEST`
`+NOSYSRST` (ignore `ssp_top.sys_rst_req`, so the monitor takes its
`SYSTEM RESET FAILED` path; R47) `+RXGAP=` `+DBG` (event traces on stdout: RX bytes, escape, ownership,
FIFO push/pop, TXDATA writes). The `[p1a] done:` line counts whole-core resets as
`sysrst=n` (R47). Exit codes: 0 ok, 3 nothing transmitted,
1 bus/ROM-illegal errors.

### 7.2 Simulation infrastructure facts

- **Two flows by language (D-33):** RV side in Verilog under Verilator
  (`sim/ssp/`), Z80 side in VHDL under GHDL (`sim/run_*.sh`,
  `sim/tb_*.vhd`). The seam is the `ssp_top` port list. Quartus mixes
  languages freely; this only affects simulation.
- **Why `*_sim.vhd` copies exist:** GHDL rejects user re-implementations of
  `STD_LOGIC_ARITH`/`STD_LOGIC_UNSIGNED`. `sim/sim_compat_pkg.vhd` supplies
  the operators; `MicrocomputerZ80CPM_sim.vhd`, `bufferedUART_sim.vhd`,
  `sd_controller_sim.vhd` are copies with only the `use` lines redirected;
  `sim/check_sync.sh` enforces sync. **Resync gotcha:** the real top level
  has no `use ieee.numeric_std.all`, so the redirect must be the pair — line
  18 → `use ieee.numeric_std.all;`, line 19 → `use work.sim_compat_pkg.all;`.
  Any edit to the top level must resync in the same change (consider
  generating the copy with `sed` in the runner — propose to the owner).
- `tb_inir_race` hitting the 20 ms cap with 0 mismatches is documented
  known-good partial behaviour (`sim/STATUS.md`).
- Behavioural stand-ins available: `behav_ram_rom.vhd`, `behav_vt_core.vhd`,
  `sdram_cdc_fake.vhd`. `testbenchs/` (sic) holds timing dumps, not HDL.
- The p1a BFM is **not** cycle-exact T80: it accepts FREEZE only at its own
  instruction boundaries. The real gate is proven only by the GHDL
  integration benches (`integ-park`, `integ-mux`, `integ-core`).
- **p1a line pacing (R47).** `+LINEWAIT=2` releases the next input line only
  after TX has been quiet for `+QUIET=n` cycles. A command that busy-waits —
  `RESET SYSTEM`'s 100 ms withdrawal timer — therefore needs `+QUIET` bigger than
  the wait (Part J4 uses `+QUIET=5500000`), or the 128-byte RX FIFO overruns and
  later lines vanish without an error. First occurrence of a plusarg wins.
- **p1a whole-core reset twin (R47).** `p1a_sim_top.v` models `MrZ80.sv`'s
  self-clearing `ssp_sys_reset` stretch, drives `ssp_top` and the BFM reset
  from it and counts the events (`sysrst=n` on the `[p1a] done:` line);
  `+NOSYSRST` makes it ignore the request. The real top-level wiring is guarded
  statically by `sim/check_seam.py`, because this lane has no `MrZ80.sv`.

---

## 8. Conventions (owner)

- **Rounds:** each owner session is a round `Rn` in `SSP_DESIGN.md` §17;
  decisions get `D-nn` rows in §2 (with rejected alternatives); open
  questions are `OQ-nn` in §14 with a lean. Status tags
  `[verified]/[decided]/[proposed]/[open]/[deferred]`. Version stays
  v1.0-draft; the round number is the real version.
- **Never rewrite design history.** Mark wrong earlier statements with an
  inline `[Rn erratum: …]`; superseded text stays.
- The owner usually accepts a recommendation set with targeted
  modifications — implement the modification exactly and log the declined
  alternative. For real choices use the question tool, recommended option
  first, labelled "(Recommended)".
- **Commits:** at the end of each step/round, descriptive message via
  heredoc (`git commit -F - <<'MSG'`; zsh breaks on `"` inside `-m`). Stage
  files explicitly.
- Naming is canonical since R13: `ssp_*` modules, `ssp/rtl`, `ssp/fw`,
  `SSP_CTRL`/`SSP_CHAIN`, FW word `PAGE n`. "ODT" only for Intel heritage.
- Editing `SSP_DESIGN.md` (~2400 lines, very long table rows): use the edit
  tool with a short unique substring; for larger moves, a Python script with
  `assert s.count(old) == 1`. Verify no CR bytes: `grep -c $'\r' <file>` → 0.
- **Documents:** two SSP documents with the update rules in §0. Plans live in
  this file, not in separate plan files.
- Update `HARDWARE.md` incrementally with each landed surface, and keep the
  `REQUIREMENTS.md` item 1 note current (carried from the retired
  `SSP_DESIGN.md` §16 checklist).

---

## 9. Reference notes

### 9.1 FemtoRV32-gracilis (`module FemtoRV32`)

- Instantiate with `ADDR_WIDTH=30` (default 24 aliases the memory map) — D-34.
- `reset` is active-low; `RESET_ADDR` defaults to 0.
- Bus: `mem_rstrb` one-cycle read strobe, data expected next cycle unless
  `mem_rbusy` (tied 0 here — launch+1 native, D-36); writes via non-zero
  `mem_wmask`, stall with `mem_wbusy`.
- No trap/halt output: `STATUS.RV_TRAP` reads 0 (reserved); liveness is
  `STATUS.RV_ALIVE` (R25).
- R52 derivative (`Components/RISCV/femtorv32_gracilis_mrz80.v`): `MULHSU`
  fixed; `ECALL`/`EBREAK`/`C.EBREAK` trap to `mtvec` (`mcause` 11/3), other
  funct3=0 `SYSTEM` encodings trap with `mcause` 2, `WFI` is a no-op, `MRET`
  only on its exact encoding; `mepc` is writable. Upstream ran all of
  ECALL/EBREAK/WFI as `MRET`, and `C.EBREAK` jumped to 0. Mecrisp sets no
  `mtvec` (not reset; powers up 0), so a stray trap still lands at 0, a
  firmware restart, as before.
  Details and the gaps left: `Components/RISCV/PROVENANCE.md`.
- File-scope `` `define NRV_* `` macros are global within a Quartus
  compilation — harmless unless a name collides.
- Register file is `registerFile[31:0]` (hierarchical probes:
  `u_dut.core.registerFile[n]`, `u_dut.core.PC_new`, `u_dut.core.state`).
  Mecrisp uses `s1` (x9) as data-stack pointer and `s0` (x8) as TOS.

### 9.2 SSP memory map and FW console

ROM `0x0000_0000` (128K; writable only in dictionary window
`0x5000..0x20000`, D-35), RV RAM `0x1000_0000` (96K, room to grow up to the
bridge, D-50), bridge `0x2000_0000` (4K, word index `mem_addr[11:2]`). FW console (`ssp/fw/terminal.s`): TXDATA `+0x120`,
RXDATA `+0x124`, STAT `+0x128` (bit0 tx_ready, bit1 rx_avail, bit2
overrun), CTRL `+0x12C`.

### 9.3 Codebase anchors

- `MrZ80.sv`: `module emu`; OSD config string ~line 380–400; status bits in
  use: 0 (reset), 9–11 (baud O9B), 12 (serial port select), 13 (boot-load
  target), 14 (flow control), 15 (retired: may be set in saved settings), 16–19 (panel
  profile), 33:32 (CPU speed, 0 = 25 MHz; `CONF_STR` letter `o`). Serial routing ~lines 698–749. `MicrocomputerZ80CPM` instance
  ~line 987.
- `MicrocomputerZ80CPM.vhd`: T80s instance `cpu1` ~line 384; FREEZE tie-off
  ~407; `n_BUSRQ <= '1'` ~416; `cpu_wait_n` ~475; capture chain
  `CHAIN_BITS => 384` ~1050 (300 bits used; BUSRQ/M1/HALT/BUSAK lamps at
  256–259 already exist); SDRAM speculative-read commentary ~980–1090.
- `SIGNAL-CAPTURES.md` is the authoritative capture-chain map; update it in
  the same change as any chain edit.
- LED profile tooling: `Components/FRONTPANEL/tools/` (YAML → `.fpp`).
- History docs worth knowing: `HISTORY.md`, `SDRAM-review-handoff.md`,
  `sim/STATUS.md`.

---

## 10. Environment facts (verified 2026-10-26/27)

### 10.1 Local workstation (Debian forky/sid)

| Tool | Version | Notes |
|---|---|---|
| `riscv64-unknown-elf-gcc`/binutils | 15.3.0 / 2.47 | flags `-march=rv32imc_zicsr_zifencei -mabi=ilp32`; ship your own linker script (default picolibc script breaks `-nostdlib` links) |
| `verilator` | 5.048 | |
| `ghdl` | 6.0.0 | |
| `iverilog` | 13.0 | version flag `-V` |
| `yosys` | 0.66 | |
| `gtkwave` | 3.3.127 | needs a display |
| `qemu-system-riscv32` | 11.1.2 | `-M virt -cpu rv32 -bios none -kernel <elf>` |
| `gdb-multiarch` | — | qemu `-s -S`, `target remote :1234` |
| um80/ul80 | — | only via `tools/z80tool.sh`, `um80.sh`, `ul80.sh`, `z80asm.sh` |
| `pasmo` | present | **forbidden** for Z80 code |
| `docker`, Questa | missing | Docker only on `tycho`; GHDL replaces Questa |
| `git-filter-repo` | missing | `git filter-branch` used for the R26 purge |

### 10.2 Network from the agent shell

- `git push`/`fetch` to `origin` (`git@github.com:lmamakos/MrZ80`, SSH)
  **works** (verified 2026-10-27, R27 push; earlier notes said SSH was not
  authorized — no longer true for this repo). `git clone https://...` of
  other repos still fails (credential prompt, no TTY).
- Works: `curl` to `raw.githubusercontent.com` (single files) and
  `api.github.com` (unauthenticated, ~60 req/h; use `-L`).
- `webfetch`/`websearch` tools work.

### 10.3 Remote Quartus (`tycho`)

- `tools/quartus_build.sh` runs Quartus 17.0 in Docker on `tycho` against
  `Projects/z80fp/MrZ80`, **the same tree as this workspace** (no sync step;
  owner-confirmed). The script's header comment naming
  `RomWBW_MrZ80_MiSTer` is stale. `ssh -t` may complain without a TTY; do
  not edit the script without the owner's agreement.
- Bake-off fits (R21, `bakeoff/`): gracilis 1,128 ALM / 540 reg / 64.13 MHz;
  memory 130 M10K blocks for 64K ROM + 64K RV RAM.

---

## Appendix A. Completed P1a execution notes (R26–R35, kept for recipes)

The ordered P1a plan and the per-step working notes, preserved because
source comments and later work still rely on their recipes (for example the
`CTRL` register sequence for `G aaaa` in step 1, item 2). Design rationale
for each round is in `SSP_DESIGN.md` §17. Commit history: `git log --oneline`.

### A.1 R26 fixes

1. **RXDATA one-pop lag** (`ssp_bridge.v`): the CPU received the byte from
   the previous read, so Enter was seen one key late. RXDATA now reads the
   combinational FIFO head; empty read returns 0.
2. **Console TX mux** (`ssp_top.v`): final form
   `snac_txd = (console_own & CONN_ROUTE.out_snac) ? mon_txd : z80_txd`.
   An interim R26 edit dropped the Z80 path; that was wrong, because
   `MrZ80.sv` routes the Z80's `serial_tx` to the SNAC TX. **The monitor is
   silent on the pin until the operator escapes** — by design (R25).
3. **Harness** (`tb_p1a_main.cpp`): models an operator in two steps (first
   byte — the escape — at `+RXAT`, remaining bytes once the monitor's output
   has been quiet for 100k cycles); `+ECHO=0` fixed.

### A.2 R28: `G aaaa` hardware (design in `SSP_DESIGN.md` §7.4 / §17 R28)

- **`ssp/rtl/ssp_tramp.vhd`**: Z80-CPU-only reset vent (release stretched
  to >= 8 `cpu_cen`) + reset-vector injector (`C3 lo hi` on the first three
  reads at `$0000..$0002`, primed only if `TRAMP_EN` is set *during* reset),
  `done` pulse -> bridge hardware-clears `CTRL.TRAMP_EN`.
- **Bridge/top:** ports `tramp_arm`, `tramp_target`, `tramp_done`.
- **Tests:** `make -C sim tramp` (GHDL, real T80s, 176 checks, mutation-tested)
  and `make -C sim tramp-p1a` (firmware-side handshake from the Mecrisp REPL:
  `G $0200`, plain reset -> `$0100`, park-at-target `$0300`).
- **Bug found and fixed:** the bridge used lane-0 write data for *every* byte
  lane, so any 32-bit store to a multi-byte register was wrong (TRAMP_ADDR,
  CTRL bits 9:8, MEM_ADDR, AR, BPn, ...). All 20 lane lines now use `w1/w2/w3`.
  **Any new multi-byte register must follow that pattern.**
- **Finding:** `FREEZE_req_n` is unused in `T80.vhd`; the park request is
  `BUSRQ_n` (gated inside the T80 by `freeze_ok`). See step 4.
- BFM: now resets like a T80 (PC=0, BusAck dropped), executes a real `JP`,
  and grants a freeze with PC = next instruction.

### A.3 Ordered P1a plan (all steps done)

Each step lists the goal, the work, the files, and the exit check. Do them
in order; steps 2 and 3 can overlap. Commit at the end of each step with a
descriptive message (heredoc, see §8). Log design-level changes as a new
round (R27, …) in `SSP_DESIGN.md` §17.

#### Step 0 — Housekeeping (small, do first)

- **DONE (R30):** R24/R25 log entries written, OQ-22 closed, D-25 amended.
- `r24-p1a` is pushed to `origin` (`lmamakos/MrZ80`, owner-approved R27).
  Note: the remote named `upstream` is MiSTer-devel/MultiComp_MiSTer, the
  project this was forked from — never push there.

#### Step 1 — Monitor FW for P1a (Verilator lane) — **DONE (R30)**

*(Kept below for reference. Deviations: `F` instead of `X` for "to Forth"
because `X` is the hardware escape in ODT; `R` was implemented; the monitor
is a dedicated loop, not Forth words; R-46/R-23 are exercised by every smoke
run. Command letters are still the owner-open proposals.)*

**Goal:** the P1a FW command set running on the p1a lane, plus automated
smoke and dictionary-build scripts.

**Work:**

1. **Command set — decided R27 (D-39).** The owner redefined the P1a
   commands around what an operator needs; the old `E D G H R X` list and the
   v0.1 table (not in the repo) no longer apply. A primitive framework,
   expected to grow considerably:

   | Command | Behaviour |
   |---|---|
   | `E aaaa [n]` | Examine memory: hex + ASCII dump from `aaaa` (default length, e.g. 16 or 128 bytes — pick and document) |
   | `D aaaa` | Modify memory interactively: print `aaaa: xx ` with the current contents; a hex value replaces it, a **bare carriage return leaves it unchanged**; then advance to the next address; `.` ends the session |
   | `G aaaa` | Go: start the Z80 at `aaaa` (trampoline after reset vent, D-02 — see item 2) |
   | `G` | Continue: resume the parked CPU and hand the console back to the Z80 |

   Letters and the `.` terminator are proposals the owner left open; confirm
   if you change them. Escape already parks the Z80, so no separate halt
   command is needed. `R` (registers from `SNAP_REG0..6`, per
   `t80_reg_debug_vector.md`; prefix `*MID-INSN*` if
   `STATUS.AT_BOUNDARY`=0) is a natural early addition, not required.
   Mecrisp is a Forth: either define these as words that parse their
   arguments (`E 1000` with `hex` base; e.g. via `token`/`parse-name`), or
   write a small dedicated command loop entered on escape. The design's ODT
   protocol (§10.1: `.` prompt, uppercase responses) suggests the latter;
   choose and record it.
2. **`G aaaa` — hardware is DONE (R28); the monitor word remains.** Use the
   register-level recipe proven by `sim/ssp/p1a_tramp.sh` (all writes are
   32-bit stores of full values; keep bit 5 `ESC_BREAK_EN` or the escape is
   disabled; do NOT read-modify-write `CTRL` after the injection completes —
   hardware clears bit 4 and a stale RMW would re-arm):

   ```
   \ G aaaa  (Z80 parked, console owned: CTRL = $122)
   aaaa  SSP_TRAMP_ADDR !            \ target
   $133  SSP_CTRL !                  \ arm + vent: TRAMP_EN|hold|own|esc|Z_RST_N
   $030  SSP_CTRL !                  \ release reset, drop hold, return console
   \ plain G (no address):  $020 SSP_CTRL !   (never injects)
   \ "set PC, stay parked": $132 SSP_CTRL !   (reset released, hold+own kept;
   \    Z80 executes the injected JP and parks AT aaaa; console stays)
   ```
   After the `$030` write the monitor is muted (Z80 owns the console), so
   print any "going to aaaa" text *before* it. The T80 does not grant the
   park until an instruction boundary; the 8-`cpu_cen` vent is enforced in
   hardware, so no FW delay is needed between the two `CTRL` writes (the
   p1a lane has ~100k cycles between them anyway). OQ-05 (a breakpoint inside
   the `$0000..$0002` window) is a P2 concern: no BP logic exists yet.
3. **Print on escape, not at boot.** A banner printed while the Z80 owns
   the console is lost. Have the monitor wait for `STATUS.FW_CONSOLE_OK`
   (bit 13) and print its banner/prompt when it gains the console. The
   kernel banner comes from `welcome` in `ssp/fw/mecrisp-quintus-ssp.s`;
   the app layer decides when to talk.
4. Write `ssp/fw/apps/monitor.fs` using the generated `ssp/fw/ssp-regs.fs`
   constants. Memory/IO access goes through the D-30 sequencer:
   `MEM_ADDR`/`MEM_DATA`, kick via `MEM_CTL` (bit0 kick, bit1 read, bit2 IO,
   bit3 use shared regs), poll `STATUS.SEQ_BUSY`, read `ENG_STAT` (read
   clears; `ENGINE_ERR` set if kicked while not parked, in physical mode, or
   while busy). Park/resume via `SSP_CTRL` (see the CSV for field names).
5. **Make the BFM memory writable.** Today `sim/ssp/z80_bfm.v` answers
   engine memory reads with a fixed pattern (`addr ^ 0x5A`, ~line 195) and
   does **not** store memory writes (only I/O writes are captured). Back
   engine reads/writes with a real 64K array (it can start from the same
   pattern) so a modify/examine round trip is testable.
6. Write `sim/ssp/dictbuild.sh` and `sim/ssp/p1a_smoke.sh`, cloned from
   `sim/ssp/dictbuild_stub.sh` and `sim/ssp/smoke_stub.sh` (D-35
   `compiletoflash` capture via `+DUMP=`; artifacts in their own name space —
   do not overwrite the P0 goldens). The smoke should script: escape, `E`
   dump (check pattern), `D` session (replace one byte, leave the next
   unchanged with a bare CR, end with `.`), `E` again (verify both), `G`
   (Z80 resumes, console returns), second escape, `G aaaa` (Z80 restarts
   at `aaaa`).
7. Add an **OM-off transparency** case (`+OM=0`): every byte, including
   `ESC_CHAR`, must reach the Z80 (BFM `guest_rx_count`), no park (R-43).

**Exit:** `make -C sim smoke-p1a dict-rtl` PASS; R-43, R-46 (polled FW, IRQ
tied off) and R-23 demonstrated on the p1a lane; `lint-ssp`,
`smoke-gracilis`, `dict-gracilis` still PASS.

#### Step 2 — GHDL integration benches (real T80, VHDL side) — **DONE (R31)**

*(Kept below for reference.)* Delivered: `tb_integ_park` (R-40),
`tb_integ_mux` + the golden-waveform pair `tb_cycle_golden` / `p1a_engine_golden.sh`
(R-42), which found and fixed three engine bugs (see `SSP_DESIGN.md` R31).
**Still open for step 4:** R-42's "SDRAM/BRAM/MMU" half -- re-run `tb_integ_mux`'s
engine cycles against the real fabric once the mux is in the CPM core.

**Goal:** prove the Z80-side RTL with the real T80, MMU and SDRAM client
FSM — the BFM in step 1 does **not** model the T80 FREEZE gate.
`sim/tb_tramp.vhd` (R28) is a working template: real `T80s` in the production
configuration, `cpu_cen` 1-of-5, a protected-type memory and read-cycle log, a
wait-state generator, and park/BusAck helpers.

GHDL cannot read Verilog (D-33), so these benches drive the bridge-side
signals (`BUSRQ_n` park request, engine master inputs) from a small VHDL stimulus
model instead of `ssp_top`. Follow the existing runner pattern
(`sim/run_*.sh`, `ghdl --std=08 -fsynopsys --workdir=/tmp/<name>`; payloads
assembled with `tools/z80asm.sh`).

1. **`sim/tb_integ_park.vhd` + `sim/run_integ_park.sh` (R-40):** assert
   `BUSRQ_n` at random points across a directed instruction mix — DD/FD/
   CB/ED prefixes, DDCB-indexed bit ops, LDIR/OTIR, HALT, EI + interrupt
   shadow, IM2 acknowledge. Check every park lands with `would_boundary`
   true and the snapshot PC equals the next instruction. Start from the
   `sim/run_cpuregs.sh` file set (T80 only).
2. **`sim/tb_integ_mux.vhd` (R-42):** instantiate `ssp/rtl/z80_bus_mux.vhd`
   in front of the MMU/SDRAM client path; engine reads/writes to SDRAM,
   BRAM and I/O must produce the same `MRD_T1`/strobe/wait waveforms as T80
   cycles (golden compare); the select never flips without BusAck. Read the
   comment block above the SDRAM client FSM in `MicrocomputerZ80CPM.vhd`
   (~lines 980–1090, `sdram_spec_go <= cpu_mrd_t1 and phys_in_sdram` at
   ~1093) before writing it.
3. Leave BP self-loop injection (R-41/OQ-23) for P2.

**Exit:** both benches PASS; the R25 regression set still passes
(`sim/check_sync.sh`, `run.sh` 115 iterations / 0 mismatches,
`run_cpuregs.sh` 8/8, `run_ixmin.sh` 10/10, `run_ixstack.sh`,
`run_forth.sh`).

#### Step 3 — Synthesis prerequisites — **DONE (R32; `MrZ80.qsf` entries added in R33)**

1. **RAM wrapper:** create `ssp/rtl/ssp_sdp_ram.vhd` from
   `bakeoff/ssp_sdp_ram.vhd` (16K×32 altsyncram `DUAL_PORT`, explicit IP —
   D-36; Quartus 17 inference failed). Add an `init_file` generic for the
   MROM instance; the bake-off wrapper has none. `sim/ssp/ssp_sdp_ram.v`
   stays the Verilator twin.
2. **Factory ROM image — decided R27 (D-38): commit it.**
   `tools/bin2hex.py` emits `$readmemh` words for Verilator; Quartus needs
   `.mif` or Intel HEX. Add a converter (or a mode of `bin2hex.py`) and a
   Makefile target in `ssp/fw` that produces the committed image (e.g.
   `ssp/fw/forth_rom.mif`, outside the ignored `build/` dir). It must include
   the monitor dictionary (the D-35 merged kernel + app image, as produced by
   the dictionary-build script), not just the bare kernel. Recommit it
   whenever the FW changes, and say so in the commit message. GPLv3 is not
   an issue (owner): the source is always available.
3. **`MrZ80.qsf`:** add `VERILOG_FILE` entries for `ssp_top.v`,
   `ssp_bridge.v`, `ssp_uart.v`, `Components/RISCV/femtorv32_gracilis.v`;
   `VHDL_FILE` for `ssp_sdp_ram.vhd`, `z80_bus_mux.vhd`, `ssp_tramp.vhd`,
   `ssp_regs_pkg.vhd`; a `SEARCH_PATH` for `ssp/rtl` (for
   `` `include "ssp_regs.vh" ``). Per `AGENTS.md`, run Analysis & Synthesis
   after `.qsf` changes. Gracilis has file-scope `` `define``s (§9.1) —
   check for macro collisions.

**Exit:** `tools/build.sh synth` succeeds with the SSP instantiated (step 4)
or with a temporary stub top.

#### Step 4 — Top-level integration — **DONE (R33); `make -C sim integ-core` is the R-42 SDRAM/BRAM/MMU bench**

**Rules:** `sys/` is untouchable. Keep the T80 strictly vanilla when the SSP
is disabled (P-B: monitor-disabled must be indistinguishable from
monitor-absent).

1. **`MicrocomputerZ80CPM.vhd`** (CPM core, VHDL):
   - Insert `z80_bus_mux` at the T80 output boundary (address, data out,
     MREQ/IORQ/RD/WR, `mrd_t1`, `M1_n`); export the engine-master ports and
     T80 status (`busak_n`, `m1_n`, `halt_n`, `would_boundary`, MC/TS/ALT,
     `REG`) through new entity ports.
   - Park request: drive `n_BUSRQ` (~line 416, currently `'1'`) from the
     bridge's `z_busrq_n`. **`FREEZE_req_n` (~line 407) is a dead port in the
     T80 — leave it `'1'`.** `cpu_wait_n` is at ~475.
   - Instantiate `ssp_tramp` (R28): `sys_rst_n` = `reset_n_internal`,
     `z_reset_n` = bridge, `t80_rst_n` -> the T80's `reset_n` (replacing
     `reset_n => reset_n_internal`, ~line 387), `cen` = **ungated** `cpu_cen`,
     `arm`/`target`/`done` to the bridge, `addr`/`mreq_n`/`rd_n` = the Z80
     nets *after* `z80_bus_mux`, `din_in` = today's `cpuDataIn` mux output
     (~line 965) and `din_out` -> the T80 `di`. Decide whether the capture
     chain's bus-data view (`fpStaticDataBus`) should see the raw or the
     injected byte (injected is more truthful). With the SSP idle the module
     is transparent: `t80_rst_n = reset_n_internal` and `din_out = din_in`
     (confirm with the golden regressions).
   - Update `sim/MicrocomputerZ80CPM_sim.vhd` in the same change
     (`sim/check_sync.sh`; recipe and gotcha in §7.2).
2. **`MrZ80.sv`** (core shell):
   - Instantiate `ssp_top`. OSD status bits: design uses **bit 20 = monitor
     enable (`osd_ok`)** and **bit 22 = Serial Escape (`OM`)**; also a
     "Reset SSP" item for `rv_rst_n`. Bits 0, 9–19 are taken (§9.3).
   - **Console port — decided R27 (D-40): the SSP console follows the OSD
     port selection.** Recommended wiring: put `ssp_top` *after* the
     existing select mux — `snac_rxd` ← `serial_rx` (already the selected
     port, ~line 704), and feed `snac_txd` back into the existing TX select
     logic in place of the Z80's `serial_tx` (~lines 736–749), with
     `z80_rxd`/`z80_txd` going to the Z80 ACIA. Then either port
     works with no extra muxing. RTS/CTS flow control stays Z80-only
     (the SSP UART has none, R4). If this proves difficult, the owner
     allows deferring it, together with an OSD video + keyboard console
     (D-19, P3); SNAC-only is then the fallback.
   - `baud_increment` must be the same O9B divider the Z80 UART uses
     (shared truth, `SSP_DESIGN.md` §5.3).
   - Tie `dl_*` (MROM download, P1b) inactive.
3. Capture chain: the 64-bit `SSP_CHAIN` export was allocated bits 292–355,
   but other signals have taken 292–367; it now starts at **368** and needs a
   larger `CHAIN_BITS` than 384. Not needed
   for P1a; when added, update `SIGNAL-CAPTURES.md` in the same change.

**Exit:** with OSD monitor-enable off, the core behaves exactly as before
(CP/M boots and runs; GHDL regressions unchanged); full compile passes
timing.

#### Step 5 — Hardware first light (P1a exit) — **DONE (R35): all items PASS on hardware 2026-10-27; P1a CLOSED**

`tools/build.sh` (full compile on `tycho`), then `make install` (scp to
host `mister`). P1a exit criteria (`SSP_DESIGN.md` §15): on hardware,
escape into the SSP, examine/deposit Z80 memory, resume — with OM off
proven bit-transparent. Record results as a design round.

