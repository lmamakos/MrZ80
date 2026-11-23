#!/bin/bash
# run_muxlink_phy.sh - bench for the MuxLink physical layer
# (Components/MUXLINK/mux_phy.v via mux_linktest.v, sim/tb_muxlink_phy.v,
# Icarus Verilog).  Runs 1 and 2 Mbaud with the peer exact, 2% fast and 2%
# slow.  Exits non-zero on any failure.
# Usage: sim/run_muxlink_phy.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$(dirname "$SCRIPT_DIR")"

WORKDIR="${1:-/tmp/sim_muxlink_phy_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"

# CLK_DIV : peer bit period in ps
for cfg in 50:1000000 50:980000 50:1020000 25:500000 25:490000 25:510000; do
    div="${cfg%%:*}"; bit="${cfg##*:}"
    out="$WORKDIR/tb_${div}_${bit}"
    iverilog -g2005 -o "$out" \
        -P tb_muxlink_phy.CLK_DIV="$div" -P tb_muxlink_phy.PEER_BIT_PS="$bit" \
        Components/MUXLINK/mux_phy.v Components/MUXLINK/mux_linktest.v \
        sim/tb_muxlink_phy.v
    vvp "$out" | tee "$out.log" | grep -E 'FAIL|PASS|checks' || true
    grep -q 'PASS: tb_muxlink_phy' "$out.log"
done
echo "PASS: run_muxlink_phy (6 configurations)"
