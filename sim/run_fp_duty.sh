#!/bin/bash
# run_fp_duty.sh - compile and run tb_fp_duty (front-panel duty-cycle
# sampling and lamp models) with GHDL. Standalone: needs no T80/MMU/etc.
#   sim/run_fp_duty.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_fp_duty_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

GHDL_FLAGS=(--std=08 -fsynopsys --workdir="$WORKDIR")

for f in Components/FRONTPANEL/FP_RAM_Store.vhd \
         Components/FRONTPANEL/FP_Duty_Sampler.vhd \
         Components/FRONTPANEL/Transparent_Capture_Chain.vhd \
         Components/FRONTPANEL/FrontPanel_Subsystem.vhd \
         sim/tb_fp_duty.vhd; do
    echo "-- analyzing $f"
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done

echo "-- elaborating tb_fp_duty"
ghdl -e "${GHDL_FLAGS[@]}" tb_fp_duty

echo "-- running tb_fp_duty"
ghdl -r "${GHDL_FLAGS[@]}" tb_fp_duty --stop-time=500ms
