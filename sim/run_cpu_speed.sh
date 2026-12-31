#!/bin/bash
# run_cpu_speed.sh - the CPU speed setting on the whole machine, under GHDL
# (sim/tb_cpu_speed.vhd, sim/cpu_speed.asm).  Exits non-zero on any failure.
# Usage: sim/run_cpu_speed.sh [workdir]
#   CORE=<file>  take MicrocomputerZ80CPM from there (mutation testing)
set -euo pipefail

cd "$(dirname "$0")/.."
sim/check_sync.sh > /dev/null
WORKDIR="${1:-/tmp/sim_cpu_speed_build}"
CORE="${CORE:-sim/MicrocomputerZ80CPM_sim.vhd}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

tools/z80asm.sh -o "$WORKDIR/cpu_speed" sim/cpu_speed.asm > "$WORKDIR/asm.log" 2>&1 \
    || { cat "$WORKDIR/asm.log"; exit 1; }
for f in sim/sim_compat_pkg.vhd \
         Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd Components/Z80/T80_Reg.vhd \
         Components/Z80/T80_MCode.vhd Components/Z80/T80.vhd Components/Z80/T80s.vhd \
         Components/MMU/MMU.vhd Components/CACHE/sdram_cache.vhd sim/behav_ram_rom.vhd sim/behav_vt_core.vhd \
         Components/VT220/vt_acia.vhd sim/bufferedUART_sim.vhd sim/sd_controller_sim.vhd \
         Components/SDCARD/hps_blockdev.vhd Components/RTC/ds12887.vhd \
         Components/FRONTPANEL/Transparent_Capture_Chain.vhd \
         Components/FRONTPANEL/Strobe_Capture_Chain.vhd \
         Components/FRONTPANEL/Universal_Capture_Chain.vhd \
         Components/FRONTPANEL/FP_RAM_Store.vhd Components/FRONTPANEL/FP_Duty_Sampler.vhd \
         Components/FRONTPANEL/FrontPanel_Subsystem.vhd \
         Components/TIMER/BenchTimer.vhd Components/TIMER/PerfCounters.vhd Components/TIMER/IntervalTimer.vhd \
         ssp/rtl/z80_bus_mux.vhd ssp/rtl/ssp_tramp.vhd ssp/rtl/ssp_bp.vhd \
         ssp/rtl/ssp_mem_client.vhd Components/DAZZLER/dazzler.vhd Components/JOYSTICK/cromemco_d7a.vhd sim/fpu_port_stub.vhd Components/FPP/fpp_io.vhd Components/BITMAP/bitmap.vhd Components/VDP18/vdp18_pack-p.vhd Components/VDP18/vdp18_ctrl.vhd Components/VDP18/vdp18_addr_mux.vhd Components/VDP18/vdp18_pattern.vhd Components/VDP18/vdp18_sprite.vhd Components/VDP18/tms9918.vhd sim/MrZ80_PSG_stub.vhd \
         "$CORE" sim/sdram_cdc_fake.vhd sim/tb_cpu_speed.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" -gBIN="$WORKDIR/cpu_speed.bin" tb_cpu_speed
for part in 1 2 3; do
    ghdl -r "${GHDL_FLAGS[@]}" tb_cpu_speed -gPART=$part -gBIN="$WORKDIR/cpu_speed.bin" --assert-level=failure \
        --ieee-asserts=disable --stop-time=60ms > "$WORKDIR/run$part.log" 2>&1 &
done
wait || true
grep -hv 'metavalue detected' "$WORKDIR"/run[123].log
[ "$(cat "$WORKDIR"/run[123].log | grep -c 'checks passed')" = 3 ]
