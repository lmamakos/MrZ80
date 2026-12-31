#!/bin/bash
# run_serial_ports.sh - the serial ports at $82/$83 and $84/$85: the exchange of their
# chip selects, their CTS, RTS and interrupts, in the real MicrocomputerZ80CPM fabric
# (sim/tb_serial_ports.vhd + .asm), and the routing of the pins in MrZ80.sv
# (rtl/serial_route.v, sim/tb_serial_route.v).  Exits non-zero on any failure.
# Usage: sim/run_serial_ports.sh [workdir]
#   CORE=<file>  take the core from there (mutation testing)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

"$SCRIPT_DIR/check_sync.sh" > /dev/null

WORKDIR="${1:-/tmp/sim_serial_ports_build}"
CORE="${CORE:-sim/MicrocomputerZ80CPM_sim.vhd}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

iverilog -g2012 -Wall -Wno-timescale -o "$WORKDIR/route" sim/tb_serial_route.v rtl/serial_route.v
"$WORKDIR/route" | tee "$WORKDIR/route.log"
grep -q 'tb_serial_route: PASS' "$WORKDIR/route.log"

tools/z80asm.sh -o "$WORKDIR/serial_ports" sim/tb_serial_ports.asm > "$WORKDIR/asm.log" 2>&1 \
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
         "$CORE" sim/sdram_cdc_fake.vhd \
         sim/tb_serial_ports.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" -gBIN="$WORKDIR/serial_ports.bin" tb_serial_ports
ghdl -r "${GHDL_FLAGS[@]}" tb_serial_ports -gBIN="$WORKDIR/serial_ports.bin" \
    --assert-level=error --ieee-asserts=disable --stop-time=40ms 2>&1 \
    | tee "$WORKDIR/run.log" | grep -E 'PASS|FAIL' || true
grep -q 'PASS: tb_serial_ports' "$WORKDIR/run.log"
