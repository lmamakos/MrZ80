#!/usr/bin/env bash
# sim/ssp/run_hist.sh -- ssp_hist, the instruction-history buffer (Verilator --binary)
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
obj=sim/ssp/obj_tb_hist                       # (ignored: sim/ssp/obj*/)
mkdir -p "$obj"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module tb_hist -Mdir "$obj" -o tb_hist \
    sim/ssp/tb_hist.v ssp/rtl/ssp_hist.v > "$obj/build.log" 2>&1 \
  || { echo "FAIL: verilator build (tb_hist)"; tail -30 "$obj/build.log"; exit 1; }
"$obj/tb_hist" > "$obj/run.log" 2>&1
grep -E "^  (ok|FAIL)|tb_hist: " "$obj/run.log"
grep -q "tb_hist: PASS" "$obj/run.log" || { echo "hist: FAIL"; exit 1; }
echo "hist: PASS"
