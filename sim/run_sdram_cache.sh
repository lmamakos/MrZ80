#!/bin/bash
# run_sdram_cache.sh - unit bench of Components/CACHE/sdram_cache.vhd (seconds).
set -euo pipefail
cd "$(dirname "$0")/.."
W=$(mktemp -d /tmp/sdram_cache.XXXXXX)
F=(--std=08 --workdir="$W")
ghdl -a "${F[@]}" Components/CACHE/sdram_cache.vhd
ghdl -a "${F[@]}" sim/tb_sdram_cache.vhd
ghdl -e "${F[@]}" tb_sdram_cache
ghdl -r "${F[@]}" tb_sdram_cache --assert-level=failure | tee "$W/log"
grep -q PASS "$W/log"
