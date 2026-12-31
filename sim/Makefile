# sim/Makefile -- simulation & consistency targets (D-28 / D-29).
#
# Convention: heavy per-bench runs stay in the existing sim/run_*.sh
# scripts (GHDL, project-root-relative); this Makefile is the thin
# discovery surface. New SSP benches land here as sim/run_ssp_*.sh
# (integration, GHDL -- real T80/MMU/SDRAM, D-33 VHDL side) and
# sim/ssp/ (Verilator, RV side + BFM) with targets below.

ROOT := $(CURDIR)/..

.PHONY: cpu-speed speed-port direct-port sdram-cache cache-sys bp regwrite panel strobe-chain regmap regmap-check sync fw smoke-qemu dict-qemu lint-ssp seam-check osd-check ssp-map p1a p1a-vcd dict-rtl dict-boot smoke-p1a dl-path vdu terminal mrom-install tramp tramp-p1a uart-fifo integ-park mem-client integ-mux integ-core interval-timer itimer-z80 serial-ports psg universal-chain fp-duty cycle-golden engine-golden fw-rom fw-rom-check dazzler joystick fpp bitmap tms9918 tek4014 muxlink-phy hist filedl loader boot-hold vt220 indicators perf-count perf-words ssp-profile ssp-live ssp-ram
regmap:
	python3 $(ROOT)/tools/ssp_regmap.py

# R-45: generated outputs must match ssp/regs/ssp_regs.csv (drift fails)
regmap-check:
	python3 $(ROOT)/tools/ssp_regmap.py --check

sync:
	$(ROOT)/sim/check_sync.sh

# top-level wiring of the SSP seam in MrZ80.sv (invisible to every bench)
seam-check:
	python3 $(ROOT)/sim/check_seam.py

# the OSD menu: page and line lengths, and items the launchers can find
osd-check:
	python3 $(ROOT)/sim/check_osd.py

# R43: one SSP memory map -- MROM size and dictionary window agree across the
# RTL (ssp_top, MrZ80.sv), the firmware (.s equates, linker maps) and the
# build scripts
ssp-map:
	python3 $(ROOT)/sim/check_ssp_map.py

# Mecrisp SSP firmware (needs $MECRISP, see ssp/fw/Makefile)
fw:
	$(MAKE) -C $(ROOT)/ssp/fw all

# RV-side FW REPL smoke on qemu (D-28 companion; no RTL required)
smoke-qemu:
	$(ROOT)/sim/ssp/smoke_qemu.sh

# D-35 build-pipeline rehearsal on qemu: compiletoflash dictionary build,
# QMP pmemsave capture, kernel+dict merge, cold-boot residency proof
dict-qemu:
	$(ROOT)/sim/ssp/dictbuild_qemu.sh

# (The P0 bake-off stub-SoC lanes -- stub, stub-gracilis, smoke-stub,
# smoke-gracilis, dict-stub, dict-gracilis, bench-* -- were retired in R43:
# the p1a lane below runs the real ssp_top with the selected core.)

# ---- P1a "first light" (gracilis + bridge + uart + BFM, D-28 lane 1) -------
# Lint gate (R25/P1): -Wall over the whole Verilator lane; waivers are
# deliberate (phased-reg scaffold + vendor core + inert pins).
lint-ssp:
	cd $(ROOT) && verilator --lint-only -Wall \
	  -Wno-VARHIDDEN -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY \
	  -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
	  -Issp/rtl --top-module ssp_top \
	  ssp/rtl/ssp_top.v ssp/rtl/ssp_bridge.v ssp/rtl/ssp_hist.v ssp/rtl/fp_engine.v ssp/rtl/ssp_uart.v \
	  sim/ssp/ssp_sdp_ram.v Components/RISCV/femtorv32_gracilis_mrz80.v
	@echo lint-ssp: OK

