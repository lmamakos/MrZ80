#!/bin/bash
# run_tms9918.sh - the TMS9918A (Components/VDP18/tms9918.vhd).
#   tb_tms9918      scenes with random memory: every mode, sprites of every kind.  The
#                   memory is written and read at the speed of OTIR while the frame is
#                   drawn, and the whole picture is compared with the one of
#                   sim/tms9918_check.py.  One more run ("ports") writes and reads all of
#                   the memory, twice as fast, and checks the interrupt
#   tb_tms9918_sys  a Z-80 program (sim/tb_tms9918.asm) in the real MicrocomputerZ80CPM
#                   fabric: ports, memory shared with the bitmap page, interrupt
# Runs 6 simulations at once.  Exits non-zero on any failure.
# Usage: sim/run_tms9918.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

"$SCRIPT_DIR/check_sync.sh" > /dev/null

WORKDIR="${1:-/tmp/sim_tms9918_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
scenes=$(python3 sim/tms9918_check.py make "$WORKDIR")

tools/z80asm.sh -o "$WORKDIR/tms9918" sim/tb_tms9918.asm > "$WORKDIR/asm.log" 2>&1 \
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
         ssp/rtl/z80_bus_mux.vhd ssp/rtl/ssp_tramp.vhd ssp/rtl/ssp_bp.vhd ssp/rtl/ssp_mem_client.vhd Components/DAZZLER/dazzler.vhd Components/JOYSTICK/cromemco_d7a.vhd sim/fpu_port_stub.vhd Components/FPP/fpp_io.vhd Components/BITMAP/bitmap.vhd \
         Components/VDP18/vdp18_pack-p.vhd Components/VDP18/vdp18_ctrl.vhd Components/VDP18/vdp18_addr_mux.vhd Components/VDP18/vdp18_pattern.vhd Components/VDP18/vdp18_sprite.vhd Components/VDP18/tms9918.vhd \
         sim/MrZ80_PSG_stub.vhd \
         sim/MicrocomputerZ80CPM_sim.vhd sim/sdram_cdc_fake.vhd \
         Components/VT220/vt_timing.vhd sim/tb_tms9918.vhd sim/tb_tms9918_sys.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done

RUN=(--assert-level=error --ieee-asserts=disable --stop-time=150ms)
{
    echo "tb_tms9918_sys -gBIN=$WORKDIR/tms9918.bin sys"
    echo "tb_tms9918 -gSCENE=$WORKDIR/g1_16.scene -gOUTF=$WORKDIR/ports.rgb -gPORTS=true -gGAP=20 ports"
    for s in $scenes; do echo "tb_tms9918 -gSCENE=$WORKDIR/$s.scene -gOUTF=$WORKDIR/$s.rgb $s"; done
} | xargs -P 6 -L 1 sh -c 'for l; do :; done; n=$#; a=""; i=1
    for x; do [ $i -lt $n ] && a="$a $x"; i=$((i + 1)); done
    ghdl -r '"${GHDL_FLAGS[*]}"' $a '"${RUN[*]}"' > '"$WORKDIR"'/$l.log 2>&1 || true' sh

fail=0
for l in sys ports; do
    grep -hoE '(PASS|FAIL).*' "$WORKDIR/$l.log" | sed "s/^/$l: /" || true
    grep -q 'PASS: ' "$WORKDIR/$l.log" || { echo "$l: no PASS"; tail -5 "$WORKDIR/$l.log"; fail=1; }
done
python3 sim/tms9918_check.py check "$WORKDIR" || fail=1
exit $fail
