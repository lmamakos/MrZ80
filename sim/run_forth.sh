#!/bin/bash
# run_forth.sh - boot CamelFORTH kernels on a bare T80s core under GHDL and
# compare their console transcripts and per-line clock counts.
#
# Builds two bare-metal variants of forth/camel80.azm into a scratch dir:
#   stock     - without the custom instructions (camel80.bin)
#   custom    - with them, -D CUSTOM=1          (camelf.bin)
# runs both at the same time through sim/tb_forth.vhd (some minutes), and
# compares the transcripts without the sign-on line, which says which it is.
#
# Usage: sim/run_forth.sh [workdir]     (run from anywhere)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
cd "$PROJECT_ROOT"

WORKDIR="${1:-/tmp/sim_forth_build}"
rm -rf "$WORKDIR"
mkdir -p "$WORKDIR/k"

# --- assemble the kernel variants (sources copied so INCLUDEs resolve) ---
cp forth/*.azm "$WORKDIR/k/"
build() {   # name, defines...
    local name=$1; shift
    ( cd "$WORKDIR/k" &&
      "$PROJECT_ROOT/tools/um80.sh" camel80.azm "$@" -g \
          -o "$name.rel" -l "$name.prn" >/dev/null &&
      "$PROJECT_ROOT/tools/ul80.sh" -p 0 -x -o "$name.hex" "$name.rel" >/dev/null &&
      objcopy -I ihex -O binary "$name.hex" "$name.bin" )
}
build stock
build custom -D CUSTOM=1

# --- compile the testbench ---
GHDL_FLAGS=(--std=08 --workdir="$WORKDIR")
for f in Components/Z80/T80_Pack.vhd Components/Z80/T80_ALU.vhd \
         Components/Z80/T80_Reg.vhd Components/Z80/T80_MCode.vhd \
         Components/Z80/T80.vhd Components/Z80/T80s.vhd sim/tb_forth.vhd; do
    ghdl -a "${GHDL_FLAGS[@]}" "$f"
done
ghdl -e "${GHDL_FLAGS[@]}" tb_forth

# --- run both variants ---
pids=()
for v in stock custom; do
    ( ghdl -r "${GHDL_FLAGS[@]}" tb_forth --ieee-asserts=disable \
          -gBIN="$WORKDIR/k/$v.bin" -gLOG="$WORKDIR/$v.log" 2>&1 |
          sed -n 's/.*(report [a-z]*): //p' > "$WORKDIR/$v.out" ) &
    pids+=($!)
done
status=0
for p in "${pids[@]}"; do wait "$p" || status=1; done
for v in stock custom; do
    echo "===== $v ($(stat -c%s "$WORKDIR/k/$v.bin") bytes) ====="
    cat "$WORKDIR/$v.out"
    if ! grep -aq '^tb_forth: ' "$WORKDIR/$v.out"; then
        echo "$v did not get to the end of the script"
        status=1
    fi
done

# --- compare transcripts, skipping the sign-on line ---
if diff <(grep -av "CamelForth v" "$WORKDIR/stock.log") \
        <(grep -av "CamelForth v" "$WORKDIR/custom.log"); then
    echo "transcript custom == stock: OK"
else
    echo "transcript custom != stock: MISMATCH"
    status=1
fi

# --- per-line clock comparison table ---
echo
printf "%-6s %12s %12s %9s\n" line stock custom saved
paste <(grep -ao '^line [0-9]*: [0-9]*' "$WORKDIR/stock.out") \
      <(grep -ao '^line [0-9]*: [0-9]*' "$WORKDIR/custom.out") |
    awk '{ s=$3; c=$6; sub(":","",$2);
           printf "%-6s %12d %12d %8.1f%%\n", $2, s, c, 100*(s-c)/s }'
exit $status
