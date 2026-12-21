#!/bin/bash
# run_z80ref.sh - T80 instructions checked against a reference Z-80 emulator:
# every DD/FD CB d op (1024 cases, including the undocumented register forms
# such as DD CB d 00 = RLC (IX+d),B), the flags of LD A,I / LD A,R, DD/FD
# before 16-bit INC/DEC, the block instructions (plain and interrupted
# repeats), and the IM opcodes.
# See sim/z80ref_test.py and sim/tb_z80ref.vhd.  Needs GHDL, um80/ul80 and
# the `z80` Python package.
# Exits non-zero on any difference or hang.
#
# Usage: sim/run_z80ref.sh [workdir]     (run from anywhere)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_z80ref_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR"

GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")
for f in Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd \
         Components/Z80/T80_Reg.vhd Components/Z80/T80_MCode.vhd \
         Components/Z80/T80.vhd Components/Z80/T80s.vhd sim/tb_z80ref.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_z80ref

python3 sim/z80ref_test.py "$WORKDIR"
