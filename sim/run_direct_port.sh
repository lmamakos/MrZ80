#!/bin/bash
# run_direct_port.sh - the MMU's direct-access port (0B8h-0BCh) at 10, 16.7 and
# 25 MHz: sim/direct_port.asm on the whole machine (tb_sdram_perf), first from
# block RAM, then from SDRAM. Fails unless every speed ends with checksum 00.
# Usage: sim/run_direct_port.sh [workdir]     (CORE=<file>: another copy of the core)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"
"$SCRIPT_DIR/check_sync.sh" > /dev/null

WORKDIR="${1:-$(mktemp -d /tmp/direct_port.XXXXXX)}"
mkdir -p "$WORKDIR"
tools/z80asm.sh -o "$WORKDIR/direct_port" sim/direct_port.asm > /dev/null

GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
for f in $(sed -n '/^FILES=(/,/^)/p' sim/run_perf.sh | grep -oE '[A-Za-z0-9_/]+\.vhd'); do
    [ "$f" = sim/MicrocomputerZ80CPM_sim.vhd ] && f="${CORE:-$f}"
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_sdram_perf

for speed in 0 1 2; do
    ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN="$WORKDIR/direct_port.bin" \
        -gSPEED=$speed -gEXPECT_SUM=0 --ieee-asserts=disable --stop-time=60ms \
        > "$WORKDIR/speed$speed.log" 2>&1 &
done
wait || true
ok=0
for speed in 0 1 2; do
    echo "CPU speed setting $speed: $(grep -oE 'checksum .*' "$WORKDIR/speed$speed.log" || echo 'no result')"
    if grep -q 'checksum 00 OK' "$WORKDIR/speed$speed.log"; then ok=$((ok + 1)); fi
done
[ $ok = 3 ]
