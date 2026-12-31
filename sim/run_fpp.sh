#!/bin/bash
# run_fpp.sh - the floating point unit, Components/FPP (Verilator).
#   fpu_port_tb    fpu_port.sv against the reference model fpu_model.py: 100,000 random
#                  operations, restarts and resets in the middle of them, stray bytes
#   fpp_check      the same unit against this computer's own floating point arithmetic, exact
#                  integers and the C library (sim/fpp_check.cpp), not against the model
#   tb_fpp_z80     a Z-80 at 25, 16.7 and 10 MHz that runs 3,000 operations through
#                  fpp_io.vhd, with OTIR and INIR.  GHDL turns the VHDL into Verilog for it
# The three run at the same time.  Exits non-zero on any failure.  About 40 seconds.
# Usage: [PARTS="model check z80"] sim/run_fpp.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
WORKDIR="${1:-/tmp/sim_fpp_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"/{model,check,z80}
FPP="$ROOT/Components/FPP"
RTL=("$FPP"/{fpu_port,fpb_core,fp32_core,fp32_bcd_conv}.sv)
quiet() { "$@" > build.log 2>&1 || { tail -30 build.log; echo "FAIL: $1"; exit 1; }; }

model() {
    cd "$WORKDIR/model"
    python3 "$FPP/fpu_model.py" 100000 > fpu_vectors.txt
    quiet verilator --binary -j 2 --timing -O3 -Wno-fatal --top fpu_port_tb --Mdir obj \
        -CFLAGS -O2 "$FPP/fpu_port_tb.sv" "${RTL[@]}"
    ./obj/Vfpu_port_tb > tb.log
    grep -E 'errors|FAIL' tb.log || true
    grep -q '^PASS' tb.log
    echo "PASS: fpu_port_tb"
}

check() {
    cd "$WORKDIR/check"
    quiet verilator --cc --exe --build -j 2 -O3 -Wno-fatal --top fpu_port --Mdir obj \
        -CFLAGS "-O2 -frounding-math" "${RTL[@]}" "$SCRIPT_DIR/fpp_check.cpp"
    ./obj/Vfpu_port 500000
}

z80() {
    cd "$WORKDIR/z80"
    quiet "$ROOT/tools/z80asm.sh" -o "$PWD/prog" "$SCRIPT_DIR/tb_fpp_z80.asm"
    python3 "$SCRIPT_DIR/fpp_image.py" prog.bin image.bin
    for f in "$ROOT"/Components/Z80/T80{_Pack,_ALU,_Reg,_MCode,,s}.vhd "$FPP/fpp_io.vhd" \
             "$SCRIPT_DIR/tb_fpp_z80.vhd"; do
        quiet ghdl -a --std=08 -fsynopsys "$f"
    done
    ghdl --synth --std=08 -fsynopsys --out=verilog tb_fpp_z80 > tb_fpp_z80.v 2> build.log \
        || { tail build.log; echo "FAIL: ghdl --synth"; exit 1; }
    quiet verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-lint --top tb_fpp_z80 --Mdir obj \
        tb_fpp_z80.v "${RTL[@]}" "$SCRIPT_DIR/tb_fpp_z80.cpp"
    for div in 2 3 5; do ./obj/Vtb_fpp_z80 image.bin $div > run$div.log & done
    wait
    cat run?.log
    [ "$(cat run?.log | grep -c ^PASS)" = 3 ]
}

pids=()
for part in ${PARTS:-model check z80}; do
    ( set -e; $part ) > "$WORKDIR/$part.log" 2>&1 &
    pids+=($!)
done
fail=0
for pid in "${pids[@]}"; do wait "$pid" || fail=1; done
for part in ${PARTS:-model check z80}; do cat "$WORKDIR/$part.log"; done
[ $fail = 0 ] || { echo "FAIL: run_fpp.sh"; exit 1; }
