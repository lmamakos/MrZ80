#!/bin/bash
# run_terminal.sh - the video terminal as the Z-80 and the keyboard see it (6850
# registers, buffers, keys), the SSP monitor's ssp_vdu, and the serial ACIA with
# its serial line, under GHDL (sim/tb_terminal.vhd).  Exits non-zero on any failure.
# Usage: sim/run_terminal.sh [workdir]
#   VT=<dir>  take the terminal's sources from there (mutation testing)
set -euo pipefail

cd "$(dirname "$0")/.."
WORKDIR="${1:-/tmp/sim_terminal_build}"
VT="${VT:-Components/VT220}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

for f in sim/sim_compat_pkg.vhd sim/bufferedUART_sim.vhd "$VT/vt_font_pkg.vhd" "$VT/vt_core.vhd" "$VT/vt_acia.vhd" \
         "$VT/vt_keys.vhd" ssp/rtl/ssp_vdu.vhd sim/tb_terminal.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -r "${GHDL_FLAGS[@]}" tb_terminal --assert-level=failure --ieee-asserts=disable --stop-time=60ms \
    | tee "$WORKDIR/run.log"
grep -q 'checks passed' "$WORKDIR/run.log"
