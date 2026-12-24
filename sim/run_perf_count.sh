#!/bin/bash
# run_perf_count.sh - the performance counters, port 0D9h, on the whole machine
# (sim/perf_count.asm, sim/tb_perf_count.vhd), started at 10, 16.7 and 25 MHz.
# Usage: sim/run_perf_count.sh [workdir]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"
"$SCRIPT_DIR/check_sync.sh" > /dev/null
WORKDIR="${1:-$(mktemp -d /tmp/perf_count.XXXXXX)}"
mkdir -p "$WORKDIR"
tools/z80asm.sh -o "$WORKDIR/perf_count" sim/perf_count.asm > /dev/null
BP_AT=$((16#$(awk '$2 == "BPTAT" {print $1}' "$WORKDIR/perf_count.sym")))
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
for f in $(sed -n '/^FILES=(/,/^)/p' sim/run_perf.sh | grep -oE '[A-Za-z0-9_/]+\.vhd' | grep -v tb_sdram_perf) \
         sim/tb_perf_count.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_perf_count
for speed in 0 1 2 22; do                       # 22: the second part, at 25 MHz
    ghdl -r "${GHDL_FLAGS[@]}" tb_perf_count -gBIN="$WORKDIR/perf_count.bin" -gSPEED0=${speed:0:1} -gSEED=$((speed + 1)) -gPART=${#speed} -gBP_AT=$BP_AT \
        --assert-level=failure --ieee-asserts=disable --stop-time=120ms > "$WORKDIR/speed$speed.log" 2>&1 &
done
wait || true
ok=0
for speed in 0 1 2 22; do
    grep -E '\(report|error' "$WORKDIR/speed$speed.log" | sed -E 's/^.*\(report (note|warning|failure)\): //' | tail -n "${LINES_SHOWN:-2}"
    if grep -q 'tb_perf_count: PASS' "$WORKDIR/speed$speed.log"; then ok=$((ok + 1)); fi
done
[ $ok = 4 ]
