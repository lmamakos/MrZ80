#!/bin/bash
# run_bp.sh - R-41: breakpoints (ssp/rtl/ssp_bp.vhd, D-25/D-42, R50) against the
# real T80s and the real MMU, with ssp_tramp ahead of it: sim/tb_bp.vhd.
# Exits non-zero on any failure.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

WORKDIR="${1:-/tmp/sim_bp_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")

for f in Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd \
         Components/Z80/T80_Reg.vhd Components/Z80/T80_MCode.vhd \
         Components/Z80/T80.vhd Components/Z80/T80s.vhd \
         Components/MMU/MMU.vhd \
         ssp/rtl/ssp_tramp.vhd ssp/rtl/ssp_bp.vhd sim/tb_bp.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_bp
run() { ghdl -r "${GHDL_FLAGS[@]}" tb_bp -gHOLD_LAT="$1" --assert-level=failure \
            --ieee-asserts=disable --stop-time=200ms 2>&1 \
        | sed -E 's/^.*\(report note\): //'; }
if [ -n "${HOLD_LAT:-}" ]; then run "$HOLD_LAT"; exit; fi
out=$(run 0) || true                         # the RTL: line low 1 clk after the hit
echo "$out"
grep -q 'tb_bp: PASS' <<<"$out" || exit 1
# Margin: the hit-to-BUSRQ latency the T80 tolerates.  1..3 must pass, 4 must
# FAIL (a data hit then parks one instruction late -- the bridge's registered
# CTRL path alone; R50).
for l in 1 2 3; do
    out=$(run "$l") || true
    grep -q 'tb_bp: PASS' <<<"$out" || { echo "tb_bp: FAIL at HOLD_LAT=$l"; exit 1; }
    echo "tb_bp: margin ok at HOLD_LAT=$l"
done
out=$(run 4) || true
if grep -q 'tb_bp: PASS' <<<"$out"; then
    echo "tb_bp: FAIL -- HOLD_LAT=4 passed; the bench no longer sees the late-park race"; exit 1
fi
echo "tb_bp: HOLD_LAT=4 fails as expected (data hit one instruction late)"
