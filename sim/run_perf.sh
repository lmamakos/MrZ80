#!/bin/bash
# run_perf.sh - assemble sim/sdram_perf.asm, then compile and run the
# tb_sdram_perf testbench with GHDL, once per payload. sdram_perf.asm
# reports the wait T-states SDRAM
# accesses cost (histogram per cycle type) and the total run time in
# T-states and checks its checksum; sdram_stress.asm checks SDRAM
# correctness in awkward access orderings (RESULT = error count, 0). See sim/tb_sdram_perf.vhd.
# Usage: sim/run_perf.sh [workdir] [generic overrides, e.g. -gCLK_RAM_KHZ=112000,
#        or -gSPEED=2 for a 25 MHz CPU]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

"$SCRIPT_DIR/check_sync.sh" > /dev/null

WORKDIR="${1:-/tmp/sim_perf_build}"
shift || true
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

for p in sdram_perf sdram_stress sim_unused_io sim_blockdev_io; do
    "$PROJECT_ROOT/tools/z80asm.sh" -o "$WORKDIR/$p" "sim/$p.asm" > /dev/null
    cp "$WORKDIR/$p.bin" "sim/$p.bin"
done
# the hardware soak test, in its GHDL variant (see its SIMULATION note)
"$PROJECT_ROOT/tools/z80asm.sh" -D SIM -o "$WORKDIR/sdramstress_sim" testing/sdramstress.asm > /dev/null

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
    sim/sdram_cdc_fake.vhd sim/sdram_checker.vhd
    sim/tb_sdram_perf.vhd
)

for f in "${FILES[@]}"; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_sdram_perf
echo "---- sdram_perf.asm (timing) ----"
ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf "$@" --ieee-asserts=disable --stop-time=25ms 2>&1 \
    | sed -n 's/.*(report \(note\|warning\|error\)): //p' | tee -a "$WORKDIR/results.log"
echo "---- sdram_stress.asm (correctness, RESULT = error count) ----"
ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN=sim/sdram_stress.bin -gEXPECT_SUM=0 "$@" \
    --ieee-asserts=disable --stop-time=25ms 2>&1 \
    | sed -n 's/.*(report \(note\|warning\|error\)): //p' | tee -a "$WORKDIR/results.log"
echo "---- testing/sdramstress.asm -D SIM (1 pass, RESULT = error count) ----"
ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN="$WORKDIR/sdramstress_sim.bin" -gEXPECT_SUM=0 "$@" \
    --ieee-asserts=disable --stop-time=110ms 2>&1 \
    | sed -n 's/.*(report \(note\|warning\|error\)): //p' | tee -a "$WORKDIR/results.log"
echo "---- sim_unused_io.asm (unclaimed I/O ports read 0FFh, RESULT = error count) ----"
ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN=sim/sim_unused_io.bin -gEXPECT_SUM=0 "$@" \
    --ieee-asserts=disable --stop-time=25ms 2>&1 \
    | sed -n 's/.*(report \(note\|warning\|error\)): //p' | tee -a "$WORKDIR/results.log"
echo "---- sim_blockdev_io.asm (HPS block device ports 90-97 via the top level, RESULT = error count) ----"
ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN=sim/sim_blockdev_io.bin -gEXPECT_SUM=0 "$@" \
    --ieee-asserts=disable --stop-time=25ms 2>&1 \
    | sed -n 's/.*(report \(note\|warning\|error\)): //p' | tee -a "$WORKDIR/results.log"

# Every payload reports "checksum .. OK" or "checksum .. WRONG"; fail the lane
# on any WRONG (it used to print the result and still exit 0).
if grep -q 'WRONG' "$WORKDIR/results.log"; then
    echo "run_perf.sh: FAIL - a checksum is WRONG (see above)" >&2
    exit 1
fi
echo "run_perf.sh: all checksums OK"
