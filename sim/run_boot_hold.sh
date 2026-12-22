#!/bin/bash
# run_boot_hold.sh - rtl/boot_hold.v, the Z-80 reset hold during file loads
# (iverilog, about a second).
#
# Usage: sim/run_boot_hold.sh [workdir]     (run from anywhere)
set -euo pipefail
cd "$(dirname "$0")/.."
WORKDIR="${1:-/tmp/sim_boot_hold_build}"
mkdir -p "$WORKDIR"
iverilog -g2012 -Wall -Wno-timescale -o "$WORKDIR/tb" sim/tb_boot_hold.v rtl/boot_hold.v
vvp "$WORKDIR/tb" | tee "$WORKDIR/log"
grep -q "tb_boot_hold: PASS" "$WORKDIR/log"
