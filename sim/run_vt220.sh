#!/bin/bash
# run_vt220.sh - the video terminal of Components/VT220 under GHDL.
#   fonts     vt_font_pkg.vhd is what tools/vt_font.py generates
#   raster    sync and blanking positions of vt_timing
#   bell      length, pitch and saturation of the tone
#   terminfo  terminfo/mrz80.ti compiles, and its keys are what the core sends
#   core      scripted and random byte streams through vt_core, checked against
#             sim/vt220/vtmodel.py and the expectations in sim/vt220/test_core.py
#   pictures  frames drawn by vt_render and vt_display, compared pixel by pixel
# The registers and the keyboard are tested by run_terminal.sh.
# Usage: sim/run_vt220.sh [workdir] [random streams]
# Runs up to 5 simulations at once.  Exits non-zero on any failure; the frames
# are left in the work directory as picture_*.png.
set -euo pipefail

cd "$(dirname "$0")/.."
WORKDIR="${1:-/tmp/sim_vt220_build}"
mkdir -p "$WORKDIR"
WORKDIR="$(cd "$WORKDIR" && pwd)"
SEEDS="${2:-60}"
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

tools/vt_font.py --check
V=Components/VT220
ghdl -a "${GHDL_FLAGS[@]}" $V/vt_font_pkg.vhd $V/vt_timing.vhd $V/vt_core.vhd $V/vt_render.vhd $V/vt_bell.vhd \
    $V/vt_title.vhd $V/vt_lamps.vhd ssp/rtl/ssp_vdu.vhd $V/vt_display.vhd \
    sim/tb_vt_timing.vhd sim/vt220/tb_vt_core.vhd sim/vt220/tb_vt_picture.vhd \
    sim/vt220/tb_vt_bell.vhd sim/vt220/tb_vt_display.vhd

fail=0
ghdl -r "${GHDL_FLAGS[@]}" tb_vt_timing --assert-level=failure &
timing=$!
ghdl -r "${GHDL_FLAGS[@]}" tb_vt_bell --assert-level=failure &
bell=$!
python3 sim/vt220/test_picture.py "$WORKDIR" || fail=1
wait $timing || fail=1
wait $bell || fail=1
python3 sim/vt220/test_core.py "$WORKDIR" --seeds "$SEEDS" || fail=1
python3 sim/vt220/test_terminfo.py "$WORKDIR" || fail=1
if [ $fail = 0 ]; then echo "run_vt220: OK"; else echo "run_vt220: FAILED"; exit 1; fi
