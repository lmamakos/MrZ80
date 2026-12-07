# Components/RISCV — Vendored Core Provenance

P0 two-core bake-off candidates (`doc/SSP_DESIGN.md` D-09 / OQ-20, round R14).
Vendored 2026-10-26 via raw HTTPS fetch from upstream `master`; files are
**verbatim upstream** (LF-normalization not required — fetched files contain
no CR bytes, confirmed by `grep -c $'\r'` = 0).

Do not hand-edit these files. To update: re-fetch from the pinned URL below
at a new revision, update pins + SHA-256 table, and note the delta here.

## picorv32 — PicoRV32 (bake-off entrant A)

| | |
|---|---|
| File | `picorv32.v` (self-contained; includes `picorv32_regs` and the PCPI/AXI/WB wrapper modules — unused wrappers inert when not instantiated) |
| Upstream | https://github.com/cliffordwolf/picorv32 (redirects to YosysHQ/picorv32) |
| Pinned at | repo HEAD `b91f32488a1f23b491b93d2c52bd45a4683c03f2` (2024-03-26); `picorv32.v` last modified `de92ce54e8a3f24f2adc6b5d04de35e4edb873e5` (2023-08-20) |
| License | ISC — full text in the file header (Claire Xenia Wolf, 2015) |
| Config for P0 | `COMPRESSED_ISA` param ⇒ RV32IMC (OQ-20: this parameter, not a separate file) |
| Intent | P0 bake-off entry: synth on `5CSEBA6U23I7` via `tools/build.sh synth`; optional riscv-formal (eqy container). **Not yet added to `MrZ80.qsf`** — wire in at P0 harness commit |

SHA-256:

```
0836050971b3c6cdd28ac3b1e5719a67fb645161912bef1e472e63995ceb0622  picorv32.v
```

## femtorv32_gracilis — FemtoRV32 "Gracilis" (bake-off entrant B)

