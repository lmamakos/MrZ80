#!/usr/bin/env bash
# sim/ssp/run_filedl.sh -- ssp_filedl, the SSP file download (Verilator --binary)
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
obj=sim/ssp/obj_tb_filedl                       # (ignored: sim/ssp/obj*/)
mkdir -p "$obj"
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style \
    --top-module tb_filedl -Mdir "$obj" -o tb_filedl \
    sim/ssp/tb_filedl.v ssp/rtl/ssp_filedl.v > "$obj/build.log" 2>&1 \
  || { echo "FAIL: verilator build (tb_filedl)"; tail -30 "$obj/build.log"; exit 1; }
"$obj/tb_filedl" > "$obj/run.log" 2>&1
grep -E "^  (ok|FAIL)|tb_filedl: " "$obj/run.log"
grep -q "tb_filedl: PASS" "$obj/run.log" || { echo "filedl: FAIL"; exit 1; }
echo "filedl: PASS"
