#!/bin/bash
# run_tek4014.sh - the 4014's picture in DDR3 (doc/TEK4014_DESIGN.md), Verilator.
#   port      Components/DDR3/ddr3_port.vhd: random readers and writers, waits, and the
#             framework's RESET at any moment, behind the framework's own terminator
#   age       tek4014 alone: the dots in its memory, struck in every phase of the frame counter,
#             settle or go out at the right time, and none is lost (sim/tek4014/tb_age.cpp)
#   tek       Components/TEK4014 behind the registers at $80/$81, beside vt_core, and in front
#             of the same terminator: sim/tek4014/test_tek.py compares the picture's memory,
#             replies and whole frames with a model in Python
#   sys       a Z-80 program uses it in the whole computer (GHDL)
# GHDL turns the VHDL into Verilog.  Exits non-zero on any failure.  About four minutes,
# with up to JOBS simulations at once (see "Processor limit" in AGENTS.md).
# Usage: [PARTS="port age tek sys"] [JOBS=6] [ONLY=name] sim/run_tek4014.sh [workdir]
# sim/tek4014/run_vttest.py runs vttest on the bench that "tek" has built.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
WORKDIR="${1:-/tmp/sim_tek4014_build}"
rm -rf "$WORKDIR"; mkdir -p "$WORKDIR"/{port,age,tek,sys}
TB="$SCRIPT_DIR/tek4014"
JOBS="${JOBS:-6}"
C="$ROOT/Components"
quiet() { "$@" > build.log 2>&1 || { tail -30 build.log; echo "FAIL: $1"; exit 1; }; }
# buf, byte, cell, final and inside are signals in the terminal, and keywords in (System)Verilog
synth() {                                   # unit generics...
    ghdl --synth --std=08 -fsynopsys --out=verilog "${@:2}" "$1" > "$1.v" 2> build.log \
        || { tail build.log; echo "FAIL: ghdl --synth $1"; exit 1; }
    sed -i -E 's/\b(buf|byte|cell|final|inside)\b/\1_s/g' "$1.v"
}
# PROCASSWIRE: sys/f2sdram_safe_terminator.sv is written for Quartus.
build() {                                   # top sources...
    quiet verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-PROCASSWIRE \
        --max-num-width 200000 --top "$1" --Mdir obj -CFLAGS "-O2 -I$TB" "${@:2}" \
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

PICTURE=("$C/DDR3/ddr3_port.vhd" "$C"/TEK4014/tek_{font_pkg,parse,draw,mem,flash,gin,show}.vhd "$C/TEK4014/tek4014.vhd")

age() {
    cd "$WORKDIR/age"
    for f in "${PICTURE[@]}" "$TB/tek_alone.vhd"; do quiet ghdl -a --std=08 "$f"; done
    synth tek_alone -gSETTLE=2000 -gTIMEOUT=400000
    quiet verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint --top tek_alone --Mdir obj \
        -CFLAGS "-O2 -I$TB" tek_alone.v "$TB/tb_age.cpp"
    ./obj/Vtek_alone 1 > 1.log & ./obj/Vtek_alone 2 > 2.log & wait
    cat ?.log
    [ "$(cat ?.log | grep -c ^PASS)" = 2 ]
}

tek() {
    cd "$WORKDIR/tek"
    "$ROOT/tools/vt_font.py" --check
    for f in "$C"/VT220/vt_{font_pkg,acia,text,core,timing,render,title,lamps,display}.vhd \
             "${PICTURE[@]}"; do
        quiet ghdl -a --std=08 -fsynopsys "$f"
    done
    synth vt_acia
    synth vt_core
    synth vt_display
    synth tek4014
    synth ddr3_port -gREADERS=3 -gWRITERS=2 -gSETTLE=2000 -gTIMEOUT=400000
    build tb_tek vt_acia.v vt_core.v vt_display.v tek4014.v ddr3_port.v
    python3 "$TB/test_tek.py" "$WORKDIR/tek" ${SEEDS:+--seeds "$SEEDS"} ${ONLY:+--only "$ONLY"} --jobs "$JOBS"
}

sys() {
    cd "$ROOT"
    sim/check_sync.sh > /dev/null
    W="$WORKDIR/sys"
    python3 sim/tek4014/test_sys.py "$W" stream
    cp sim/tek4014/tek_sys.asm "$W"
    ( cd "$W" && quiet "$ROOT/tools/z80asm.sh" -o "$W/tek_sys" tek_sys.asm )
    # the sources of the whole computer, as in run_bitmap.sh, with the real terminal
    sed -n '/^for f in sim\/sim_compat_pkg/,/; do$/p' sim/run_bitmap.sh | tr -d '\\' | tr -s ' ' '\n' \
        | grep '\.vhd' | sed 's/;$//; s#^sim/behav_vt_core.vhd$#Components/VT220/vt_font_pkg.vhd\nComponents/VT220/vt_text.vhd\nComponents/VT220/vt_core.vhd#' \
        | grep -v 'tb_bitmap\|vt_timing' > "$W/files"
    for f in $(cat "$W/files") "${PICTURE[@]}" sim/tek4014/tb_tek_sys.vhd; do
        ghdl -a --std=08 -fsynopsys --workdir="$W" "$f" > "$W/build.log" 2>&1 || { tail "$W/build.log"; echo "FAIL: $f"; exit 1; }
    done
    python3 sim/tek4014/test_sys.py "$W" check
}

# "tek" keeps JOBS simulations busy, so it comes after the others, which have up to 5 together;
# one after the other if JOBS is smaller than that
fail=0
run() {
    for part in "$@"; do
        ( set -e; $part ) > "$WORKDIR/$part.log" 2>&1 &
    done
    for pid in $(jobs -p); do wait "$pid" || fail=1; done
    for part in "$@"; do cat "$WORKDIR/$part.log"; done
}
first=() last=()
for part in ${PARTS:-port age tek sys}; do
    if [ "$part" = tek ]; then last+=(tek); else first+=("$part"); fi
done
if [ "$JOBS" -ge 5 ]; then
    run "${first[@]}"
else
    for part in "${first[@]}"; do run "$part"; done
fi
run "${last[@]}"
[ $fail = 0 ] || { echo "FAIL: run_tek4014.sh"; exit 1; }
