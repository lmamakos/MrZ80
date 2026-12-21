#!/bin/bash
# run_fcode.sh - compile and run the tb_fcode testbench with GHDL.
#
# Self-checking test of the custom code-field instructions F_ENTER (ED 93 00)
# and F_DOVAR (ED 94 00) on a bare T80s core.  See sim/tb_fcode.vhd and
# sim/tb_fcode.asm.  Exits non-zero on any failure.
#
# Usage: sim/run_fcode.sh [workdir]     (run from anywhere)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_fcode_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

cp sim/tb_fcode.asm "$WORKDIR/"
( cd "$WORKDIR" &&
  "$PROJECT_ROOT/tools/um80.sh" tb_fcode.asm -o tb_fcode.rel -l tb_fcode.prn >/dev/null &&
  "$PROJECT_ROOT/tools/ul80.sh" -p 0 -x -o tb_fcode.hex tb_fcode.rel >/dev/null &&
  objcopy -I ihex -O binary tb_fcode.hex tb_fcode.bin )

GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

FILES=(
    Components/Z80/T80_Pack.vhd
    Components/Z80/T80_ALU.vhd
    Components/Z80/T80_Reg.vhd
    Components/Z80/T80_MCode.vhd
    Components/Z80/T80.vhd
    Components/Z80/T80s.vhd
    sim/tb_fcode.vhd
)

for f in "${FILES[@]}"; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_fcode
RUN=(ghdl -r "${GHDL_FLAGS[@]}" tb_fcode --assert-level=failure --ieee-asserts=disable-at-0
     -gBIN="$WORKDIR/tb_fcode.bin")
echo "== no wait states =="
"${RUN[@]}"
for w in 2 3 5; do
    echo "== random wait states (WAITS=$w) =="
    "${RUN[@]}" -gWAITS=$w
done
