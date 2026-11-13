#!/bin/bash
# run_strobe_chain.sh - unit bench for Components/FRONTPANEL/
# Strobe_Capture_Chain.vhd (sim/tb_strobe_chain.vhd, GHDL): rising-edge
# strobe capture: sticky until latched, held >= HOLD_CYCLES, mask selects bits.
# Exits non-zero on any failure.  Usage: sim/run_strobe_chain.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

WORKDIR="${1:-/tmp/sim_strobe_chain_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

for f in Components/FRONTPANEL/Strobe_Capture_Chain.vhd sim/tb_strobe_chain.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_strobe_chain
ghdl -r "${GHDL_FLAGS[@]}" tb_strobe_chain --assert-level=error 2>&1 \
    | tee "$WORKDIR/run.log" | grep -E 'FAIL|PASS|checks' || true
grep -q 'PASS: tb_strobe_chain' "$WORKDIR/run.log"