p1a:
	cd $(ROOT) && verilator --cc --exe --build \
	  -CFLAGS "-std=c++17" \
	  -Issp/rtl \
	  --top-module ssp_p1a_top -o ssp_p1a \
	  sim/ssp/tb_p1a_main.cpp sim/ssp/p1a_sim_top.v sim/ssp/z80_bfm.v ssp/rtl/fp_capture.v \
	  ssp/rtl/ssp_top.v ssp/rtl/ssp_bridge.v ssp/rtl/ssp_hist.v ssp/rtl/fp_engine.v ssp/rtl/ssp_uart.v \
	  sim/ssp/ssp_sdp_ram.v Components/RISCV/femtorv32_gracilis_mrz80.v \
	  ssp/rtl/ssp_filedl.v \
	  -Mdir sim/ssp/obj_p1a

# a monitor image on a core with less SSP RAM than it was made for
ssp-ram:
	cd $(ROOT) && verilator --cc --exe --build \
	  -CFLAGS "-std=c++17" \
	  -Issp/rtl "-GRAM_BYTES=28'h0010000" \
	  --top-module ssp_p1a_top -o ssp_p1a_ram \
	  sim/ssp/tb_p1a_main.cpp sim/ssp/p1a_sim_top.v sim/ssp/z80_bfm.v ssp/rtl/fp_capture.v \
	  ssp/rtl/ssp_top.v ssp/rtl/ssp_bridge.v ssp/rtl/ssp_hist.v ssp/rtl/fp_engine.v ssp/rtl/ssp_uart.v \
	  sim/ssp/ssp_sdp_ram.v Components/RISCV/femtorv32_gracilis_mrz80.v \
	  ssp/rtl/ssp_filedl.v \
	  -Mdir sim/ssp/obj_p1a_ram
	python3 $(ROOT)/sim/ssp/ram_test.py

# trace-instrumented twin for problem triage (+VCD -> sim/ssp/p1a.vcd)
p1a-vcd:
	cd $(ROOT) && verilator --cc --exe --build --trace \
	  -CFLAGS "-std=c++17" \
	  -Issp/rtl \
	  --top-module ssp_p1a_top -o ssp_p1a_dbg \
	  sim/ssp/tb_p1a_main.cpp sim/ssp/p1a_sim_top.v sim/ssp/z80_bfm.v ssp/rtl/fp_capture.v \
	  ssp/rtl/ssp_top.v ssp/rtl/ssp_bridge.v ssp/rtl/ssp_hist.v ssp/rtl/fp_engine.v ssp/rtl/ssp_uart.v \
	  sim/ssp/ssp_sdp_ram.v Components/RISCV/femtorv32_gracilis_mrz80.v \
	  ssp/rtl/ssp_filedl.v \
	  -Mdir sim/ssp/obj_p1adbg

# "G aaaa" (D-02/D-39): reset vent + reset-vector JP injector.
#   tramp      : ssp_tramp.vhd vs the REAL T80s (GHDL, sim/tb_tramp.vhd)
#   tramp-p1a  : bridge <-> FW <-> BFM handshake from the Mecrisp REPL
tramp:
	$(ROOT)/sim/run_tramp.sh

tramp-p1a: p1a
	$(ROOT)/sim/ssp/p1a_tramp.sh

# R-41 / R50: breakpoints (ssp_bp) vs the real T80s and MMU, with the
# hit-to-BUSRQ latency margin swept (GHDL, ~1 min)
bp:
	$(ROOT)/sim/run_bp.sh

# D-48: the T80 direct register load (DIRSet/DIR) against the real T80s
regwrite:
	$(ROOT)/sim/run_regwrite.sh

# R50: front panel without a board -- fp_capture at production parameters, and
# behavioural board -> fp_capture -> ssp_top (bridge + fp_engine) -> Z80 BFM
# with the RV core in reset (Verilator --binary, ~1 min)
panel:
	$(ROOT)/sim/ssp/run_panel.sh

# R-40: every SSP park lands on an instruction boundary (GHDL, real T80s)
integ-park:
	$(ROOT)/sim/run_integ_park.sh

# M3 (R40): parked physical memory client unit bench (GHDL)
mem-client:
	$(ROOT)/sim/run_mem_client.sh

# R-42 (SDRAM/BRAM/MMU half): engine through the real CPM fabric (GHDL)
integ-core:
	$(ROOT)/sim/run_integ_core.sh

# The CPU speed setting on the whole machine: T-state and I/O strobe lengths, speed
# changes at random moments, 10 MHz where the SSP needs it (GHDL, ~1 min)
cpu-speed:
	$(ROOT)/sim/run_cpu_speed.sh

