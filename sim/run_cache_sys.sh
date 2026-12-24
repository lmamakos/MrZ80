#!/bin/bash
# run_cache_sys.sh - the SDRAM cache on the whole machine, three random seeds
# at a time. Usage: run_cache_sys.sh [workdir]   (CORE=<file>: another copy of the core)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"
"$SCRIPT_DIR/check_sync.sh" > /dev/null
WORKDIR="${1:-$(mktemp -d /tmp/cache_sys.XXXXXX)}"
mkdir -p "$WORKDIR"
tools/z80asm.sh -o "$WORKDIR/cache_sys" sim/cache_sys.asm > /dev/null
GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")
for f in $(sed -n '/^FILES=(/,/^)/p' sim/run_perf.sh | grep -oE '[A-Za-z0-9_/]+\.vhd' | grep -v tb_sdram_perf) \
         sim/tb_cache_sys.vhd; do
    [ "$f" = sim/MicrocomputerZ80CPM_sim.vhd ] && f="${CORE:-$f}"
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" -gBIN="$WORKDIR/cache_sys.bin" tb_cache_sys
for seed in ${SEEDS:-1 2 3}; do
    ghdl -r "${GHDL_FLAGS[@]}" tb_cache_sys -gBIN="$WORKDIR/cache_sys.bin" -gSEED=$seed \
        --assert-level=failure --ieee-asserts=disable --stop-time=60ms > "$WORKDIR/seed$seed.log" 2>&1 &
done
wait || true
ok=0
for seed in ${SEEDS:-1 2 3}; do
    grep -v 'metavalue detected' "$WORKDIR/seed$seed.log" | tail -n 4
    if grep -q 'tb_cache_sys: PASS' "$WORKDIR/seed$seed.log"; then ok=$((ok + 1)); fi
done
[ $ok = "$(wc -w <<< "${SEEDS:-1 2 3}")" ]
