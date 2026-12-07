#!/usr/bin/env bash
# sim/ssp/run_panel.sh -- front panel without a board (R50), Verilator --binary:
#   tb_fp_capture : the switch interface at its production parameters
#   tb_panel      : behavioural board -> fp_capture -> ssp_top (bridge +
#                   fp_engine) -> Z80 BFM, every lever, RV core in reset
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
fail=0
build_run() { # $1 = top, rest = sources
  local top=$1; shift
  local obj=sim/ssp/obj_$top                  # (ignored: sim/ssp/obj*/)
  mkdir -p "$obj"
  verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
      -Issp/rtl --top-module "$top" -Mdir "$obj" -o "$top" "$@" \
      > "$obj/build.log" 2>&1 \
    || { echo "FAIL: verilator build ($top)"; tail -30 "$obj/build.log"; fail=1; return; }
  "$obj/$top" > "$obj/run.log" 2>&1
  grep -E "^  (ok|FAIL)|^P[0-9]|$top: " "$obj/run.log"
  grep -q "$top: PASS" "$obj/run.log" || fail=1
}
build_run tb_fp_capture sim/ssp/tb_fp_capture.v sim/ssp/fp_board_model.v ssp/rtl/fp_capture.v
build_run tb_panel sim/ssp/tb_panel.v sim/ssp/fp_board_model.v ssp/rtl/fp_capture.v \
    ssp/rtl/ssp_top.v ssp/rtl/ssp_bridge.v ssp/rtl/ssp_hist.v ssp/rtl/fp_engine.v ssp/rtl/ssp_uart.v \
    sim/ssp/ssp_sdp_ram.v sim/ssp/z80_bfm.v Components/RISCV/femtorv32_gracilis_mrz80.v
[ $fail -eq 0 ] && echo "panel: PASS" || echo "panel: FAIL"
exit $fail
