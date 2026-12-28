#!/bin/bash
# run_custint.sh - compile and run the tb_custint testbench with GHDL.
#
# The custom Forth instructions (HARDWARE.md, "Custom CPU instructions") on a bare
# T80s core while interrupts arrive at every point in them, in IM 1 and IM 2.  See
# sim/tb_custint.vhd and sim/tb_custint.asm.  Four runs at once; non-zero on any failure.
#
# Usage: sim/run_custint.sh [workdir]     (run from anywhere)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_custint_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

cp sim/tb_custint.asm "$WORKDIR/"
( cd "$WORKDIR" &&
  "$PROJECT_ROOT/tools/um80.sh" tb_custint.asm -o tb_custint.rel -l tb_custint.prn >/dev/null &&
  "$PROJECT_ROOT/tools/ul80.sh" -p 0 -x -o tb_custint.hex tb_custint.rel >/dev/null &&
  objcopy -I ihex -O binary tb_custint.hex tb_custint.bin )

GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

FILES=(
    Components/Z80/T80_Pack.vhd
    Components/Z80/T80_ALU.vhd
    Components/Z80/T80_Reg.vhd
    Components/Z80/T80_MCode.vhd
    Components/Z80/T80.vhd
    Components/Z80/T80s.vhd
    sim/tb_custint.vhd
)

for f in "${FILES[@]}"; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_custint
RUN=(ghdl -r "${GHDL_FLAGS[@]}" tb_custint --assert-level=failure --ieee-asserts=disable-at-0
     -gBIN="$WORKDIR/tb_custint.bin")
pids=()
"${RUN[@]}" -gINTS=false > "$WORKDIR/none.log" 2>&1 & pids+=($!)
for w in 0 2 5; do
    "${RUN[@]}" -gWAITS=$w > "$WORKDIR/w$w.log" 2>&1 & pids+=($!)
done
fail=0
for p in "${pids[@]}"; do wait "$p" || fail=1; done
for l in none w0 w2 w5; do echo "== $l =="; sed 's/.*note): //' "$WORKDIR/$l.log"; done
[ $fail = 0 ] && echo "run_custint: PASS" || { echo "run_custint: FAIL"; exit 1; }
