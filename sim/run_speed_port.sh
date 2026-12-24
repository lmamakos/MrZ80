#!/bin/bash
# run_speed_port.sh - the CPU speed port 0D8h (sim/speed_port.asm on the whole machine),
# with 10 and with 25 MHz set in the OSD. Usage: sim/run_speed_port.sh [workdir]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"
"$SCRIPT_DIR/check_sync.sh" > /dev/null
WORKDIR="${1:-$(mktemp -d /tmp/speed_port.XXXXXX)}"
mkdir -p "$WORKDIR"
tools/z80asm.sh -o "$WORKDIR/speed_port" sim/speed_port.asm > /dev/null
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
for f in $(sed -n '/^FILES=(/,/^)/p' sim/run_perf.sh | grep -oE '[A-Za-z0-9_/]+\.vhd'); do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_sdram_perf
for speed in 0 2; do
    ghdl -r "${GHDL_FLAGS[@]}" tb_sdram_perf -gBIN="$WORKDIR/speed_port.bin" -gSPEED=$speed \
        -gSPEED_LATER=1 -gEXPECT_SUM=0 --ieee-asserts=disable --stop-time=60ms \
        > "$WORKDIR/speed$speed.log" 2>&1 &
done
wait || true
ok=0
for speed in 0 2; do
    echo "OSD speed $speed: $(grep -oE 'checksum .*' "$WORKDIR/speed$speed.log" || echo 'no result')"
    if grep -q 'checksum 00 OK' "$WORKDIR/speed$speed.log"; then ok=$((ok + 1)); fi
done
[ $ok = 2 ]
