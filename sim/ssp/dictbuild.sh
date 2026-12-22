#!/usr/bin/env bash
# sim/ssp/dictbuild.sh -- check the SSP monitor image against the SSP's RTL
# (Verilator model of ssp_top with a Z80 BFM, sim/ssp/obj_p1a/ssp_p1a).
#
#   dictbuild.sh boot    boot the image: `init` runs the monitor, which stays
#                        silent until the operator escapes, then banners; E
#                        proves it is alive and reads the BFM's memory (seconds)
#   dictbuild.sh         also compile the monitor there: type the same source
#                        into the same kernel at serial speed, dump the ROM, and
#                        require it to be the image, byte for byte.  Takes more
#                        than 20 minutes.
#
# The image is the one tools/ssp_image.py builds (make -C ssp/fw image), which
# compiles the monitor in an emulator.  The long check shows that emulator and
# RTL still agree; run it after changing the RISC-V core, the SSP's memories,
# the kernel or tools/ssp_emu.c.  Nothing here changes the image.

set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
MODEL=${MODEL:-sim/ssp/obj_p1a/ssp_p1a}
FW=ssp/fw
BUILD=$FW/build
WORK=/tmp/opencode/dictbuild-rtl; mkdir -p "$WORK"
ROM_LEN=0x20000                 # 128 KiB MROM
DICT_OFF=0x5000                 # = FlashDictionaryAnfang = ssp_top DICT_BASE
APP=$BUILD/mecrisp-ssp-app

[ -x "$MODEL" ] || { echo "FAIL: model $MODEL missing (make -C sim p1a)"; exit 1; }
make -C "$FW" image >/dev/null || { echo "FAIL: image build (make -C ssp/fw image)"; exit 1; }

if [ "${1:-}" != boot ]; then
KHEX=$BUILD/mecrisp-ssp.hex

# ---- build input: constants monitor.fs uses + monitor.fs, comment-stripped --------
python3 tools/ssp_appsrc.py "$FW/ssp-regs.fs" "$FW/apps/monitor.fs" "$WORK/build_input.fs" || exit 1

# ---- compile it ------------------------------------------
{ printf '\x1d'; printf 'compiletoflash\r'; cat "$WORK/build_input.fs"; } \
  | timeout 3600 "$MODEL" +ROM="$KHEX" +OM=1 +DUMP="$WORK/rom.hex" +LINEWAIT=1 \
      +MAXCYCLES=2000000000 +IDLE=3000000 +ECHO=0 \
  > "$WORK/console_build.log" 2> "$WORK/info_build.log"
rc=$?
[ $rc -eq 0 ] || { echo "FAIL: build session exit $rc"; tail -3 "$WORK/info_build.log"; tail -20 "$WORK/console_build.log"; exit 1; }
# the kernel's own messages (words and comments in the source may contain "stack")
grep -aiE 'not found|stack (underflow|overflow|not balanced)|flash full|ram full' "$WORK/console_build.log" | head -5 > "$WORK/errs.txt"
[ -s "$WORK/errs.txt" ] && { echo "FAIL: build session errors:"; cat "$WORK/errs.txt"; tail -12 "$WORK/console_build.log"; exit 1; }
grep -aq 'compiletoflash' "$WORK/console_build.log" || { echo "FAIL: compiletoflash missing"; exit 1; }
[ -f "$WORK/rom.hex" ] || { echo "FAIL: no ROM dump"; exit 1; }
python3 tools/hex2bin.py "$WORK/rom.hex" "$WORK/rom.bin" "$ROM_LEN"

cmp "$WORK/rom.bin" "$APP.bin" \
  || { echo "FAIL: the RTL compiled a different image ($WORK/rom.bin)"; exit 1; }
echo "compiled on the RTL: identical to $APP.bin"
fi

# ---- cold boot of the image ----------------------------------------------------
# Escape, then E: the BFM image starts C3 00 01 (JP $0100) at $0000.
{ printf '\x1d'; printf 'E 0 20\r'; } \
  | timeout 300 "$MODEL" +ROM="$APP.hex" +OM=1 +ECHO=0 \
      +IDLE=2000000 +MAXCYCLES=100000000 \
  > "$WORK/console_cold.log" 2> "$WORK/info_cold.log"
rc=$?
[ $rc -eq 0 ] || { echo "FAIL: cold boot exit $rc"; tail -2 "$WORK/info_cold.log"; exit 1; }

grep -av '^\[p1a\]' "$WORK/console_cold.log" | tr '\r' '\n' > "$WORK/cold_norm.log"
rc=0
expect() { grep -aEq "$1" "$WORK/cold_norm.log" && echo "  ok: /$1/" \
           || { echo "  MISSING: /$1/"; rc=1; }; }
expect 'MrZ80 SSP MONITOR'
expect '^0000: C3 00 01 '
expect '^0010: '
grep -aqi 'not found' "$WORK/cold_norm.log" && { echo "  FAIL: unknown word at cold boot"; rc=1; }
echo "--- cold console ---"; cat "$WORK/cold_norm.log"
[ $rc -eq 0 ] && echo "dictbuild: PASS" || echo "dictbuild: FAIL"
exit $rc
