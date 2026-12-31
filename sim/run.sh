#!/bin/bash
# run.sh - compile and run the tb_inir_race testbench with GHDL.
#
# Must be run with the project root as the working directory (the
# testbench's preload process opens "sim/sim_inir_race.bin" as a relative
# path). See sim/sim_compat_pkg.vhd for why sim/*_sim.vhd copies exist,
# and sim/tb_inir_race.vhd for the overall testbench architecture.
# SPEED=1 or 2 in the environment: at 16.7 or 25 MHz instead of 10.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

"$SCRIPT_DIR/check_sync.sh"

WORKDIR="${1:-/tmp/sim_inir_race_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

# Re-assemble the test payload in case sim_inir_race.asm changed.
"$PROJECT_ROOT/tools/z80asm.sh" -o "$WORKDIR/sim_inir_race" sim/sim_inir_race.asm
cp "$WORKDIR/sim_inir_race.bin" sim/sim_inir_race.bin

GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

FILES=(
    sim/sim_compat_pkg.vhd
    Components/Z80/T80_Pack.vhd
    Components/Z80/T80_ALU.vhd
    Components/Z80/T80_Reg.vhd
    Components/Z80/T80_MCode.vhd
    Components/Z80/T80.vhd
    Components/Z80/T80s.vhd
    Components/MMU/MMU.vhd Components/CACHE/sdram_cache.vhd
    sim/behav_ram_rom.vhd
    sim/behav_vt_core.vhd
    Components/VT220/vt_acia.vhd
    sim/bufferedUART_sim.vhd
    sim/sd_controller_sim.vhd
    Components/SDCARD/hps_blockdev.vhd
    Components/RTC/ds12887.vhd
    Components/FRONTPANEL/Transparent_Capture_Chain.vhd
    Components/FRONTPANEL/Strobe_Capture_Chain.vhd
    Components/FRONTPANEL/Universal_Capture_Chain.vhd
    Components/FRONTPANEL/FP_RAM_Store.vhd
    Components/FRONTPANEL/FP_Duty_Sampler.vhd
    Components/FRONTPANEL/FrontPanel_Subsystem.vhd
    Components/TIMER/BenchTimer.vhd Components/TIMER/PerfCounters.vhd
    Components/TIMER/IntervalTimer.vhd
    ssp/rtl/z80_bus_mux.vhd
    ssp/rtl/ssp_tramp.vhd ssp/rtl/ssp_bp.vhd ssp/rtl/ssp_mem_client.vhd Components/DAZZLER/dazzler.vhd Components/JOYSTICK/cromemco_d7a.vhd sim/fpu_port_stub.vhd Components/FPP/fpp_io.vhd Components/BITMAP/bitmap.vhd Components/VDP18/vdp18_pack-p.vhd Components/VDP18/vdp18_ctrl.vhd Components/VDP18/vdp18_addr_mux.vhd Components/VDP18/vdp18_pattern.vhd Components/VDP18/vdp18_sprite.vhd Components/VDP18/tms9918.vhd
    sim/MrZ80_PSG_stub.vhd
    sim/MicrocomputerZ80CPM_sim.vhd
    sim/sdram_cdc_fake.vhd
    sim/tb_inir_race.vhd
)

for f in "${FILES[@]}"; do
    echo "-- analyzing $f"
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done

echo "-- elaborating tb_inir_race"
ghdl -e "${GHDL_FLAGS[@]}" tb_inir_race

echo "-- running tb_inir_race"
ghdl -r "${GHDL_FLAGS[@]}" tb_inir_race -gSPEED="${SPEED:-0}" --stop-time=25ms