| | |
|---|---|
| Files | `femtorv32_gracilis.v` (+ `utils.v`) |
| Upstream | https://github.com/BrunoLevy/learn-fpga — `FemtoRV/RTL/PROCESSOR/` |
| Pinned at | repo HEAD `5c08c870315c09ccd9ec64ccde20ab3375b3f273` (2025-11-18); `femtorv32_gracilis.v` last modified `ad5b19fb0b91cf6dbf9ad425ecbbde6e26831c3a` (2021-11-19) |
| License | BSD-3-Clause (c) 2020 Bruno Levy — `LICENSE.learn-fpga` (repo LICENSE; individual source files carry no SPDX headers). **OQ-20 license-terms check: satisfied — BSD-3-Clause is permissive-family; vendoring with the license text is compliant** |
| ISA | Header: **RV32IMC + CSR + MRET**; native interrupts via **standard** `mtvec/mepc/mcause/mstatus` CSRs (unlike picorv32's custom `getq/retirq/maskirq` instructions — v1 FW is polled anyway, `SSP_DESIGN.md` D-27) |
| Intent | P0 bake-off entry (same harness as picorv32). **Not yet added to `MrZ80.qsf`** |

SHA-256:

```
e000c6926586d6546bcc0ac3eb8829745dfff9f7a8c3a58a49faac9715c4039e  femtorv32_gracilis.v
3ec6a51a4959c976125c911faebcb9a6125bef578a9ed3da2717f5c5fd8b07d7  utils.v
dae852f7354066fe13901a60a49ac4f7e45b9ae16fec901e12e24218da0ea999  LICENSE.learn-fpga
```

### `utils.v` note

Upstream's synthesis file list pairs `femtorv32_gracilis.v` with `utils.v`,
so it is vendored for fidelity. Content is debug-macro glue only
(`VERBOSE`/`BENCH`/`verilator` `define wrappers) — `gracilis` itself does not
instantiate anything from it; keep it for simulation/lint parity.

### Flag for P0 (OQ-20 evidence list)

`femtorv32_gracilis.v` sets firmware-generation flags
`` `define NRV_ARCH "rv32imac" `` while its header documents the ISA as
**RV32IMC** (no atomics — consistent with R14's "atomics absent on both"
finding). The `NRV_*` defines are consumed by learn-fpga's firmware Makefiles
only, not by the RTL; at P0 we build FW with our own
`-march=rv32imc_zicsr_zifencei -mabi=ilp32` and ignore `NRV_ARCH`. Verify no
`AMO*` instruction is decoded (grep at P0 harness commit) to close this.

### `femtorv32_gracilis_mrz80.v` — local derivative, the SSP core (NOT verbatim)

Since 2026-12-07 the SSP runs this derivative, not the vendored file: it is the
one `MrZ80.qsf` and the Verilator lanes (`sim/Makefile` `lint-ssp`/`p1a`/
`p1a-vcd`, `sim/ssp/run_panel.sh`) compile. `femtorv32_gracilis.v` stays
verbatim so the delta is `diff femtorv32_gracilis.v femtorv32_gracilis_mrz80.v`;
the `bakeoff/` projects still use the original. Changes (marked `[MrZ80]` in
the source), each a defect against RV32IMC found in the 2026-12-07 review:

1. **`MULHSU` signedness.** Upstream treated rs1 as unsigned and rs2 as
   signed, the reverse of the spec (`-3 7 mulhsu` gave 6, not -1). One line.
2. **Exact `SYSTEM` funct3=0 decode.** Upstream ran every such encoding as
   `MRET` (jump to `mepc`); `ECALL`, `EBREAK` and `WFI` in Mecrisp all
   rebooted it. Now `MRET` needs its exact encoding, `WFI` is a no-op,
   `ECALL`/`EBREAK` trap to `mtvec` with `mepc` = the instruction and
   `mcause` 11 / 3, and any other encoding traps with `mcause` 2 (illegal
   instruction). A trapping instruction writes no register.
3. **`C.EBREAK`** added to the decompressor; upstream decoded `0x9002` as
   `C.JALR x0`, a jump to address 0.
4. **`mepc` writable** by `CSRRW`/`CSRRS`/... (bit 0 forced to 0), so a
   handler can step past the trapping instruction; **`mcause`** reads
   `{interrupt, 27'b0, code}` instead of only bit 31, and keeps its value
   across `MRET`. Interrupt behaviour is unchanged (cause `0x80000000`); a trap
   of either kind blocks interrupts until `MRET`. `interrupt_request` is tied
   to 0 in `ssp_top` anyway (D-27).

Still not RV32IMC, deliberately unchanged: no misaligned-access trap or
support (a misaligned load returns the aligned word, a misaligned store
corrupts it); no illegal-instruction trap outside `SYSTEM` (custom opcodes and
`AMO*` do nothing useful and may write 0 to rd); `AUIPC` and jump targets
truncated to `ADDR_WIDTH`; and of the CSRs only `mstatus`, `mtvec`, `mepc`,
`mcause` and `cycle`/`cycleh` exist; the rest (`misa`, `mscratch`, `instret`,
`time`, ...) read 0 and ignore writes. The Mecrisp firmware uses none of these.

Verified in the p1a Verilator lane with directed tests (all four trap kinds
return through a Forth handler that reads `mcause`/`mepc`, bumps `mepc` and
executes `MRET`), lint (`make -C sim lint-ssp`) and the p1a regression lanes.
Mecrisp runs cycle-identically: none of the changes touches an instruction it
executes in normal operation.

## femtorv32_petitbateau — FemtoRV32 "PetitBateau" (RV32IMFC, candidate FPU core)

| | |
|---|---|
| Files | `femtorv32_petitbateau.v` (CPU; `` `include``s `petitbateau.v`, the FPU) — verbatim upstream, commit `3a882bc` |
| Upstream | https://github.com/BrunoLevy/learn-fpga — `FemtoRV/RTL/PROCESSOR/` (revision not pinned at import) |
| License | BSD-3-Clause, same `LICENSE.learn-fpga` |
| Intent | Possible future SSP core if floating point is needed. **Not in `MrZ80.qsf`**; Gracilis remains the SSP core |
| FP accuracy | **Not IEEE 754 compliant; will not be fixed** (owner, 2026-12-07). Measured behaviour and errors: [`PETITBATEAU-FP.md`](PETITBATEAU-FP.md) |

SHA-256:

```
ebff1bccffa4a97106a082b9db212d9a0e5366430eb2b3e30829981ad0e9254d  femtorv32_petitbateau.v
8ea9b19ee3c5caa960b259a37a64f658c30ad0cddc8cb5d63345ab602f14b4fe  petitbateau.v
```

### `femtorv32_petitbateau_mrz80.v` — local derivative (NOT verbatim)

The one deliberately modified file in this directory; the vendored originals
above stay untouched so the delta is always reviewable with
`diff femtorv32_petitbateau.v femtorv32_petitbateau_mrz80.v`. It still
`` `include``s the unmodified `petitbateau.v`. Four changes; FP results
bit-identical to upstream, integer results identical to Gracilis, in the
p1a lane (both cores shared the `MULHSU` bug that change 4 fixes):

1. **Register file in block RAM.** Upstream reads (two address sources) and
   the write share one if/else chain, which Quartus 17 does not recognise as a
   RAM: the 64x32 three-read-port file became ~2,000 flip-flops plus muxes.
   Rewritten as one enabled read per port and a separate write block. The
   rs3 port (FMA only) reads a 32x32 shadow of the FP half, `fpRegShadow`:
   reading `registerFile` with a constant address MSB made Quartus split the
   array and leave f0..f31 in flip-flops.
2. **No `DECOMPRESS_GETREGS` state.** Registers are read in `WAIT_INSTR` from
   the decompressed instruction (as Gracilis does), so a compressed
   instruction no longer costs an extra clock.
3. **Single-cycle `MUL*`.** The product is combinational and written back in
   `EXECUTE` (as Gracilis does); upstream registered it and waited a state.
   `DIV`/`REM` unchanged.
4. **`MULHSU` signedness**, the same one-line fix as in
   `femtorv32_gracilis_mrz80.v`. Its `SYSTEM` decode is still upstream's
   (every funct3=0 encoding acts as `MRET`); port change 2 of the Gracilis
   derivative before using this core as the SSP.

Measured 2026-12-07, full Quartus 17.0 builds of the whole design (only the
SSP core swapped) and the p1a Verilator lane running Mecrisp:

| SSP core | Design ALMs | CPU ALMs (of which FPU) | CPU M10K | CPU path slack | `clk_sys` slack | Mecrisp cycles vs Gracilis |
|---|---|---|---|---|---|---|
| Gracilis (production) | 17,375 | 978 | 2 | 4.5 ns | 2.14 ns | 1.00 |
| PetitBateau, upstream | 20,346 | 4,051 (1,281) | 0 | 4.4 ns | 2.26 ns | 1.12 – 1.28 |
| PetitBateau, `_mrz80` | 18,598 | 2,292 (1,258) | 3 | 4.3 ns | 2.23 ns | 1.00 |

Slack is the worst slow corner; `clk_sys` is 50 MHz (20 ns). With `_mrz80` the
worst `clk_sys` path is in `ssp_vdu`, not the CPU. The tightest clock in the
design stays the HDMI scaler (`sys/ascal`), whose slack wandered between
0.29 and 0.73 ns across these builds with placement alone. Integration notes:
add it as a `SYSTEMVERILOG_FILE` (the FPU uses `` `` `` token pasting) with
`SEARCH_PATH Components/RISCV`; it defines `FemtoRV32` and `decompressor`,
so it replaces Gracilis rather than coexisting with it; the Verilator lanes
need `-IComponents/RISCV -Wno-fatal` (two `GENUNNAMED` warnings in the FPU).
