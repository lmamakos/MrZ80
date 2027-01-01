#!/bin/bash
# run_vt220.sh - the video terminal of Components/VT220 under GHDL and Verilator.
#   fonts     vt_font_pkg.vhd is what tools/vt_font.py generates
#   raster    sync and blanking positions of vt_timing
#   bell      length, pitch and saturation of the tone
#   terminfo  terminfo/mrz80.ti compiles, and its keys are what the core sends
#   core      scripted and random byte streams through vt_core, checked against
#             sim/vt220/vtmodel.py and the expectations in sim/vt220/test_core.py: all of them
#             under Verilator with the real DDR3 port and memories of several speeds
#             (tb_text), and some under GHDL with a model of the port (tb_vt_core)
#   pictures  frames drawn by vt_render and vt_display, compared pixel by pixel
# The registers and the keyboard are tested by run_terminal.sh.
# Usage: [JOBS=6] sim/run_vt220.sh [workdir] [random streams]
# Runs up to JOBS simulations at once.  Exits non-zero on any failure; the frames
# are left in the work directory as picture_*.png.
set -euo pipefail

cd "$(dirname "$0")/.."
WORKDIR="${1:-/tmp/sim_vt220_build}"
mkdir -p "$WORKDIR"
WORKDIR="$(cd "$WORKDIR" && pwd)"
SEEDS="${2:-60}"
JOBS="${JOBS:-6}"
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

tools/vt_font.py --check
V=Components/VT220
ghdl -a "${GHDL_FLAGS[@]}" $V/vt_font_pkg.vhd $V/vt_timing.vhd $V/vt_text.vhd $V/vt_core.vhd $V/vt_render.vhd $V/vt_bell.vhd \
    $V/vt_title.vhd $V/vt_lamps.vhd ssp/rtl/ssp_vdu.vhd $V/vt_display.vhd \
    sim/tb_vt_timing.vhd sim/vt220/ddr3_client.vhd sim/vt220/tb_vt_core.vhd sim/vt220/tb_vt_picture.vhd \
    sim/vt220/tb_vt_bell.vhd sim/vt220/tb_vt_display.vhd

# tb_text: GHDL turns the VHDL into Verilog.  buf, byte, cell, final and inside are signals in the
# terminal, and keywords in (System)Verilog.  PROCASSWIRE: f2sdram_safe_terminator.sv is for Quartus.
ROOT="$PWD"
rm -rf "$WORKDIR/text"; mkdir "$WORKDIR/text"
(
    cd "$WORKDIR/text"
    for f in DDR3/ddr3_port VT220/vt_font_pkg VT220/vt_text VT220/vt_core VT220/vt_title; do
        ghdl -a --std=08 -fsynopsys "$ROOT/Components/$f.vhd"
    done
    synth() {                               # unit generics...
        ghdl --synth --std=08 -fsynopsys --out=verilog "${@:2}" "$1" > "$1.v" 2> "$1.log" || { tail "$1.log"; exit 1; }
        sed -i -E 's/\b(buf|byte|cell|final|inside)\b/\1_s/g' "$1.v"
    }
    synth vt_core
    synth vt_title
    synth ddr3_port -gREADERS=1 -gWRITERS=1 -gSETTLE=2000 -gTIMEOUT=40000
    verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-PROCASSWIRE --max-num-width 200000 \
        --top tb_text --Mdir obj -CFLAGS "-O2 -I$ROOT/sim/tek4014" vt_core.v vt_title.v ddr3_port.v \
        "$ROOT/sys/f2sdram_safe_terminator.sv" "$ROOT/sim/vt220/tb_text.sv" "$ROOT/sim/vt220/tb_text.cpp" \
        > build.log 2>&1 || { tail -30 build.log; exit 1; }
)

fail=0
ghdl -r "${GHDL_FLAGS[@]}" tb_vt_timing --assert-level=failure &
timing=$!
ghdl -r "${GHDL_FLAGS[@]}" tb_vt_bell --assert-level=failure &
bell=$!
wait $timing || fail=1
wait $bell || fail=1
python3 sim/vt220/test_picture.py "$WORKDIR" --jobs "$JOBS" || fail=1
python3 sim/vt220/test_core.py "$WORKDIR" --seeds "$SEEDS" --jobs "$JOBS" || fail=1
python3 sim/vt220/test_terminfo.py "$WORKDIR" || fail=1
if [ $fail = 0 ]; then echo "run_vt220: OK"; else echo "run_vt220: FAILED"; exit 1; fi