# The CPU speed port $D8: selection, real speed, precedence of the OSD (GHDL, ~20 s)
speed-port:
	$(ROOT)/sim/run_speed_port.sh

# The MMU's direct-access port at the three CPU speeds: bursts, read-after-write,
# pointer carries, from block RAM and from SDRAM (GHDL, ~1 min)
direct-port:
	$(ROOT)/sim/run_direct_port.sh

# The SDRAM cache: its storage alone against a reference memory (seconds), and on the
# whole machine with every byte the CPU reads checked, under random speed changes
# and writes by the SSP and OSD files (GHDL, ~1.5 min)
sdram-cache:
	$(ROOT)/sim/run_sdram_cache.sh

cache-sys:
	$(ROOT)/sim/run_cache_sys.sh

# IntervalTimer ($D0-$D3, REQUIREMENTS.md item 7): unit bench, then INT through the
# real fabric into a Z80 program in interrupt modes 0 and 1 (GHDL, ~1 min)
interval-timer:
	$(ROOT)/sim/run_interval_timer.sh

# Instruction-history buffer (ssp_hist: layout, newest-first reads, repeat counting,
# wrap, hold, clear, register ring); the event stream and registers it is fed with
# are proven on the real T80 by `make -C sim bp` (Verilator, seconds)
hist:
	$(ROOT)/sim/ssp/run_hist.sh

# SSP source files: the OSD download into SDRAM (Verilator --binary) and the
# Forth loader that reads it (qemu)
filedl:
	$(ROOT)/sim/ssp/run_filedl.sh

# Z-80 reset hold while the HPS loads a launcher's files
boot-hold:
	$(ROOT)/sim/run_boot_hold.sh

loader:
	python3 -B $(ROOT)/sim/ssp/loader_test.py

# The Z80 profiler (ssp/fw/apps/profile.fs): its instruction classes against the
# disassembler (qemu, seconds) and the whole of it on the SSP's RTL (needs `make p1a`)
ssp-profile:
	python3 -B $(ROOT)/ssp/fw/apps/profile_check.py
	python3 -B $(ROOT)/sim/ssp/profile_test.py

# The monitor beside a running Z80: entry without a park, hooks at the prompts, and the
# examples of doc/SSP_MANUAL.md (needs `make p1a`; a minute)
ssp-live:
	python3 -B $(ROOT)/sim/ssp/live_test.py

# MuxLink physical layer (doc/MUXLINK_DESIGN.md): UART at 1 and 2 Mbaud
# against a peer 2% fast and slow (Icarus Verilog, seconds)
muxlink-phy:
	$(ROOT)/sim/run_muxlink_phy.sh

# the title line's indicators: registers and light levels, from a Z80 program
indicators:
	$(ROOT)/sim/run_indicators.sh

# The performance counters (port $D9) and the cache lamps on the whole machine, against
# an independent model, with the SSP parking the Z80 all the time (GHDL, a few minutes)
perf-count:
	$(ROOT)/sim/run_perf_count.sh

# Their Forth words, in CamelFORTH and in the SSP's Mecrisp (seconds)
perf-words:
	$(MAKE) -C $(ROOT)/forth/blocks
	$(MAKE) -C $(ROOT)/ssp/fw qemu
	python3 $(ROOT)/forth/perf/check.py

itimer-z80:
	$(ROOT)/sim/run_itimer_z80.sh

# Both serial ports ($82/$83, $84/$85), their exchange, and the pins' routing (~10 s)
serial-ports:
	$(ROOT)/sim/run_serial_ports.sh

# PSG sound ($50/$51, $68/$60): MrZ80_PSG wrapper + vendored YM2149_PSG_system --
# ports, readback, stereo sequencer, silence from reset, tone pitch/panning (Verilator, ~25 s)
psg:
	$(ROOT)/sim/run_psg.sh

# Front-panel Universal_Capture_Chain: STRETCH_MASK must pick the intended bits (GHDL, seconds)
universal-chain:
	$(ROOT)/sim/run_universal_chain.sh

# Front-panel Strobe_Capture_Chain: edge capture, sticky-until-latch, minimum hold (GHDL, seconds)
strobe-chain:
	$(ROOT)/sim/run_strobe_chain.sh

