#!/bin/bash
# run_vt220.sh - the video terminal of Components/VT220 under GHDL.
#   raster: sync and blanking positions of vt_timing, and the test pattern
#   fonts:  vt_font_pkg.vhd is what tools/vt_font.py generates
# Pictures and work files go to the work directory (first argument).
# Exits non-zero on any failure.
set -euo pipefail

cd "$(dirname "$0")/.."
WORKDIR="${1:-/tmp/sim_vt220_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

tools/vt_font.py --check

for f in Components/VT220/vt_font_pkg.vhd Components/VT220/vt_timing.vhd Components/VT220/vt_testpattern.vhd \
         sim/tb_vt_timing.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" -o "$WORKDIR/tb_vt_timing" tb_vt_timing 2>/dev/null \
    || ghdl -e "${GHDL_FLAGS[@]}" tb_vt_timing
ghdl -r "${GHDL_FLAGS[@]}" tb_vt_timing -gPPM="$WORKDIR/vt_testpattern.ppm" \
    --assert-level=failure
