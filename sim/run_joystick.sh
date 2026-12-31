#!/bin/bash
# run_joystick.sh - the Cromemco D+7A with JS-1 joysticks, Components/JOYSTICK/cromemco_d7a.vhd
# (GHDL).  tb_cromemco_d7a: the buttons, every position of all four axes, the D-pad.
# tb_game_ports: a Z-80 program on the whole computer that reads these ports, and the ports of
# the floating point unit next to them in the decoder, at all three CPU speeds.
# Exits non-zero on any failure.
# Usage: sim/run_joystick.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

WORKDIR="${1:-/tmp/sim_joystick_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

for f in Components/JOYSTICK/cromemco_d7a.vhd sim/tb_cromemco_d7a.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_cromemco_d7a
ghdl -r "${GHDL_FLAGS[@]}" tb_cromemco_d7a --assert-level=error --stop-time=10ms 2>&1 \
    | tee "$WORKDIR/run.log" | grep -E 'FAIL|PASS|error' || true
grep -q 'PASS: tb_cromemco_d7a' "$WORKDIR/run.log"

"$SCRIPT_DIR/check_sync.sh" > /dev/null
tools/z80asm.sh -o "$WORKDIR/game_ports" sim/tb_game_ports.asm > "$WORKDIR/asm.log" 2>&1 \
    || { cat "$WORKDIR/asm.log"; exit 1; }
WORKDIR="$WORKDIR/system"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
for f in sim/sim_compat_pkg.vhd \
         Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd \
         Components/Z80/T80_Reg.vhd Components/Z80/T80_MCode.vhd \
         Components/Z80/T80.vhd Components/Z80/T80s.vhd \
         Components/MMU/MMU.vhd Components/CACHE/sdram_cache.vhd \
         sim/behav_ram_rom.vhd sim/behav_vt_core.vhd Components/VT220/vt_acia.vhd \
         sim/bufferedUART_sim.vhd sim/sd_controller_sim.vhd \
         Components/SDCARD/hps_blockdev.vhd Components/RTC/ds12887.vhd \
         Components/FRONTPANEL/Transparent_Capture_Chain.vhd \
         Components/FRONTPANEL/Strobe_Capture_Chain.vhd \
         Components/FRONTPANEL/Universal_Capture_Chain.vhd \
         Components/FRONTPANEL/FP_RAM_Store.vhd \
         Components/FRONTPANEL/FP_Duty_Sampler.vhd \
         Components/FRONTPANEL/FrontPanel_Subsystem.vhd \
         Components/TIMER/BenchTimer.vhd Components/TIMER/PerfCounters.vhd Components/TIMER/IntervalTimer.vhd \
         ssp/rtl/z80_bus_mux.vhd ssp/rtl/ssp_tramp.vhd ssp/rtl/ssp_bp.vhd ssp/rtl/ssp_mem_client.vhd Components/DAZZLER/dazzler.vhd Components/JOYSTICK/cromemco_d7a.vhd sim/fpu_port_stub.vhd Components/FPP/fpp_io.vhd Components/BITMAP/bitmap.vhd Components/VDP18/vdp18_pack-p.vhd Components/VDP18/vdp18_ctrl.vhd Components/VDP18/vdp18_addr_mux.vhd Components/VDP18/vdp18_pattern.vhd Components/VDP18/vdp18_sprite.vhd Components/VDP18/tms9918.vhd \
         sim/MrZ80_PSG_stub.vhd \
         sim/MicrocomputerZ80CPM_sim.vhd sim/sdram_cdc_fake.vhd \
         sim/tb_game_ports.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -r "${GHDL_FLAGS[@]}" tb_game_ports -gBIN="$WORKDIR/../game_ports.bin" \
    --assert-level=error --ieee-asserts=disable --stop-time=40ms 2>&1 \
    | tee "$WORKDIR/run.log" | grep -E 'PASS|FAIL' || true
grep -q 'PASS: tb_game_ports' "$WORKDIR/run.log"