# Front-panel duty-cycle display: FP_Duty_Sampler accuracy, snapshot/LED/incandescent
# lamp models, OSD lamp override (GHDL, ~1.5 min)
fp-duty:
	$(ROOT)/sim/run_fp_duty.sh

# R48: Cromemco Dazzler peripheral (Components/DAZZLER/dazzler.vhd): port
# regs, window snoop, cell map, RGBI decode, status bits (GHDL, seconds)
dazzler:
	$(ROOT)/sim/run_dazzler.sh

# The Cromemco D+7A joystick ports (Components/JOYSTICK/cromemco_d7a.vhd), and a Z-80 program
# that uses them and the floating point unit's ports on the whole machine (GHDL, seconds)
joystick:
	$(ROOT)/sim/run_joystick.sh

# The floating point unit (Components/FPP): against its model, against this computer's own
# arithmetic, and used by a Z-80 (Verilator, about a minute)
fpp:
	$(ROOT)/sim/run_fpp.sh

# The bitmap graphics page (Components/BITMAP/bitmap.vhd): registers, whole frames,
# and a Z-80 program that draws, on the whole machine (GHDL, about a minute)
bitmap:
	$(ROOT)/sim/run_bitmap.sh

# The TMS9918A (Components/VDP18/tms9918.vhd): whole pictures against a second renderer,
# and a Z-80 program on the whole machine (GHDL, about a minute)
tms9918:
	$(ROOT)/sim/run_tms9918.sh

# The 4014's picture in DDR3 (doc/TEK4014_DESIGN.md): Components/DDR3 behind the framework's own
# terminator, Components/TEK4014 against a model of the terminal in Python, and a Z-80 program
# that draws on it (GHDL and Verilator, about three minutes)
tek4014:
	$(ROOT)/sim/run_tek4014.sh

# R-42: z80_bus_mux + real T80s + engine model (GHDL)
integ-mux:
	$(ROOT)/sim/run_integ_mux.sh

# R-42: SSP engine waveform == real T80 waveform.  cycle-golden captures the
# T80's data cycles (GHDL) and checks the committed sim/ssp/golden_cycles.txt;
# engine-golden replays the same cycle types through the real bridge engine.
cycle-golden:
	$(ROOT)/sim/run_cycle_golden.sh

engine-golden: p1a
	$(ROOT)/sim/ssp/p1a_engine_golden.sh

# ssp_uart unit benches: RX FIFO (depth 8 and 128; D-41) and the relay to the Z80
uart-fifo:
	$(ROOT)/sim/ssp/run_uart_fifo.sh

# Compile the monitor on the RTL and require the image make -C ssp/fw image
# builds, byte for byte (more than 20 minutes).  dict-boot only boots that image.
dict-rtl: p1a
	$(ROOT)/sim/ssp/dictbuild.sh

dict-boot: p1a
	$(ROOT)/sim/ssp/dictbuild.sh boot

smoke-p1a: p1a
	$(ROOT)/sim/ssp/p1a_smoke.sh

# R44: SSP console on its own video terminal (OSD entry, routing, keyboard)
vdu: p1a
	$(ROOT)/sim/ssp/p1a_vdu.sh

# the VT220 terminal, Components/VT220 (doc/TERMINAL_DESIGN.md)
vt220:
	$(ROOT)/sim/run_vt220.sh

# R44: the video terminal itself + the SSP's instance (ssp_vdu) + the 6850
# master reset of both ACIA-style devices (GHDL, real terminal RTL)
terminal:
	$(ROOT)/sim/run_terminal.sh

# R43 (R-29): OSD ROM mount -- clear sweep, byte lanes, RV-only hold, monitor
# restart on the mounted image, guest never reset
dl-path: p1a
	$(ROOT)/sim/ssp/p1a_dlpath.sh

# Aliases of the ssp/fw targets.  fw-rom regenerates the monitor built into the
# core; recommit ssp/fw/forth_rom.mif when it changes.
fw-rom:
	$(MAKE) -C $(ROOT)/ssp/fw rom

mrom-install:
	$(MAKE) -C $(ROOT)/ssp/fw install

fw-rom-check:
	$(MAKE) -C $(ROOT)/ssp/fw rom-check
