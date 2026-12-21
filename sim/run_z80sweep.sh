#!/bin/bash
# run_z80sweep.sh - broad T80 instruction sweep against a reference Z-80
# emulator: the unprefixed, CB, ED and DD/FD opcodes that neither transfer
# control nor do I/O, about 2,200 cases comparing every register and memory.
# See sim/z80sweep_test.py; sim/run_z80ref.sh covers DD/FD CB and block I/O.
# Needs GHDL, um80/ul80 and the `z80` Python package.
# Exits non-zero on any difference or hang.
#
# Usage: sim/run_z80sweep.sh [workdir]     (run from anywhere)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_z80sweep_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")
for f in Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd \
         Components/Z80/T80_Reg.vhd Components/Z80/T80_MCode.vhd \
         Components/Z80/T80.vhd Components/Z80/T80s.vhd sim/tb_z80ref.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_z80ref

python3 sim/z80sweep_test.py "$WORKDIR"
