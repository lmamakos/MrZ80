#!/bin/bash
# run_tek4014.sh - the 4014's picture in DDR3 (doc/TEK4014_DESIGN.md), Verilator.
#   port      Components/DDR3/ddr3_port.vhd: random readers and writers, waits, and the
#             framework's RESET at any moment, behind the framework's own terminator
#   picture   Components/TEK4014: whole frames, late rows, and the figures of the test page
# GHDL turns the VHDL into Verilog.  Exits non-zero on any failure.  About half a minute.
# Usage: [PARTS="port picture"] sim/run_tek4014.sh [workdir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
WORKDIR="${1:-/tmp/sim_tek4014_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"/{port,picture}
TB="$SCRIPT_DIR/tek4014"
C="$ROOT/Components"
quiet() { "$@" > build.log 2>&1 || { tail -30 build.log; echo "FAIL: $1"; exit 1; }; }
synth() {                                   # unit generics...
    ghdl --synth --std=08 -fsynopsys --out=verilog "${@:2}" "$1" > "$1.v" 2> build.log \
        || { tail build.log; echo "FAIL: ghdl --synth $1"; exit 1; }
}
# PROCASSWIRE: sys/f2sdram_safe_terminator.sv is written for Quartus
build() {                                   # top sources...
    quiet verilator --cc --exe --build -j 3 -O3 -Wno-fatal -Wno-lint -Wno-PROCASSWIRE \
        --top "$1" --Mdir obj -CFLAGS "-O2 -I$TB" "${@:2}" \
        "$ROOT/sys/f2sdram_safe_terminator.sv" "$TB/$1.sv" "$TB/$1.cpp"
}

port() {
    cd "$WORKDIR/port"
    quiet ghdl -a --std=08 "$C/DDR3/ddr3_port.vhd"
    synth ddr3_port -gREADERS=2 -gWRITERS=2 -gSETTLE=2000 -gTIMEOUT=3000
    build tb_port ddr3_port.v
    ./obj/Vtb_port 1 4000000 > 1.log & ./obj/Vtb_port 2 4000000 > 2.log & wait
    ./obj/Vtb_port 3 4000000 > 3.log & ./obj/Vtb_port 4 2000000 no-reset > 4.log & wait
    cat ?.log
    [ "$(cat ?.log | grep -c ^PASS)" = 4 ]
}

picture() {
    cd "$WORKDIR/picture"
    for f in "$C"/VT220/vt_{timing,font_pkg}.vhd "$C/DDR3/ddr3_port.vhd" \
             "$C"/TEK4014/tek_{show,test}.vhd; do
        quiet ghdl -a --std=08 -fsynopsys "$f"
    done
    synth vt_timing -gSTART_LINE=585
    synth tek_test -gSETTLE=2000 -gTIMEOUT=400000 -gSECOND=1000000
    # the font's first 128 glyphs, one row of 12 bits per line
    sed -n '/constant VT_FONT12 /,/);/p' "$C/VT220/vt_font_pkg.vhd" \
        | grep -oE '"[01]{12}"' | tr -d '"' | sed -n '1,2560p' > font.txt
    build tb_picture vt_timing.v tek_test.v
    run() { ./obj/Vtb_picture font.txt "$@" > "$n.log" 2>&1 || echo "FAIL: $*" >> "$n.log"; }
    n=0
    while read -r args; do
        n=$((n + 1))
        run $args &
        [ $((n % 4)) != 0 ] || wait
    done <<'LIST'
ok mode=1 save=picture.ppm
ok mode=2 title=0 wait_max=60 gap=20
ok mode=3 wait_max=60
ok mode=4 busy=60 gap=30
ok mode=1 wait_min=600 wait_max=600 busy=0 gap=0
ok mode=3 wait_min=300 wait_max=300 busy=0 gap=0
ok mode=2 hiccup=900 every=60000 busy=0 gap=0
late mode=1
late mode=4 late_min=700 late_max=900
late mode=2 late_min=20000 late_max=20000
dead mode=2
off
LIST
    wait
    for i in $(seq $n); do cat $i.log; done
    [ "$(cat ?.log ??.log | grep -c ^PASS)" = $n ]
}

pids=()
for part in ${PARTS:-port picture}; do
    ( set -e; $part ) > "$WORKDIR/$part.log" 2>&1 &
    pids+=($!)
done
fail=0
for pid in "${pids[@]}"; do wait "$pid" || fail=1; done
for part in ${PARTS:-port picture}; do cat "$WORKDIR/$part.log"; done
[ $fail = 0 ] || { echo "FAIL: run_tek4014.sh"; exit 1; }
