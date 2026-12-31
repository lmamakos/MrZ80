#!/bin/bash
# run_bitmap.sh - the bitmap graphics page (Components/BITMAP/bitmap.vhd).
#   tb_bitmap      registers, and every pixel of 8 frames: both sizes, first rows on
#                  both sides of the 16 KB boundaries, changes while a frame is drawn
#   tb_bitmap_sys  a Z-80 program (sim/tb_bitmap.asm) draws in the real
#                  MicrocomputerZ80CPM fabric, and the picture is compared
# Runs 5 simulations at once.  Exits non-zero on any failure.
# Usage: sim/run_bitmap.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

"$SCRIPT_DIR/check_sync.sh" > /dev/null

WORKDIR="${1:-/tmp/sim_bitmap_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

tools/z80asm.sh -o "$WORKDIR/bitmap" sim/tb_bitmap.asm > "$WORKDIR/asm.log" 2>&1 \
    || { cat "$WORKDIR/asm.log"; exit 1; }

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
         Components/VT220/vt_timing.vhd sim/tb_bitmap.vhd sim/tb_bitmap_sys.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done

RUN=(--assert-level=error --ieee-asserts=disable --stop-time=60ms)
n=0
for g in "0 0 1 203" "1 50 0 153" "0 203 0 50" "1 0 1 153"; do
    set -- $g
    n=$((n + 1))
    ghdl -r "${GHDL_FLAGS[@]}" tb_bitmap -gSIZE=$1 -gFIRST=$2 -gSIZE2=$3 -gFIRST2=$4 "${RUN[@]}" \
        > "$WORKDIR/frames$n.log" 2>&1 &
done
ghdl -r "${GHDL_FLAGS[@]}" tb_bitmap_sys -gBIN="$WORKDIR/bitmap.bin" "${RUN[@]}" > "$WORKDIR/sys.log" 2>&1 &
wait
fail=0
for l in frames1 frames2 frames3 frames4 sys; do
    grep -hoE '(PASS|FAIL).*' "$WORKDIR/$l.log" | sed "s/^/$l: /" || true
    grep -q 'PASS: ' "$WORKDIR/$l.log" || { echo "$l: no PASS"; tail -5 "$WORKDIR/$l.log"; fail=1; }
done
exit $fail
