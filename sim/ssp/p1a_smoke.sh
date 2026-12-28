#!/usr/bin/env bash
# sim/ssp/p1a_smoke.sh -- P1a monitor smoke on the p1a lane (real ssp_top +
# Z80 BFM), booting the dictionary artifact built by make -C ssp/fw image
# (kernel + monitor.fs, `init` runs the monitor).
#
# Part A (+OM=1): the operator session --
#   escape -> banner; ? ; E (hex+ASCII); D (replace one byte, bare CR leaves
#   the next unchanged, `.` ends); E again (both visible); argument errors;
#   D pokes `JP $5000` into guest memory; G 5000 (guest restarts there through
#   the reset vent + injector and RUNS the poked code); second escape -> R
#   shows PC=5000; plain G (continue, no injection); third escape; G 0300.
#   Interleaving-proof console: rebuilt from the pin deserialiser's own trace
#   ("[tb-tx @n] byte hh", +DBG), as p1a_tramp.sh does.
# Part B (+OM=0): R-43 transparency -- every byte incl. ESC_CHAR reaches the
#   guest ACIA, no park.  Part C (+OM=1): the escape byte is consumed, only the
#   bytes before it reach the guest.
#
# BFM image: $0000 JP $0100 (boot), pattern addr[7:0]^addr[15:8] elsewhere,
# self-loops at $0100/$0200/$0300/$4000.  Input byte $1d = escape, $01 =
# harness pause (+PAUSE cycles) so a late-running command cannot overwrite
# the escape's hold/own hand-over (see p1a_tramp.sh).

set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
MODEL=${MODEL:-sim/ssp/obj_p1a/ssp_p1a}
APP=ssp/fw/build/mecrisp-ssp-app.hex
WORK=/tmp/opencode/p1a-smoke; mkdir -p "$WORK"

[ -x "$MODEL" ] || { echo "FAIL: model missing -- run: make -C sim p1a"; exit 1; }
make -C ssp/fw image >/dev/null || { echo "FAIL: monitor image (make -C ssp/fw image)"; exit 1; }

fail=0
# PARTS=F runs only Part F (default: all parts; Part R: R name value, D-48;
# Parts S and T: performance counters)
want() { [[ "${PARTS:-ABCDEFGHIJKLMNOPQRST}" == *$1* ]]; }
runmodel() { # $1 = tag, rest = plusargs; stdin = operator input
  local tag=$1; shift
  # caller plusargs first: the harness takes the FIRST occurrence of a key
  timeout 900 "$MODEL" "$@" +ROM="$APP" +MAXCYCLES=400000000 +IDLE=3000000 +ECHO=0 \
      +PAUSE=600000 +DBG > "$WORK/$tag.console.log" 2> "$WORK/$tag.info.log"
  local rc=$?
  # exit 3 = "nothing ever transmitted": expected with OM off (the monitor is
  # silent on the pin until an escape), so only tolerated when asked
  { [ $rc -eq 0 ] || { [ $rc -eq 3 ] && [ "${ALLOW_SILENT:-0}" = 1 ]; }; } \
    || { echo "FAIL: harness exit $rc ($tag)"; tail -2 "$WORK/$tag.info.log"; exit 1; }
  grep -aoE '\[(p1a|tb-tx)[^]]*\].*' "$WORK/$tag.console.log" > "$WORK/$tag.events.log"
  grep -aE '^\[tb-tx @[0-9]+\] byte' "$WORK/$tag.events.log" \
    | sed -E 's/.*byte ([0-9a-f]+) .*/\1/' \
    | python3 -c "
import re, sys
out = ''.join(chr(int(l, 16)) for l in sys.stdin.read().split())
open(sys.argv[1], 'w').write(out)                  # raw, colour sequences kept
print(re.sub(r'\x1b\[[0-9;]*m', '', out).replace('\r', '\n'))" \
      "$WORK/$tag.raw.log" > "$WORK/$tag.norm.log"   # norm: SGR stripped
}
check() { # $1 = description, $2 = grep -E pattern on the console of $TAG
  if grep -aEq "$2" "$WORK/$TAG.norm.log"; then echo "  ok: $1"; else
    echo "  MISSING: $1 (/$2/)"; fail=1; fi; }
ev() {    # $1 = description, $2 = grep -E pattern on the event log of $TAG
  if grep -aEq "$2" "$WORK/$TAG.events.log"; then echo "  ok: $1"; else
    echo "  MISSING: $1 (/$2/)"; fail=1; fi; }
raw() {   # $1 = description, $2 = grep -P pattern on the RAW console of $TAG (colour sequences kept)
  if grep -aPzq "$2" "$WORK/$TAG.raw.log"; then echo "  ok: $1"; else
    echo "  MISSING: $1 (raw /$2/)"; fail=1; fi; }
absent() { # $1 = description, $2 = pattern that must NOT appear on the console
  if grep -aEq "$2" "$WORK/$TAG.norm.log"; then echo "  FAIL: $1 (/$2/)"; fail=1; else
    echo "  ok: $1"; fi; }

# ---- expected hex rows, computed (initial image + the session's own edits) ------
row() { python3 - "$@" <<'PYEOF'
import sys
addr, n = int(sys.argv[1], 16), int(sys.argv[2], 16)
over = {}
for kv in sys.argv[3:]:
    a, v = kv.split("=")
    over[int(a, 16)] = int(v, 16)
base = {}                                   # BFM initial image (z80_bfm.v)
for a in (0x0000, 0x0100, 0x0200, 0x0300, 0x4000):
    base[a], base[a + 1], base[a + 2] = 0xC3, a & 255, a >> 8
b = [over.get(a, base.get(a, (a & 255) ^ (a >> 8))) for a in range(addr, addr + n)]
asc = "".join(chr(x) if 32 <= x <= 126 else "." for x in b)
print("%04X: %s" % (addr, " ".join("%02X" % x for x in b)), end="")
print(" " * (3 * (16 - n)) + "  " + asc)
PYEOF
}
rx() { sed -E 's/[][*.+?^$(){}|\\]/\\&/g' <<<"$1"; }   # literal -> ERE

if want A; then
# ======================= Part A: operator session (OM=1) ========================
TAG=A
{
  printf '\x1d'                                     # escape: console -> monitor
  printf '?\r'
  printf 'E 100 10\r'                               # examine, 16 bytes
  printf 'D 1000\rAA\r\r55\r.\r'                    # D: set, skip, set, end
  printf 'E 1000 4\r'
  printf 'D 1010\r1FF\rzz\r77\r.\r'                 # bad values stay put; 77 sets
  printf 'E 1010 2\r'
  printf 'E zz\rG zz\rE 100 10 99\r'                # argument errors
  printf 'E 1004\r'                                 # E, no length -> default $80
  printf 'E\r'                                      # E, no args -> continue at 1084
  printf 'D 5000\rC3\r00\r50\r.\r'                  # poke JP $5000
  printf 'E 5000 3\r'
  printf 'G 5000\r'                             # guest restarts at 5000
  printf '\x1d'; printf 'R\r'                       # escape back; registers
  printf 'G\r'                                  # plain continue
  printf '\x1d'; printf 'R\r'
  printf 'G 300\r'
  printf '\x1d'; printf 'R\rF\r'                    # leave to Forth
  printf 'SSP_STATUS @ hex. cr\r'                    # STATUS (RV_ALIVE = bit 20)
} | runmodel A +OM=1 +LINEWAIT=2 +QUIET=150000

echo "--- Part A console ---"; cat "$WORK/A.norm.log"
check "banner after the escape (not at boot)"        '^MrZ80 SSP MONITOR'
check "help lists G"                                 '^G \[AAAA\]'
check "E: 16 bytes + ASCII"                          "^$(rx "$(row 100 10)") *\$"
check "D prompts with the current contents"          '^1000: 10 AA *$'
check "D: bare CR leaves the next byte, advances"    '^1001: 11 *$'
check "D: next address after the skip"               '^1002: 12 55 *$'
check "D: . ends the session"                        '^1003: 13 \. *$'
check "E sees the replaced byte and the unchanged one" "^$(rx "$(row 1000 4 1000=AA 1002=55)")\$"
check "D: value > FF rejected, stays on the byte"    '^1010: 00 1FF *$'
check "D: garbage rejected"                          '^1010: 00 zz *$'
check "D: valid value after errors"                  '^1010: 00 77 *$'
check "E shows the 77 written after two rejections"  "^$(rx "$(row 1010 2 1010=77)")\$"
n_q=$(grep -ac '^?$' "$WORK/A.norm.log")
[ "$n_q" -eq 5 ] && echo "  ok: five '?' (1FF, zz, E zz, G zz, extra token)" \
  || { echo "  FAIL: expected 5 '?' replies, got $n_q"; fail=1; }
check "E default length: first row"                  "^$(rx "$(row 1004 10 1010=77)")\$"
check "E default length: last row (8 rows, \$80 bytes)" "^$(rx "$(row 1074 10)")\$"
check "bare E continues after the last examine"      "^$(rx "$(row 1084 10)")\$"
check "poked JP \$5000 reads back"                   "^5000: C3 00 50 "
ev    "G aaaa: reset vented"                         'z_reset_n -> 0'
ev    "G aaaa: injector armed with target 5000"      'tramp_arm -> 1 target=5000'
ev    "G aaaa: injector delivered the JP to 5000"    'tramp_done \(guest pc=5000\)'
ev    "G aaaa: guest ran the poked code (PC 5000 after release)" 'p1a-go .*z_reset_n -> 1'
check "R: guest PC is 5000 (ran the code the operator poked in)" '^PC=5000 '
n_pc5=$(grep -ac '^PC=5000 ' "$WORK/A.norm.log")
[ "$n_pc5" -eq 2 ] && echo "  ok: plain G left PC alone (PC=5000 on the second R too)" \
  || { echo "  FAIL: expected two PC=5000 R lines (G aaaa, then plain G), got $n_pc5"; fail=1; }
check "G 300: R after the restart shows PC=0300"     '^PC=0300 '
check "F leaves to Forth"                            '^FORTH'
raw   "colour: the banner is bright blue"            '\x1b\[1;34m[\r\n]+MrZ80 SSP MONITOR'
raw   "colour: typed input is bright green"          '\.\x1b\[1;32mE '
raw   "colour: responses go back to bright blue"     '\x1b\[1;32m[^\x1b]*\x1b\[1;34m[\r\n]+[0-9A-F]{4}: '
raw   "colour: G resets the terminal before the hand-over" 'GO[\r\n]+\x1b\[0m'
check "STATUS.RV_ALIVE (bit 20) set: the core is seen reading" '^SSP_STATUS @ hex\. cr 00[13579bdfBDF][0-9a-fA-F]{5} *$'
ev    "G aaaa writes CTRL = 133 (arm + vent while parked)"   'p1a-ctrl .*CTRL <= 133 '
ev    "G aaaa writes CTRL = 030 (release, hold dropped, console back)" 'p1a-ctrl .*CTRL <= 030 '
ev    "plain G writes CTRL = 020 (no TRAMP_EN left set)"      'p1a-ctrl .*CTRL <= 020 '
n_done=$(grep -ac 'tramp_done' "$WORK/A.events.log")
[ "$n_done" -eq 2 ] && echo "  ok: exactly two injections (G 5000, G 300; plain G has none)" \
  || { echo "  FAIL: expected 2 tramp_done, got $n_done"; fail=1; }
n_esc=$(grep -ac 'ESC matched' "$WORK/A.events.log")
[ "$n_esc" -eq 4 ] && echo "  ok: four escapes matched" || { echo "  FAIL: expected 4 escapes, got $n_esc"; fail=1; }
n_ban=$(grep -ac '^MrZ80 SSP MONITOR' "$WORK/A.norm.log")
[ "$n_ban" -eq 4 ] && echo "  ok: banner on every escape (4)" || { echo "  FAIL: expected 4 banners, got $n_ban"; fail=1; }
# monitor lines carry both CR and LF (kernel built with `crlf`: the writeln macro
# emits LF then CR); a terminal that does not translate a bare LF must still work
read -r n_crlf n_lf < <(python3 -c "
import re, sys
b = bytes(int(m.group(1), 16) for m in re.finditer(r'^\[tb-tx @[0-9]+\] byte ([0-9a-f]+) ', open('$WORK/A.events.log').read(), re.M))
print(len(re.findall(rb'MrZ80 SSP MONITOR  \? = HELP(?:\r\n|\n\r)', b)), len(re.findall(rb'MrZ80 SSP MONITOR  \? = HELP(?!\r\n|\n\r)', b)))")
[ "$n_crlf" -eq 4 ] && [ "$n_lf" -eq 0 ] && echo "  ok: monitor lines carry CR and LF" || { echo "  FAIL: banner CR LF count $n_crlf (want 4), bare-LF $n_lf (want 0)"; fail=1; }
absent "no unknown words"                            'not found'
if grep -aq 'p1a-ERR' "$WORK/A.events.log"; then
  echo "  FAIL: BUSRQ released during an engine cycle"; fail=1
else echo "  ok: BUSRQ held through every engine cycle"; fi
grep -E 'bus_errs=[1-9]|rom_illegal=[1-9]' "$WORK/A.info.log" \
  && { echo "  FAIL: harness diagnostics flagged"; fail=1; }
fi

if want B; then
# ======================= Part B: OM off -> bit-transparent (R-43) ==================
TAG=B
printf 'ab\x1dcd\r' | ALLOW_SILENT=1 runmodel B +OM=0 +RXAT=200000
gi=$(grep -aoE 'guest_rx=[0-9]+' "$WORK/B.info.log" | tail -1)
fa=$(grep -aoE 'freeze_acc=[0-9]+' "$WORK/B.info.log" | tail -1)
echo "--- Part B: $gi $fa"
[ "$gi" = "guest_rx=6" ] && echo "  ok: all 6 bytes (incl. ESC_CHAR) reached the guest with OM off (R-43)" \
  || { echo "  FAIL: expected guest_rx=6, got '$gi'"; fail=1; }
[ "$fa" = "freeze_acc=0" ] && echo "  ok: no park with OM off" || { echo "  FAIL: guest was parked with OM off ($fa)"; fail=1; }
if grep -aq 'ESC matched' "$WORK/B.events.log"; then echo "  FAIL: escape matched with OM off"; fail=1; else echo "  ok: escape not matched with OM off"; fi
fi

if want C; then
# ======================= Part C: OM on -> escape byte consumed ====================
TAG=C
printf 'ab\x1d' | runmodel C +OM=1 +RXAT=200000
gi=$(grep -aoE 'guest_rx=[0-9]+' "$WORK/C.info.log" | tail -1)
echo "--- Part C: $gi"
[ "$gi" = "guest_rx=2" ] && echo "  ok: only the 2 bytes before the escape reached the guest; ESC_CHAR consumed" \
  || { echo "  FAIL: expected guest_rx=2, got '$gi'"; fail=1; }
check "monitor banner after the escape"              '^MrZ80 SSP MONITOR'
fi

if want D; then
# ======================= Part D: an idle operator must not lose the park ===========
# WDG_PARK (~0.4 s, D-13) flags (spec: demotes) a park the FW stops refreshing.  The kernel's
# key-wait loop kicks it (terminal.s serial_key, R30), so a human sitting at the
# prompt for far longer than that (here 0.8 s) still finds the guest parked.
TAG=D
printf '\x1d\x01R\r' | runmodel D +OM=1 +PAUSE=40000000 +MAXCYCLES=600000000
echo "--- Part D console ---"; cat "$WORK/D.norm.log"
check "idle for 0.8 s at the prompt: still parked, R works" '^PC=0100 '
absent "no NOT PARKED after the idle period"         'NOT PARKED'
if grep -aq 'WDG_PARK expired' "$WORK/D.events.log"; then
  echo "  FAIL: WDG_PARK expired while the FW sat at the prompt (kernel key-wait must kick it)"; fail=1
else echo "  ok: WDG_PARK never expired while idle at the prompt"; fi
fi

if want E; then
# ======================= Part E: I/O ports, MAP view, PHY/LOG mode (OM=1) ========
# M1 commands.  BFM oracles (z80_bfm.v): an I/O READ returns port^0x0F; the
# I/O WRITE capture holds the last (port,data).  MMU mapping ports read through
# the engine too, so the MAP pages are (B0+n)^0x0F low / (B4+n)^0x0F high ->
# pages 3BBF/3ABE/39BD/38BC, phys = page<<14.  PHY sets MD (D-22): E/D refuse
# physical E/D go to the M3 client (Part G); I/O + G are unaffected.
TAG=E
{
  printf '\x1d'
  printf '?\r'
  printf 'I 0080\r'
  printf 'O 00BB 5A\r'
  printf 'O BB G\r'                                 # bad data -> ?
  printf 'O FF\r'                                 # missing data -> ?
  printf 'MAP\r'
  printf 'PHY\r'
  printf 'E 100 4\r'                             # PHYSICAL read of 0000100 (M3 path)
  printf 'I 0081\r'                             # I/O works even in PHYSICAL (R37)
  printf 'O 00CC 3C\r'                          # ... reads and writes alike
  printf 'PPX\rLO\r'                            # PPX is no name -> ?; LO is a LOGICAL prefix (R47)
  printf 'LOG\r'
  printf 'E 100 4\r'                            # logical E restored
  printf 'G\r'
} | runmodel E +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part E console ---"; cat "$WORK/E.norm.log"
check "help lists I/O/MAP/PHY"                   '^I AAAA       INPUT'
check "help lists MAP"                           '^MAP          MMU FRAMES'
check "I reads a port (BFM pattern addr^0x0F)"  '^I 0080 = 8F$'
check "O writes a port and echoes"               '^O 00BB = 5A$'
n_qE=$(grep -ac '^?$' "$WORK/E.norm.log")
[ "$n_qE" -eq 3 ] && echo "  ok: 3 '?' replies (O BB G, O FF, PPX; LO is now LOGICAL)" \
  || { echo "  FAIL: expected 3 '?' replies, got $n_qE"; fail=1; }
check "MAP F0 frame + physical base"             '^F0  page 3BBF  phys EEFC000$'
check "MAP F3 frame + physical base"             '^F3  page 38BC  phys E2F0000$'
check "PHY mode message"                         '^PHYSICAL \(SDRAM, 28-BIT\)$'
check "E in PHYSICAL mode reads through the physical client (mock pattern, 7-digit address)" '^0000100: A4 A5 A6 A7 '
check "port read works even in PHYSICAL mode"    '^I 0081 = 8E$'
check "port write works even in PHYSICAL mode"   '^O 00CC = 3C$'
check "LOG mode message"                         '^LOGICAL$'
check "logical E/D restored after LOG"          '^0100: C3 00 01 02'
io_wr_line=$(grep -aoE 'io_wr=[0-9]+\(cc,3c\)' "$WORK/E.info.log" | tail -1)
[ -n "$io_wr_line" ] && echo "  ok: BFM captured the physical-mode I/O write $io_wr_line" \
  || { echo "  FAIL: no io_wr(cc,3c) in the info line"; fail=1; }
if grep -aq 'p1a-ERR' "$WORK/E.events.log"; then
  echo "  FAIL: BUSRQ released during an engine cycle (Part E)"; fail=1
fi
fi


if want F; then
# ======================= Part F: single-step (S), R39 ==============================
# Hardware one-shot (spec 7.2c): release, observe the BusAck drop, re-assert, boundary
# re-grant.  The BFM models the T80 contract (request sampled on cpu_cen; a grant needs
# one more instruction after every release) and the harness events carry the oracles:
#   [p1a-step] kick / regrant fetches=N pc=P / int_hold -> b / timeout.
# Program: $5000: 4 x NOP, JP $5000 (a five-instruction loop; the escape lands anywhere
# in it, so the checks are on the RELATIVE PC progression).  HALT at $5010.
TAG=F
{
  printf '\x1d'
  printf 'D 5000\r00\r00\r00\r00\rC3\r00\r50\r.\r'
  printf 'D 5010\r76\r.\r'
  printf 'G 5000\r'
  printf '\x1d'
  printf 'S\r'                                      # one step
  printf 'S 4\r'                                    # a short trace
  printf 'S 7\r'                                    # wraps through the JP
  printf 'S 0\rS zz\rS 1 2\r'                       # argument errors -> ?
  printf 'R\r'
  printf 'S 3\r'
  printf '\r\r'                                     # bare CR repeats S 3 (twice)
  printf 'E 5000 1\r'                               # any other command forgets it
  printf '\r'                                       # ... so this does nothing
  printf 'G 5010\r'
  printf '\x1d'
  printf 'S 2\r'                                    # HALT: HALTED on every step
  printf 'R\r'
  printf 'F\r'
  printf '$120 SSP_CTRL !\r'                        # Z80 released, console still ours
  printf '$201 SSP_STEP_CTL !\r'                    # kick while running: rejected
  printf '$122 SSP_CTRL !\r'                        # parked again
  printf 'SSP_STEP_CTL @ hex.\r'                    # STEP_ERR set (bit 12) ...
  printf 'SSP_STEP_CTL @ hex.\r'                    # ... and read-clear
  printf '$401 SSP_STEP_CTL !\r'                    # reserved MODE (MCYCLE): rejected
  printf 'SSP_STEP_CTL @ hex.\r'
  printf '$200 SSP_STEP_CTL !\r'                    # N = 0: rejected
  printf 'SSP_STEP_CTL @ hex.\r'
  printf '$203 SSP_STEP_CTL !\r'                   # N = 3 in ONE kick (INT held across all 3)
  printf 'SSP_PC_LATCH @ hex.\r'
  printf 'SSP_HALT_REASON @ hex.\r'                # re-park reason: 3 = step
} | runmodel F +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part F console ---"; cat "$WORK/F.norm.log"
# oracle 1: the console's step lines walk the loop one instruction at a time
python3 - "$WORK/F.norm.log" "$WORK/F.events.log" <<'PYEOF'
import re, sys
con = open(sys.argv[1], errors="replace").read()
ev = open(sys.argv[2], errors="replace").read()
head = con.split("G 5010")[0]
lines = re.findall(r"^([0-9A-F]{4}): ((?:[0-9A-F-]{2} ){4})AF=", head, re.M)
pcs = [int(l[0], 16) for l in lines]
loop = [0x5000, 0x5001, 0x5002, 0x5003, 0x5004]
bad = [(i, pcs[i - 1], pcs[i]) for i in range(1, len(pcs))
       if pcs[i] != loop[(loop.index(pcs[i - 1]) + 1) % 5]]
ok = len(pcs) == 21 and not bad and all(p in loop for p in pcs)
print("  %s: 21 step lines, each exactly one instruction on (%d lines, %d breaks)"
      % ("ok" if ok else "FAIL", len(pcs), len(bad)))
# oracle 2: harness events -- kick, int_hold up, regrant (>= 1 fetch), int_hold down
toks = []
for m in re.finditer(r"\[p1a-step @\d+\] (kick N=\d+ MODE=1|int_hold -> [01]|regrant fetches=(\d+) pc=([0-9a-f]{4})|timeout)", ev):
    t = m.group(1)
    toks.append(("kick" if t.startswith("kick") else
                 "regrant" if t.startswith("regrant") else
                 "ih1" if t.endswith("1") and t.startswith("int") else
                 "ih0" if t.startswith("int") else "timeout", m.group(2), m.group(3)))
seq = [t[0] for t in toks]
good = (seq == ["kick", "ih1", "regrant", "ih0"] * 23 +
        ["kick", "ih1", "regrant", "regrant", "regrant", "ih0"])
print("  %s: 23 single steps = kick, int_hold up, regrant, int_hold down; then one N=3 kick"
      " = int_hold up ONCE, 3 regrants, down once (%d kicks)"
      % ("ok" if good else "FAIL", seq.count("kick")))
fe = [int(t[1]) for t in toks if t[0] == "regrant"]
print("  %s: every regrant followed >= 1 fetch (no zero-instruction step)"
      % ("ok" if fe and min(fe) >= 1 else "FAIL"))
rp = [int(t[2], 16) for t in toks if t[0] == "regrant"][:21]
n3 = [t[0] for t in toks if t[0] == "kick"]
kn = re.findall(r"kick N=(\d+)", ev)
print("  %s: the last kick carried N=3" % ("ok" if kn and kn[-1] == "3" else "FAIL"))
if not (kn and kn[-1] == "3"): good = False
print("  %s: bridge-side parked PCs equal the displayed PCs"
      % ("ok" if rp == pcs else "FAIL"))
# oracle 3 (R41: was a hard-coded PC=5001, which depended on where the escape
# happened to land in the 5-instruction loop and moved with any FW timing change):
# the first R, issued right after S 7, shows the PC of the 12th (last) step line.
rpc = re.search(r"^PC=([0-9A-F]{4}) ", con, re.M)
okr = bool(rpc) and len(pcs) > 11 and int(rpc.group(1), 16) == pcs[11]
print("  %s: R after S 7 shows the PC of the last step line (R PC=%s, line %s)"
      % ("ok" if okr else "FAIL", rpc.group(1) if rpc else "?",
         "%04X" % pcs[11] if len(pcs) > 11 else "?"))
sys.exit(0 if (ok and good and fe and min(fe) >= 1 and rp == pcs and okr) else 1)
PYEOF
[ $? -eq 0 ] || fail=1
n_h=$(grep -ac '^HALTED' "$WORK/F.norm.log")
[ "$n_h" -eq 2 ] && echo "  ok: HALTED reported on both steps in HALT" || { echo "  FAIL: HALTED x$n_h (want 2)"; fail=1; }
check "S line ends with the next instruction (R42): NOP"      '^50[0-9A-F]{2}: 00 .*SP=FFFE +NOP *$'
check "S line ends with the next instruction (R42): JP nn"    '^5004: C3 00 50 57 .*SP=FFFE +JP 5000h *$'
check "HALT parks with PC = HALT + 1"                 '^PC=5011 '
n_qF=$(grep -ac '^?$' "$WORK/F.norm.log")
[ "$n_qF" -eq 3 ] && echo "  ok: S 0, S zz, S 1 2 each answered ?" || { echo "  FAIL: expected 3 '?', got $n_qF"; fail=1; }
n_e1=$(grep -aEc 'SSP_STEP_CTL @ hex\. 0*1201 +ok' "$WORK/F.norm.log")
[ "$n_e1" -eq 3 ] && echo "  ok: STEP_ERR (bit 12) set by a kick while running, MODE=MCYCLE and N=0" \
  || { echo "  FAIL: expected 3 STEP_ERR reads, got $n_e1"; fail=1; }
check "STEP_ERR is read-clear"                         'SSP_STEP_CTL @ hex\. 0*201 +ok'
check "HALT_REASON = 3 after a step re-park"           'SSP_HALT_REASON @ hex\. 0*3 +ok'
absent "no unknown words"                              'not found'
if grep -aq 'p1a-step.*timeout' "$WORK/F.events.log"; then
  echo "  FAIL: a step timed out in the normal session"; fail=1; else echo "  ok: no step timeout"; fi
if grep -aq 'p1a-ERR' "$WORK/F.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part F)"; fail=1; fi

# ---- F2: a keystroke ends a long trace (BREAK).  \x02 = harness eager key.
TAG=F2
{
  printf '\x1d'
  printf 'D 5000\r00\r00\r00\r00\rC3\r00\r50\r.\r'
  printf 'G 5000\r'
  printf '\x1d'
  printf 'S 40\r'
  printf '\x02x'                                   # a key in the middle of the trace
  printf 'R\r'
} | runmodel F2 +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part F2 console (tail) ---"; tail -12 "$WORK/F2.norm.log" | grep -v '^$'
check "BREAK ends the trace"                          '^BREAK'
nk=$(grep -ac 'p1a-step.*kick' "$WORK/F2.events.log")
[ "$nk" -ge 2 ] && [ "$nk" -lt 40 ] && echo "  ok: trace stopped early ($nk of 40 steps)" \
  || { echo "  FAIL: kicks=$nk (want 2..39)"; fail=1; }
check "monitor alive after BREAK: R works"            '^PC=50'

# ---- F4: sovereignty.  The OSD RV-reset hatch (rv_rst_n low) mid-step: the sequence is
# abandoned, the Z80 released, and int_hold must DROP with it -- a dead RV may never leave
# INT masked on a running Z80 (review B8).
# The reset must land inside the hang of the second step, and that moves with every change
# in what the monitor prints: a probe run (no reset) finds when the second step kicks, the
# real run resets 300k clocks after it (the hang lasts 3M, the step timeout 1M).
f4_session() {
  printf '\x1d'
  printf 'D 5000\r00\r00\r00\r00\rC3\r00\r50\r.\r'
  printf 'G 5000\r'
  printf '\x1d'
  printf 'S\r'
  printf 'S\r'                                      # hangs in the re-park (BFM)
}
TAG=F4
f4_session | ALLOW_SILENT=1 runmodel F4p +OM=1 +LINEWAIT=2 +QUIET=150000 +STEPHANG=3 +STEPHANG_CLKS=3000000 +IDLE=6000000
kick2=$(sed -nE 's/^\[p1a-step @([0-9]+)\] kick.*/\1/p' "$WORK/F4p.events.log" | sed -n 2p)
[[ "$kick2" =~ ^[0-9]+$ ]] || { echo "  FAIL: F4 probe: no second step kick"; fail=1; kick2=4000000; }
RVRST_AT=$((kick2 + 300000))
f4_session | ALLOW_SILENT=1 runmodel F4 +OM=1 +LINEWAIT=2 +QUIET=150000 +STEPHANG=3 +STEPHANG_CLKS=3000000 +RVRST +RVRST_AT=$RVRST_AT +IDLE=6000000
python3 - "$WORK/F4.events.log" "$RVRST_AT" <<'PYEOF'
import re, sys
RVRST_AT = int(sys.argv[2])
ev = open(sys.argv[1], errors="replace").read()
ih = [(int(m.group(1)), m.group(2)) for m in
      re.finditer(r"\[p1a-step @(\d+)\] int_hold -> ([01])", ev)]
kicks = len(re.findall(r"p1a-step.*kick", ev))
dn = [t for t, v in ih if v == "0"]
ok_run = (kicks == 2 and 'timeout' not in ev)
ok_drop = bool(ih) and ih[-1][1] == "0" and RVRST_AT <= dn[-1] <= RVRST_AT + 2000
print("  %s: the second step was hung in the re-park (%d kicks, no timeout yet) when the RV reset hit"
      % ("ok" if ok_run else "FAIL", kicks))
print("  %s: int_hold fell with the abort (last fall @%s, RV reset @%d)"
      % ("ok" if ok_drop else "FAIL", dn[-1] if dn else "-", RVRST_AT))
sys.exit(0 if ok_run and ok_drop else 1)
PYEOF
[ $? -eq 0 ] || fail=1

# ---- F3: step timeout.  The BFM stops re-parking after the escape+steps (STEPHANG),
# for 2.2M clocks; the bridge's 1M-clock sim budget expires -> STEP ERR, the request stays
# asserted, and the late park lands afterwards with fresh state.  (R typed while hung does
# not say NOT PARKED: m-parked? polls BUSACK for ~200k iterations, longer than this hang,
# so it simply waits for the late park.)
TAG=F3
{
  printf '\x1d'
  printf 'D 5000\r00\r00\r00\r00\rC3\r00\r50\r.\r'
  printf 'G 5000\r'
  printf '\x1d'
  printf 'S\r'                                      # fine
  printf 'S\r'                                      # the BFM refuses to re-park
  printf 'R\r'                                      # typed while hung: waits, then shows
  printf '\x01'                                     # wait out the hang
  printf 'R\r'                                      # late park landed
  printf 'S\r'                                      # and stepping works again
} | runmodel F3 +OM=1 +LINEWAIT=2 +QUIET=150000 +STEPHANG=3 +STEPHANG_CLKS=2200000 +PAUSE=1200000
echo "--- Part F3 console (tail) ---"; tail -14 "$WORK/F3.norm.log" | grep -v '^$'
check "step timeout reported as STEP ERR"             '^STEP ERR'
n_pcF3=$(grep -ac '^PC=50' "$WORK/F3.norm.log")
[ "$n_pcF3" -eq 2 ] && echo "  ok: the request stayed asserted: R typed while hung and R after the pause both show registers (late park landed)" \
  || { echo "  FAIL: expected 2 R register lines, got $n_pcF3"; fail=1; }
absent "no NOT PARKED (the park was never given up)"    'NOT PARKED'
nt=$(grep -ac 'p1a-step.*timeout' "$WORK/F3.events.log")
[ "$nt" -eq 1 ] && echo "  ok: exactly one step timeout" || { echo "  FAIL: timeouts=$nt (want 1)"; fail=1; }
ns=$(grep -ac 'p1a-step.*regrant' "$WORK/F3.events.log")
[ "$ns" -eq 2 ] && echo "  ok: the first S and the post-recovery S re-parked (2 regrants)" \
  || { echo "  FAIL: regrants=$ns (want 2)"; fail=1; }
fi

if want G; then
# ======================= Part G: physical E / D (M3, R40) ==========================
# MD=1 routes memory kicks to the parked physical client (the lane's mock: sparse
# memory, unwritten byte = a^a>>8^a>>16^A5, page >= 8192 answered done+err).  SDRAM
# window only: E/D 08000000 and up are rejected ? by the monitor, a range that runs
# off the top of the window stops with RD ERR / WR ERR from the client's reject.
TAG=G
{
  printf '\x1d'
  printf 'PHY\r'
  printf 'E 100 4\r'                                 # pattern read
  printf 'D 1000\r11\r22\r.\r'                      # physical deposit
  printf 'E 1000 4\r'                               # 11 22 + pattern
  printf 'E\r'                                      # bare E continues (physical default)
  printf 'E 7FFFFF0 20\r'                           # runs off the top: RD ERR on row 2
  printf 'E 08000000\r'                             # the block-RAM page: ?
  printf 'E 0FFFFFFF\r'                             # ?
  printf 'E 10000000\r'                             # >= 2^28: ?
  printf 'D 08000000\r'                             # ?
  printf 'D 7FFFFFF\r5A\r77\r'                       # last byte ok, then off the end: WR ERR (ends the D)
  printf 'E 7FFFFFF 1\r'                            # the 5A is there
  printf 'LOG\r'
  printf 'E 1000 4\r'                               # logical: the BFM image, not 11 22
  printf 'PHY\r'
  printf 'E 1000 2\r'                               # physical state persisted
  printf 'I 0080\r'                                 # port I/O still fine
  printf 'S\r'                                      # step bytes are the Z80's LOGICAL ones
} | runmodel G +OM=1 +LINEWAIT=2 +QUIET=150000 +PHDELAY=${G_PHDELAY:-0}
echo "--- Part G console ---"; cat "$WORK/G.norm.log"
rowph() { python3 - "$@" <<'PYEOF'
import sys
addr, n = int(sys.argv[1], 16), int(sys.argv[2], 16)
over = {}
for kv in sys.argv[3:]:
    a, v = kv.split("="); over[int(a, 16)] = int(v, 16)
pat = lambda a: ((a & 255) ^ ((a >> 8) & 255) ^ ((a >> 16) & 255) ^ 0xA5)
b = [over.get(a, pat(a)) for a in range(addr, addr + n)]
asc = "".join(chr(x) if 32 <= x <= 126 else "." for x in b)
print("%07X: %s" % (addr, " ".join("%02X" % x for x in b)), end="")
print(" " * (3 * (16 - n)) + "  " + asc)
PYEOF
}
check "physical E: 4 pattern bytes at 0000100"          "^$(rx "$(rowph 100 4)") *\$"
check "physical D shows the pattern byte it replaces"   '^0001000: [0-9A-F]{2} 11 *$'
check "physical D: next address"                        '^0001001: [0-9A-F]{2} 22 *$'
check "physical E reads back the deposit (11 22)"       "^$(rx "$(rowph 1000 4 1000=11 1001=22)") *\$"
check "bare E continues at the next physical address"   "^$(rx "$(rowph 1004 10 1000=11 1001=22)") *\$"
check "E 7FFFFF0 20: first row (last 16 bytes of the window)" "^$(rx "$(rowph 7FFFFF0 10)") *\$"
n_rd=$(grep -ac '^8000000: RD ERR$' "$WORK/G.norm.log")
[ "$n_rd" -eq 1 ] && echo "  ok: reading past the window top stops with RD ERR (client reject)" \
  || { echo "  FAIL: expected 1 RD ERR, got $n_rd"; fail=1; }
n_qG=$(grep -ac '^?$' "$WORK/G.norm.log")
[ "$n_qG" -eq 4 ] && echo "  ok: 4 '?' (E 08000000, E 0FFFFFFF, E 10000000, D 08000000)" \
  || { echo "  FAIL: expected 4 '?', got $n_qG"; fail=1; }
check "D at the last window byte, then off the end"     '^7FFFFFF: [0-9A-F]{2} 5A *$'
check "...the next prompt reads -- (client reject)"     '^8000000: -- 77 *$'
n_wr=$(grep -ac '^WR ERR$' "$WORK/G.norm.log")
[ "$n_wr" -eq 1 ] && echo "  ok: writing past the window top: WR ERR" || { echo "  FAIL: expected 1 WR ERR, got $n_wr"; fail=1; }
check "the last window byte holds the 5A"               '^7FFFFFF: 5A *'
check "LOG: logical E shows the BFM image, not the physical bytes" '^1000: 10 11 12 13 '
check "physical state persists across LOG/PHY"          "^$(rx "$(rowph 1000 2 1000=11 1001=22)") *\$"
check "port I/O works in PHYSICAL"                      '^I 0080 = 8F$'
check "S in PHYSICAL mode shows the Z80's logical bytes (JP \$0100 at the park)" '^0100: C3 00 01 '
absent "no unknown words"                               'not found'
gl=$(grep -aoE 'ph=[0-9]+\([0-9a-f]+,[0-9a-f]+\) phe=[0-9]+' "$WORK/G.info.log" | tail -1)
echo "--- Part G: $gl"
case "$gl" in *phe=3) echo "  ok: exactly 3 client rejects (E row 2, D read, D write at 8000000)";;
  *) echo "  FAIL: expected phe=3, got '$gl'"; fail=1;; esac
if grep -aq 'p1a-ERR' "$WORK/G.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part G)"; fail=1; fi

# ---- G2: a stalled client (refresh-like, 20000 clk per op) still completes
TAG=G2
{
  printf '\x1d'
  printf 'PHY\r'
  printf 'D 2000\r33\r.\r'
  printf 'E 2000 2\r'
} | runmodel G2 +OM=1 +LINEWAIT=2 +QUIET=150000 +PHDELAY=20000
check "stalled physical D/E completes (the deposit reads back)" '^0002000: 33 '
absent "no ERR on a 20000-clk stall"                  'ERR'

# ---- G3: a client that never answers within the bridge watchdog (2^22 clk)
# -> ENGINE_ERR -> RD ERR / --; the monitor stays alive and LOG/E still work
TAG=G3
{
  printf '\x1d'
  printf 'PHY\r'
  printf 'E 2000 1\r'
  printf 'LOG\r'
  printf 'E 100 2\r'
} | runmodel G3 +OM=1 +LINEWAIT=2 +QUIET=150000 +PHDELAY=4400000 +IDLE=12000000
check "bridge watchdog: RD ERR when the client never answers" '^0002000: RD ERR$'
check "monitor alive after the watchdog: logical E works"      '^0100: C3 00 '
fi

if want H; then
# ======================= Part H: U, the shared Z-80 disassembler (R41) =============
# forth/disasm/z80dis.fth through the monitor port (dz@ -> gc@ -> D-30 engine).
# A program is deposited at $1000 (covers a plain opcode, operands, a relative
# jump's computed target, CB, DD, ED and FD pages and the three custom-CPU
# instruction forms), listed, listed again by a bare U (continues), and listed
# in PHYSICAL mode (28-bit address, bytes from the physical client's mock).
TAG=H
{
  printf '\x1d'
  printf '?\r'
  printf 'D 1000\r'
  for b in F3 3E 12 21 34 12 18 02 00 00 C3 00 10 CB 7E DD 36 05 99 \
           ED B0 FD CB 02 06 ED 92 ED C5 ED E1 76 .; do printf '%s\r' $b; done
  printf 'U 1000 e\r'                              # 14 instructions
  printf 'U\r'                                      # continues after the last one
  printf 'U zz\rU 1000 0\rU 1000 1 2\r'             # argument errors -> ?
  printf 'PHY\r'
  printf 'U 100 2\r'                                # physical: 7-digit address
  printf 'LOG\r'
  printf 'U 1000 1\r'                               # logical again
  printf 'G\r'
} | runmodel H +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part H console ---"; cat "$WORK/H.norm.log"
check "help lists U"                                  '^U \[AAAA \[N\]\]  UNASSEMBLE'
check "DI (one byte)"                                 '^1000: F3 +DI *$'
check "LD A, n"                                       '^1001: 3E 12 +LD A, 12h *$'
check "LD HL, nn (little-endian operand)"             '^1003: 21 34 12 +LD HL, 1234h *$'
check "JR shows the computed target address"          '^1006: 18 02 +JR 100Ah *$'
check "NOP"                                           '^1008: 00 +NOP *$'
check "JP nn"                                         '^100A: C3 00 10 +JP 1000h *$'
check "CB page: BIT 7, (HL)"                          '^100D: CB 7E +BIT 7, \(HL\) *$'
check "DD page: LD (IX+d), n (4 bytes, no marker)"    '^100F: DD 36 05 99 +LD \(IX\+05h\), 99h *$'
check "ED page: LDIR"                                 '^1013: ED B0 +LDIR *$'
check "FD CB d op: RLC (IY+d)"                        '^1015: FD CB 02 06 +RLC \(IY\+02h\) *$'
check "custom CPU instruction F_NEXT"                 '^1019: ED 92 +F_NEXT *$'
check "custom CPU instruction PUSHIX BC"              '^101B: ED C5 +PUSHIX BC *$'
check "custom CPU instruction POPIX HL"               '^101D: ED E1 +POPIX HL *$'
check "HALT, the 14th instruction"                    '^101F: 76 +HALT *$'
check "bare U continues after the last listed byte"   '^1020: '
n_qH=$(grep -ac '^?$' "$WORK/H.norm.log")
[ "$n_qH" -eq 3 ] && echo "  ok: 3 '?' replies (U zz, U 1000 0, U 1000 1 2)" \
  || { echo "  FAIL: expected 3 '?' replies, got $n_qH"; fail=1; }
check "PHYSICAL U: 7-digit address, bytes via the physical client" '^0000100: A4 +AND H *$'
check "second physical instruction"                   '^0000101: A5 +AND L *$'
check "LOG restores the logical view"                 '^1000: F3 +DI *$'
absent "no read error in a healthy listing"           'RD ERR'
if grep -aq 'p1a-ERR' "$WORK/H.events.log"; then
  echo "  FAIL: BUSRQ released during an engine cycle (Part H)"; fail=1
fi
fi

if want I; then
# ======================= Part I: cooperative multitasker (R46) =====================
# Mecrisp's multitask.txt (ssp/fw/mecrisp/multitask.fs) in the shipped dictionary, from
# a cold boot, driven at the Forth prompt.  Switches happen in `pause`, which the
# kernel's key and emit waits call.  Checks: `up` and `boot-task` (flash-initialised
# variables) survive the cold boot; a heartbeat task and a task that writes a bridge
# register (the park-watchdog kick) both run alongside the boot task; `singletask`
# stops them; tasks keep running while the monitor sits idle at the prompt and while it
# prints.
TAG=I
{
  printf '\x1d'
  printf 'F\r'
  printf 'up @ boot-task = .\r'                    # cold boot: up points at boot-task
  printf 'boot-task @ @ boot-task = .\r'            # ... in a ring with the service task
  printf 'task: t-beat\r'
  printf 'task: t-dog\r'
  printf '0 variable beats\r'
  printf '0 variable kicks\r'
  printf ': beat& ( -- )  t-beat activate begin 1 beats +! pause again ;\r'
  printf ': dog& ( -- )  t-dog activate begin 1 kicks +! 0 SSP_WDG_PARK_KICK ! pause again ;\r'
  printf ': lap ( -- )  100 0 do pause loop ;\r'
  printf 'multitask\r'
  printf 'beat&\r'
  printf 'dog&\r'
  printf 'beats @ lap beats @ swap - .\r'           # one beat per lap round: 100
  printf 'kicks @ lap kicks @ swap - .\r'           # likewise
  printf 'beats @ 0 > kicks @ 0 > and .\r'          # they ran before (idle waits in key)
  printf 'singletask\r'
  printf 'beats @ lap beats @ swap - .\r'           # frozen: 0
  printf 'kicks @ lap kicks @ swap - .\r'
  printf 'multitask\r'
  printf 'beats @ lap beats @ swap - .\r'           # woken again: 100
  printf 'singletask\r'
} | runmodel I +OM=1 +LINEWAIT=1 +QUIET=150000          # Forth: wait for each line's ok.
echo "--- Part I console (tail) ---"; tail -24 "$WORK/I.norm.log" | grep -v '^$'
check "up = boot-task after a cold boot"              'up @ boot-task = \. +-1 +ok\.'
check "boot-task and one other are the ring"          'boot-task @ @ boot-task = \. +-1 +ok\.'
check "heartbeat task: one beat per pause round"      'beats @ lap beats @ swap - \. +100 +ok\.'
check "watchdog-kick task: one kick per round"        'kicks @ lap kicks @ swap - \. +100 +ok\.'
check "both tasks ran while the monitor idled"        'kicks @ 0 > and \. +-1 +ok\.'
check "singletask freezes the beat task"              'beats @ lap beats @ swap - \. +0 +ok\.'
check "singletask freezes the kick task"              'kicks @ lap kicks @ swap - \. +0 +ok\.'
n_100=$(grep -ac ' 100  ok\.' "$WORK/I.norm.log")
[ "$n_100" -eq 3 ] && echo "  ok: multitask again wakes the tasks (3 laps of 100)" \
  || { echo "  FAIL: laps of 100: $n_100 (want 3)"; fail=1; }
absent "no unknown words"                             'not found'
fi

if want J; then
# ======================= Part J: command matcher + RESET CPU / SYSTEM (R47) ==========
# Routine commands keep their one letter; every command also answers to any unique
# prefix of its name.  RESET (CPU / SYSTEM) is the only serious class: spelled out,
# a target word, never defaulted.  The whole-core reset is the harness's twin of the
# MrZ80.sv ssp_sys_reset latch (p1a_sim_top.v); check_seam.py guards the real wiring.
TAG=J
{
  printf '\x1d'
  printf '?\r'
  printf 'EX 100 4\r'                                # prefix of EXAMINE
  printf 'exam 100 2\r'                              # longer prefix, lower case
  printf 'E100 2\r'                                  # glued form, as before
  printf 'DEP 1000\r11\r.\r'                         # prefix of DEPOSIT
  printf 'EX 1000 2\r'
  printf 'PHYS\r'                                    # prefix of PHYSICAL
  printf 'E 100 2\r'
  printf 'LOGI\r'                                    # prefix of LOGICAL
  printf 'RE\r'                                      # REGISTERS or RESET: candidates
  printf 'RES\r'                                     # RESET not spelled out: candidate
  printf 'RESET\r'                                   # no target: never a default
  printf 'RESET X\r'
  printf 'RESET CPUX\r'
  printf 'RESET S 5\r'                               # junk after the target: nothing happens
  printf 'RXYZ\r'
  printf 'QX\r'                                      # (R50: B is BREAK now)
  printf 'REG\r'
  printf 'MA\r'
  printf 'STE\r'                                      # one step ...
  printf '\r'                                        # ... and bare CR repeats it
  printf 'REG\r'                                     # any other command forgets the repeat ...
  printf '\r'                                        # ... so this bare CR does nothing
  printf 'G\r'
} | runmodel J +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part J console (matcher) ---"; cat "$WORK/J.norm.log"
check "help lists RESET CPU"                          '^RESET CPU    RESET THE Z80 ONLY'
check "help lists RESET SYSTEM"                       '^RESET SYSTEM RESET THE WHOLE CORE'
check "EX = EXAMINE"                                  "^$(rx "$(row 100 4)") *\$"
n_r2=$(grep -ac "^$(rx "$(row 100 2)") *\$" "$WORK/J.norm.log")
[ "$n_r2" -eq 2 ] && echo "  ok: EXAM and glued E100 both examine" \
  || { echo "  FAIL: expected 2 rows of 0100 (exam 100 2, E100 2), got $n_r2"; fail=1; }
check "DEP = DEPOSIT, shows the old byte, takes the new"  '^1000: 10 11 *$'
check "...and advances"                               '^1001: 11 \. *$'
check "EX sees the deposit"                           "^$(rx "$(row 1000 2 1000=11)") *\$"
check "PHYS = PHYSICAL"                               '^PHYSICAL \(SDRAM, 28-BIT\)$'
check "...and E is physical now"                      '^0000100: A4 A5 '
check "LOGI = LOGICAL"                                '^LOGICAL$'
check "RE is ambiguous: both candidates listed"       '^\? RE: REGISTERS RESET$'
check "RES: RESET is a candidate but not run"         '^\? RES: RESET$'
check "bare RESET names its targets"                  '^\? RESET: CPU SYSTEM$'
n_qJ=$(grep -ac '^?$' "$WORK/J.norm.log")
[ "$n_qJ" -eq 5 ] && echo "  ok: 5 plain '?' (RESET X, RESET CPUX, RESET S 5, RXYZ, QX)" \
  || { echo "  FAIL: expected 5 '?', got $n_qJ"; fail=1; }
check "REG = REGISTERS"                               '^PC=[0-9A-F]{4} SP='
check "MA = MAP"                                      '^F0  page '
n_stj=$(grep -aEc '^[0-9A-F]{4}: .*AF=[0-9A-F]{4} BC=' "$WORK/J.norm.log")
[ "$n_stj" -eq 2 ] && echo "  ok: STE steps, bare CR repeats it, and not after another command (2 step lines)" \
  || { echo "  FAIL: expected 2 step lines, got $n_stj"; fail=1; }
absent "no reset was performed by any of the rejected forms"  '(CPU|SYSTEM) RESET( FAILED)?$'
absent "no unknown words"                             'not found'
n_dj=$(grep -ac 'tramp_done' "$WORK/J.events.log")
[ "$n_dj" -eq 0 ] && echo "  ok: no reset-vector injection (nothing launched)" \
  || { echo "  FAIL: expected 0 tramp_done, got $n_dj"; fail=1; }
case "$(grep -aoE 'sysrst=[0-9]+' "$WORK/J.info.log" | tail -1)" in
  sysrst=0) echo "  ok: no system reset requested";;
  *) echo "  FAIL: a system reset was requested"; fail=1;; esac

# ---- J2: RESET CPU (the Z-80 only; same vent + JP $0000 as G 0)
TAG=J2
{
  printf '\x1d'
  printf 'G 300\r'
  printf '\x1d'; printf 'R\r'                       # running the code at 0300
  printf 'RESET c\r'                                # target abbreviated, lower case
  printf '\x1d'; printf 'R\r'                       # ... restarted: the BFM boot vector at 0000 is JP 0100
  printf 'RESET CPU\r'
  printf '\x1d'; printf 'R\r'
  printf 'G\r'
} | runmodel J2 +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part J2 console (RESET CPU) ---"; cat "$WORK/J2.norm.log"
check "R before the reset: PC=0300"                   '^PC=0300 '
n_rc=$(grep -ac '^CPU RESET$' "$WORK/J2.norm.log")
[ "$n_rc" -eq 2 ] && echo "  ok: CPU RESET acknowledged twice (RESET c, RESET CPU)" \
  || { echo "  FAIL: expected 2 'CPU RESET', got $n_rc"; fail=1; }
n_pc0=$(grep -ac '^PC=0100 ' "$WORK/J2.norm.log")
[ "$n_pc0" -eq 2 ] && echo "  ok: the Z-80 restarted at 0000 and ran the boot vector (PC=0100) both times" \
  || { echo "  FAIL: expected 2 'PC=0100' lines, got $n_pc0"; fail=1; }
ev    "RESET CPU: injector armed with target 0000"    'tramp_arm -> 1 target=0000'
ev    "RESET CPU: injector delivered the JP to 0000"  'tramp_done \(guest pc=0000\)'
ev    "RESET CPU writes CTRL = 133 (arm + vent while parked)"  'p1a-ctrl .*CTRL <= 133 '
n_d2=$(grep -ac 'tramp_done' "$WORK/J2.events.log")
[ "$n_d2" -eq 3 ] && echo "  ok: three injections (G 300 and the two resets)" \
  || { echo "  FAIL: expected 3 tramp_done, got $n_d2"; fail=1; }
absent "RESET CPU never asks for a system reset"      'SYSTEM RESET'
case "$(grep -aoE 'sysrst=[0-9]+' "$WORK/J2.info.log" | tail -1)" in
  sysrst=0) echo "  ok: no system reset requested";;
  *) echo "  FAIL: RESET CPU requested a system reset"; fail=1;; esac
absent "no unknown words"                             'not found'

# ---- J3: RESET SYSTEM (whole core; the SSP restarts too and re-enters on the escape)
TAG=J3
{
  printf '\x1d'
  printf 'G 300\r'
  printf '\x1d'; printf 'R\r'                       # running the code at 0300
  printf 'RESET SYSTEM\r'
  printf '\x1d'; printf 'R\r'                       # fresh monitor; the Z-80 booted again (0000: JP 0100)
  printf 'reset s\r'                                # abbreviated, lower case
  printf '\x1d'; printf 'R\r'
  printf 'G\r'
} | runmodel J3 +OM=1 +LINEWAIT=2 +QUIET=450000           # the SSP needs ~365k clocks (stretch + boot)
echo "--- Part J3 console (RESET SYSTEM) ---"; cat "$WORK/J3.norm.log"
n_rs=$(grep -ac '^SYSTEM RESET$' "$WORK/J3.norm.log")
[ "$n_rs" -eq 2 ] && echo "  ok: SYSTEM RESET acknowledged twice" \
  || { echo "  FAIL: expected 2 'SYSTEM RESET', got $n_rs"; fail=1; }
n_bj=$(grep -ac '^MrZ80 SSP MONITOR' "$WORK/J3.norm.log")
[ "$n_bj" -eq 4 ] && echo "  ok: the monitor restarted and came back on each escape (4 banners)" \
  || { echo "  FAIL: expected 4 banners, got $n_bj"; fail=1; }
check "R before: PC=0300"                             '^PC=0300 '
n_pj=$(grep -ac '^PC=0100 ' "$WORK/J3.norm.log")
[ "$n_pj" -eq 2 ] && echo "  ok: the Z-80 rebooted after each system reset (0000: JP 0100)" \
  || { echo "  FAIL: expected 2 'PC=0100' lines, got $n_pj"; fail=1; }
absent "no FAILED message when the reset happens"     'RESET FAILED'
ev    "RESET SYSTEM writes CTRL = 522 (park bits kept + SYS_RST_REQ)" 'p1a-ctrl .*CTRL <= 522 '
n_ej=$(grep -ac 'p1a-sysrst' "$WORK/J3.events.log")
[ "$n_ej" -eq 2 ] && echo "  ok: the whole-core reset latch fired twice" \
  || { echo "  FAIL: expected 2 p1a-sysrst events, got $n_ej"; fail=1; }
case "$(grep -aoE 'sysrst=[0-9]+' "$WORK/J3.info.log" | tail -1)" in
  sysrst=2) echo "  ok: two system resets counted";;
  *) echo "  FAIL: expected sysrst=2"; fail=1;; esac
n_tj=$(grep -ac 'tramp_done' "$WORK/J3.events.log")
[ "$n_tj" -eq 1 ] && echo "  ok: only G 300 injected (a system reset does not vent via the trampoline)" \
  || { echo "  FAIL: expected 1 tramp_done, got $n_tj"; fail=1; }
absent "no unknown words"                             'not found'
if grep -aq 'p1a-ERR' "$WORK/J3.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part J3)"; fail=1; fi

# ---- J4: the request is ignored (SSP inactive / latch absent): the monitor
# withdraws it after 100 ms, says so, and stays usable.  The monitor is deaf for
# those 100 ms (a 5M-clock busy wait), so the harness lines wait for 5.5M quiet
# clocks or the 128-byte RX FIFO would overrun
TAG=J4
{
  printf '\x1d'
  printf 'RESET SYSTEM\r'
  printf 'E 100 2\r'
  printf 'F\r'
  printf 'SSP_CTRL @ hex. cr\r'                     # CTRL: bit 10 withdrawn
} | runmodel J4 +OM=1 +LINEWAIT=2 +QUIET=5500000 +NOSYSRST +IDLE=12000000
echo "--- Part J4 console (request ignored) ---"; cat "$WORK/J4.norm.log"
check "an ignored request is reported after 100 ms"   '^SYSTEM RESET FAILED$'
check "the monitor is still alive afterwards"         '^0100: C3 00 '
check "CTRL bit 10 was withdrawn (CTRL = 00000122)"   '^SSP_CTRL @ hex\. cr +00000122 *$'
case "$(grep -aoE 'sysrst=[0-9]+' "$WORK/J4.info.log" | tail -1)" in
  sysrst=0) echo "  ok: the mock latch never fired";;
  *) echo "  FAIL: sysrst should be 0";  fail=1;; esac
absent "no unknown words"                             'not found'

# ---- J5: STATUS.SYS_RST (bit 22) follows CTRL.SYS_RST_REQ (bit 10), by hand
TAG=J5
{
  printf '\x1d'
  printf 'F\r'
  printf 'SSP_CTRL @ $400 or SSP_CTRL !\r'         # raise the request ...
  printf 'SSP_CTRL @ hex. cr\r'
  printf 'SSP_STATUS @ $400000 and hex. cr\r'         # ... STATUS.SYS_RST follows
  printf 'SSP_CTRL @ $400 invert and SSP_CTRL !\r' # ... and drops again
  printf 'SSP_STATUS @ $400000 and hex. cr\r'
} | runmodel J5 +OM=1 +LINEWAIT=2 +QUIET=150000 +NOSYSRST
echo "--- Part J5 console (CTRL/STATUS bits) ---"; tail -12 "$WORK/J5.norm.log" | grep -v '^$'
check "CTRL reads back bit 10 (CTRL = 00000522)"      '^SSP_CTRL @ hex\. cr +00000522 *$'
check "STATUS.SYS_RST (bit 22) follows"               '^SSP_STATUS @ \$400000 and hex\. cr +00400000 *$'
check "...and drops with it"                          '^SSP_STATUS @ \$400000 and hex\. cr +00000000 *$'
absent "no unknown words"                             'not found'
fi

if want K; then
# ======================= Part K: breakpoints (R50, D-42) ===============================
# The BFM's twin of ssp_bp (z80_bfm.v; the RTL itself is proven on the real T80 and
# MMU by sim/tb_bp.vhd).  The model's MMU read-back gives frame 0 = page 3BBF, so
# logical 0100 = physical EEFC100, 1234 = EEFD234, 1235 = EEFD235.  Code: the boot
# loop JP 0100 at 0100, and at 0600 LD A,(1234) ; LD (1235),A ; JP 0600.
TAG=K
{
  printf '\x1d'
  printf '?\r'
  printf 'B\r'                                       # four slots, all OFF
  printf 'B 0 100\r'                                 # execute (default X)
  printf 'B 4 100\r'                                 # no slot 4 -> ?
  printf 'B 1 1234 r\r'                              # data read (type letters any case)
  printf 'B 2 1235 W\r'                              # data write
  printf 'B 3 1234 Q\r'                              # not a type: a hook word named Q -> ? NO SUCH WORD
  printf 'B 3 12345\r'                               # logical > FFFF -> ?
  printf 'B\r'                                       # three set, one OFF
  printf 'G\r'                                       # steps off 0100, runs, hits 0100 again
  printf 'R\r'
  printf 'BC 0\r'
  printf 'G 600\r'                                   # LD A,(1234): read hit, stops AFTER
  printf 'R\r'
  printf 'G\r'                                       # its step runs LD (1235),A: write hit
  printf 'S\r'                                       # JP 0600
  printf 'S 3\r'                                     # LD A,(1234) hits: the trace ends
  printf 'PHY\r'
  printf 'B 3 EEFC100 XRW\r'                         # physical address, all types
  printf 'LOG\r'
  printf 'B\r'
  printf 'BC\r'                                      # all clear
  printf 'B\r'
  printf 'G\r'                                       # nothing enabled: plain continue
  printf '\x1d'
  printf 'F\r'
  printf 'SSP_BP_HIT @ hex. cr\r'                     # BP_HIT read-clear: 0
  printf 'SSP_BP0 @ hex. cr\r'                     # BP0 cleared
} | runmodel K +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part K console ---"; cat "$WORK/K.norm.log"
check "help lists B"                                  '^B \[N AAAA \[T\] \[WORD\]\] BREAKPOINTS'
n_off=$(grep -ac '^B[0-3] OFF$' "$WORK/K.norm.log")
[ "$n_off" -eq 11 ] && echo "  ok: OFF lines: 4 + 1 + 1 + 1 + 4 (empty, one left, BC 0, slot 0 after PHY, after BC)" \
  || { echo "  FAIL: expected 11 'Bn OFF' lines, got $n_off"; fail=1; }
check "B 0 100: execute slot, logical -> physical"    '^B0 X-- 0100 -> EEFC100$'
check "B 1 1234 r: data read slot"                    '^B1 -R- 1234 -> EEFD234$'
check "B 2 1235 W: data write slot"                   '^B2 --W 1235 -> EEFD235$'
n_qK=$(grep -ac '^?$' "$WORK/K.norm.log")
[ "$n_qK" -eq 2 ] && echo "  ok: 2 '?' (slot 4, address 12345)" \
  || { echo "  FAIL: expected 2 '?', got $n_qK"; fail=1; }
check "type Q is read as a hook word, which does not exist" '^\? NO SUCH WORD$'
check "execute hit: stopped BEFORE 0100"              '^BREAK 0 X @EEFC100 PC=0100$'
check "...R shows PC=0100"                            '^PC=0100 '
check "BC 0 clears slot 0"                            '^B0 OFF$'
check "read hit: stopped AFTER LD A,(1234)"           '^BREAK 1 R @EEFD234 BY 0600 PC=0603$'
check "...R shows PC=0603"                            '^PC=0603 '
check "G's step ran LD (1235),A: write hit, still parked" '^BREAK 2 W @EEFD235 BY 0603 PC=0606$'
check "S steps the JP"                                '^0600: 3A 34 12 32 '
n_sK=$(grep -aEc '^0603: 32 35 12 ' "$WORK/K.norm.log")
[ "$n_sK" -eq 1 ] && echo "  ok: S 3 ended after the step that hit (one 0603 line)" \
  || { echo "  FAIL: expected one '0603:' step line, got $n_sK"; fail=1; }
n_rK=$(grep -ac '^BREAK 1 R @EEFD234 BY 0600 PC=0603$' "$WORK/K.norm.log")
[ "$n_rK" -eq 2 ] && echo "  ok: the read hit reported twice (G 600, then inside S 3)" \
  || { echo "  FAIL: expected 2 read-hit reports, got $n_rK"; fail=1; }
check "PHY: a physical slot with all three types"     '^B3 XRW PHYS EEFC100$'
check "BC clears all"                                 '^CLEARED$'
check "BP_HIT is clear afterwards"                    '^SSP_BP_HIT @ hex\. cr +00000000 *$'
check "BP0 register cleared"                          '^SSP_BP0 @ hex\. cr +00000000 *$'
n_go=$(grep -ac '^GO$' "$WORK/K.norm.log")
[ "$n_go" -eq 2 ] && echo "  ok: GO printed only when the Z80 was really let go (2)" \
  || { echo "  FAIL: expected 2 'GO', got $n_go"; fail=1; }
n_xs=$(grep -aEc 'p1a-bp .*type=001 .*xsup=1' "$WORK/K.events.log")
[ "$n_xs" -eq 0 ] && echo "  ok: no execute hit while a step ran (x_sup)" \
  || { echo "  FAIL: $n_xs execute hits during a step"; fail=1; }
ev    "the hardware reported the execute hit"         'p1a-bp .*slots=0001 type=001 addr=eefc100 pc=0100'
ev    "the hardware reported the write hit"           'p1a-bp .*slots=0100 type=100 addr=eefd235 pc=0603'
absent "no unknown words"                             'not found'
if grep -aq 'p1a-ERR' "$WORK/K.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part K)"; fail=1; fi
fi

# ======================= Part L: the virtual front panel (R51) ========================
# PANEL drives FP_VCTRL / FP_VFRAMEn; the REAL fp_capture (LIVE=0, short bursts) scans
# them and the REAL fp_engine runs the levers against the BFM.  Memory at 1234 is the
# BFM pattern 12^34 = 26 until the panel deposits 5A there.
if want L; then
TAG=L
{
  printf '\x1d'
  printf '?\r'
  printf 'PANEL\r'                                   # nothing plugged in
  printf 'PANEL SW 1\r'                              # -> ? PANEL ON FIRST
  printf 'PANEL ON\r'
  printf 'PANEL F5+ 1234\r'                          # LOAD ADDRESS from S15..S0
  printf 'PANEL F1+\r'                               # EXAMINE: 26 (BFM pattern)
  printf 'PANEL F2+ 5A\r'                            # DEPOSIT S7..S0 at 1234
  printf 'E 1234 1\r'                                # the monitor sees the panel's byte
  printf 'PANEL F1-\r'                               # EXAMINE NEXT: 1235 = 27
  printf 'PANEL ADDRESS 1236\r'                      # the levers by name: F5+
  printf 'PANEL EXAMINE\r'                           # F1+: 12^36 = 24
  printf 'PANEL DEPNEXT 5B\r'                        # F2-: 1237 <- 5B
  printf 'PANEL EXNEXT\r'                            # F1-: 1238 = 2A
  printf 'PANEL DEPOSIT 5C\r'                        # F2+: 1238 <- 5C
  printf 'PANEL PORT 10\r'                           # F5-: PR = 10
  printf 'PANEL INPUT\r'                             # F3+
  printf 'PANEL INNEXT\r'                            # F3-: PR = 11
  printf 'PANEL OUTPUT 77\r'                         # F4+
  printf 'PANEL OUTNEXT 78\r'                        # F4-: PR = 12
  printf 'PANEL MMUEX\r'                             # F9+ (frame S1:S0 = 0)
  printf 'PANEL STEPCYC\r'                           # F8-: refused
  printf 'PANEL RESET\r'                             # -> ? RESET: CPU SYSTEM
  printf 'PANEL SW C0DE1234\r'
  printf 'PANEL ENC 3\r'
  printf 'PANEL ENC -1\r'
  printf 'PANEL PUSH\r'                              # commits cursor 02
  printf 'PANEL F8+\r'                               # STEP one instruction
  printf 'PANEL F8-\r'                               # STEP CYCLE: shelved -> REJECTED
  printf 'PANEL STEP\r'                              # F8+ by name
  printf 'PANEL STOP\r'                              # F7- by name (already parked)
  printf 'PANEL ST\r'                                # names are exact -> ?
  printf 'PANEL FA+\r'                               # no lever 10 -> ?
  printf 'PANEL F1*\r'                               # -> ?
  printf 'PANEL BOGUS\r'                             # -> ?
  printf 'PANEL ESC\r'                               # monitor off ~dead-man, back
  printf '\x01'                                      # (silent while off: hold the input)
  printf 'PANEL RUN\r'                               # F7+ by name: the console goes to the Z80
  printf '\x01'
  printf '\x1d'
  printf 'PANEL OFF\r'
  printf 'F\r'
  printf 'SSP_FP_SCAN @ $70000 and hex. cr\r'          # FP_SCAN: VIRTUAL/PRESENT/VALID now 0
} | runmodel L +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part L console ---"; cat "$WORK/L.norm.log"
check "help lists PANEL"                              '^PANEL \[ON\|OFF\]'
check "help lists the lever names"                   '^  RUN STOP STEP STEPCYC MMUEX MMUDEP '
check "status with nothing plugged in"               '^VIRTUAL OFF ABSENT  SW=00000000 LEVERS=00000 ENC=00$'
check "switch commands need PANEL ON"                '^\? PANEL ON FIRST$'
check "PANEL ON: present, all switches off"          '^VIRTUAL ON  PRESENT SW=00000000 LEVERS=00000 ENC=00$'
check "F5+ LOAD ADDRESS from the toggles"            '^F5\+ LOAD ADDRESS DONE AR=1234 '
check "F1+ EXAMINE reads the BFM byte"               '^F1\+ EXAMINE DONE AR=1234 DR=26 '
check "F2+ DEPOSIT writes S7..S0"                    '^F2\+ DEPOSIT DONE AR=1234 DR=5A '
check "...the monitor's E sees it"                   '^1234: 5A '
check "F1- EXAMINE NEXT"                             '^F1- EXAMINE NEXT DONE AR=1235 DR=27 '
check "ADDRESS = F5+"                                 '^F5\+ LOAD ADDRESS DONE AR=1236 '
check "EXAMINE = F1+"                                 '^F1\+ EXAMINE DONE AR=1236 DR=24 '
check "DEPNEXT = F2-"                                 '^F2- DEPOSIT NEXT DONE AR=1237 DR=5B '
check "EXNEXT = F1-"                                  '^F1- EXAMINE NEXT DONE AR=1238 DR=2A '
check "DEPOSIT = F2+"                                 '^F2\+ DEPOSIT DONE AR=1238 DR=5C '
check "PORT = F5-"                                    '^F5- LOAD PORT DONE .* PR=10$'
check "INPUT = F3+"                                   '^F3\+ PORT READ DONE .* PR=10$'
check "INNEXT = F3-"                                  '^F3- PORT READ NEXT DONE .* PR=11$'
check "OUTPUT = F4+"                                  '^F4\+ PORT WRITE DONE .* DR=77 PR=11$'
check "OUTNEXT = F4-"                                 '^F4- PORT WRITE NEXT DONE .* DR=78 PR=12$'
check "MMUEX = F9+"                                   '^F9\+ MMU EXAMINE DONE '
n_cL=$(grep -aEc '^F8- STEP CYCLE REJECTED ' "$WORK/L.norm.log")
[ "$n_cL" -eq 2 ] && echo "  ok: STEPCYC = F8- (two STEP CYCLE REJECTED lines)" \
  || { echo "  FAIL: expected 2 'F8- STEP CYCLE REJECTED', got $n_cL"; fail=1; }
check "RESET without CPU/SYSTEM asks"                 '^\? RESET: CPU SYSTEM$'
check "PANEL SW sets the toggles"                    '^VIRTUAL ON  PRESENT SW=C0DE1234 '
check "ENC 3: three detents clockwise"               '^ENC=03$'
check "ENC -1: one back"                             '^ENC=02$'
check "PUSH commits the cursor"                      '^COMMIT 02 +ENC=02$'
check "F8+ STEP"                                     '^F8\+ STEP DONE '
check "F8- STEP CYCLE is refused (shelved)"          '^F8- STEP CYCLE REJECTED '
n_sL=$(grep -aEc '^F8\+ STEP DONE ' "$WORK/L.norm.log")
[ "$n_sL" -eq 2 ] && echo "  ok: STEP = F8+ (two STEP DONE lines)" \
  || { echo "  FAIL: expected 2 'F8+ STEP DONE', got $n_sL"; fail=1; }
check "STOP = F7-"                                  '^F7- STOP DONE '
n_qL=$(grep -ac '^?$' "$WORK/L.norm.log")
[ "$n_qL" -eq 4 ] && echo "  ok: 4 '?' (FA+, F1*, ST, BOGUS)" \
  || { echo "  FAIL: expected 4 '?', got $n_qL"; fail=1; }
check "ESC: monitor off"                             '^ESCAPE: MONITOR OFF'
check "...and back after the dead-man"               '^ESCAPE OFF$'
check "RUN (= F7+) hands the console back"           '^F7\+ '
n_bL=$(grep -ac 'MrZ80 SSP MONITOR' "$WORK/L.norm.log")
[ "$n_bL" -eq 2 ] && echo "  ok: two banners (start, escape after RUN)" \
  || { echo "  FAIL: expected 2 banners, got $n_bL"; fail=1; }
check "PANEL OFF"                                    '^VIRTUAL OFF ABSENT '
check "FP_SCAN flags clear after OFF"                '^SSP_FP_SCAN @ [$]70000 and hex\. cr +00000000 *$'
ev    "the switch interface saw the board"           'p1a-fp .*present -> 1'
ev    "...the encoder commit"                        'p1a-fp .*enc commit 02'
ev    "...the escape toggle"                         'p1a-fp .*esc -> 1'
absent "no unknown words"                            'not found'
if grep -aq 'p1a-ERR' "$WORK/L.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part L)"; fail=1; fi
fi

# ======================= Part M: the instruction history, T =============================
# ssp_hist is fed by the BFM's instruction-start pulses (the RTL event stream is proven on
# the real T80 by sim/tb_bp.vhd, the buffer by sim/ssp/tb_hist.v).  Built-in code: the
# boot loop JP 0100 at 0100, and at 0600  LD A,(1234) ; LD (1235),A ; JP 0600.  The model
# maps frame 0 to physical EEFC000 (block-RAM side, so the bytes are read logically).
# The BFM models only A (LD A,(1234) loads 12^34 = 26) and SP (FFFE) of the registers.
if want M; then
TAG=M
{
  printf '\x1d'
  printf '?\r'
  printf 'T CLEAR\r'                                # empty, still recording
  printf 'T\r'                                      # -> HISTORY EMPTY
  printf 'G 600\r'                                  # the three-instruction loop runs
  printf '\x1d'
  printf 'T 6\r'                                    # six entries, oldest first
  printf 'T 3 R\r'                                  # three entries, each with its registers
  printf 'T R\r'                                    # default count, with registers
  printf 'T 2R\r'                                   # R glued to the count -> ?
  printf 'T 1\r'                                    # just the newest
  printf 'T 0\r'                                    # -> ?
  printf 'T ZZ\r'                                   # -> ?
  printf 'T 1 2\r'                                  # -> ?
  printf 'T CLEAR 1\r'                              # junk after a word -> ?
  printf 'T OFF\r'                                  # stop recording ...
  printf 'T CLEAR\r'                                # ... empty (stays off)
  printf 'G 100\r'                                  # JP $ runs with recording off
  printf '\x1d'
  printf 'T\r'                                      # -> HISTORY EMPTY (nothing recorded)
  printf 'T ON\r'
  printf 'G 100\r'                                  # the boot loop: one entry, repeated
  printf '\x1d'
  printf 'T 5\r'                                    # clamps to the one entry
  printf 'T10\r'                                    # glued form: $10 entries (one exists)
  printf 'T CLEAR\r'
  printf 'G 600\r'                                  # fill the history well past 1024 entries
  printf '\x1d'
  printf 'F\r'
  printf '$3FF SSP_HIST_IDX ! SSP_HIST_ENT1 @ hex. cr\r'   # entry 1023: the last with registers (REGS, REP 1)
  printf '$400 SSP_HIST_IDX ! SSP_HIST_ENT1 @ hex. cr\r'   # entry 1024: its address, no registers
  printf '$400 SSP_HIST_IDX ! SSP_HIST_ENT0 @ $0FFFFFFF and $3FFF and hex. cr\r'  # ... and its address is there
  printf 'SSP_HIST_STAT @ $3E00000 and hex. cr\r'       # HIST_STAT.LOG2RDEPTH = 10
  printf '0 SSP_HIST_IDX ! SSP_HIST_ENT2 @ hex. cr\r'      # newest entry: ENT2 = A F B C
  printf 'SSP_HIST_CTL @ hex. cr\r'                    # HIST_CTL: EN (recording back on after T)
  printf 'SSP_HIST_STAT @ $1F0000 and hex. cr\r'        # HIST_STAT.LOG2DEPTH = 12
} | runmodel M +OM=1 +LINEWAIT=2 +QUIET=600000
echo "--- Part M console ---"; cat "$WORK/M.norm.log"
check "help lists T"                                  '^T \[N\] \[R\]  '
check "help lists T CLEAR|ON|OFF"                     '^T CLEAR[|]ON[|]OFF '
check "T CLEAR: recording, empty, registers kept for 0400" '^HISTORY ON  ENTRIES=0000 OF 1000 REGS=0400$'
check "T on an empty history"                         '^HISTORY EMPTY$'
n_tM=$(grep -aEc '^000[0-5] 0(600|603|606) EEFC60[036]  ' "$WORK/M.norm.log")
[ "$n_tM" -ge 6 ] && echo "  ok: T 6 lists six entries on the loop's addresses" \
  || { echo "  FAIL: expected 6 loop lines in T 6, got $n_tM"; fail=1; }
check "oldest first: the back-count runs 0005 .. 0000" '^0005 0(600|603|606) '
check "...ending at 0000"                             '^0000 0(600|603|606) '
check "LD A,(1234) at 0600 with its bytes"            '^000[0-9A-F] 0600 EEFC600  3A 34 12 +LD A, [(]1234h[)]'
check "LD (1235),A at 0603"                           '^000[0-9A-F] 0603 EEFC603  32 35 12 +LD [(]1235h[)], A'
check "JP 0600 at 0606"                               '^000[0-9A-F] 0606 EEFC606  C3 00 06 +JP 0600h'
n_t1=$(grep -aEc '^0000 0(600|603|606) ' "$WORK/M.norm.log")
[ "$n_t1" -eq 4 ] && echo "  ok: T 6, T 3 R, T R and T 1 each end at 0000 (four such lines)" \
  || { echo "  FAIL: expected 4 lines at back-count 0000 before the JP loop, got $n_t1"; fail=1; }
n_qM=$(grep -ac '^?$' "$WORK/M.norm.log")
[ "$n_qM" -eq 5 ] && echo "  ok: 5 '?' (T 2R, T 0, T ZZ, T 1 2, T CLEAR 1)" \
  || { echo "  FAIL: expected 5 '?', got $n_qM"; fail=1; }
check "T OFF"                                         '^HISTORY OFF ENTRIES=[0-9A-F]{4} OF 1000 REGS=0400$'
check "T CLEAR while off stays off"                   '^HISTORY OFF ENTRIES=0000 OF 1000 REGS=0400$'
n_eM=$(grep -aEc '^HISTORY EMPTY$' "$WORK/M.norm.log")
[ "$n_eM" -eq 2 ] && echo "  ok: nothing recorded while recording was off (2nd HISTORY EMPTY)" \
  || { echo "  FAIL: expected 2 'HISTORY EMPTY', got $n_eM"; fail=1; }
check "T ON"                                          '^HISTORY ON  ENTRIES=0000 OF 1000 REGS=0400$'
n_rM=$(grep -aEc '^     A=26 F=00 BC=0000 DE=0000 HL=0000 SP=FFFE IX=0000 IY=0000$' "$WORK/M.norm.log")
[ "$n_rM" -eq 19 ] && echo "  ok: T 3 R and T R: a register line under each of 3 + 16 entries" \
  || { echo "  FAIL: expected 19 register lines (3 + 16), got $n_rM"; fail=1; }
n_noR=$(grep -aEc '^     A=' "$WORK/M.norm.log")
[ "$n_noR" -eq 19 ] && echo "  ok: plain T prints no register lines (19 in all)" \
  || { echo "  FAIL: expected 19 register lines in all, got $n_noR"; fail=1; }
check "a self-loop is one entry with its count"       '^0000 0100 EEFC100  C3 00 01 +JP 0100h +X1023 *$'
n_jM=$(grep -aEc '^0000 0100 EEFC100  C3 00 01 +JP 0100h +X1023' "$WORK/M.norm.log")
[ "$n_jM" -eq 2 ] && echo "  ok: T 5 and T10 both clamp to the single entry (2 lines)" \
  || { echo "  FAIL: expected 2 loop-entry lines, got $n_jM"; fail=1; }
check "HIST_CTL reads EN (reset 1, on again)"         '^SSP_HIST_CTL @ hex\. cr +00000001 *$'
check "HIST_STAT.LOG2DEPTH = 12 (4096 entries)"       '^SSP_HIST_STAT @ [$]1F0000 and hex\. cr +000C0000 *$'
check "entry 1023 has registers (REGS, REP 1)"         '^[$]3FF SSP_HIST_IDX ! SSP_HIST_ENT1 @ hex\. cr +00000401 *$'
check "entry 1024 has none"                           '^[$]400 SSP_HIST_IDX ! SSP_HIST_ENT1 @ hex\. cr +00000001 *$'
check "...but its address is there"                   '^[$]400 SSP_HIST_IDX ! SSP_HIST_ENT0 @ .*hex\. cr +0000060[036] *$'
check "HIST_STAT.LOG2RDEPTH = 10 (1024 entries)"      '^SSP_HIST_STAT @ [$]3E00000 and hex\. cr +01400000 *$'
check "newest entry: A = 26, F = 00 in ENT2"          '^0 SSP_HIST_IDX ! SSP_HIST_ENT2 @ hex\. cr +26000000 *$'
absent "no unknown words"                             'not found'
if grep -aq 'p1a-ERR' "$WORK/M.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part M)"; fail=1; fi
fi

# ======================= Part N: breakpoint hooks (B n aaaa [t] WORD) ===================
# A hooked slot parks the Z80 WITHOUT taking its console (BP_HOOK), the monitor runs the
# word and lets the Z80 go.  Hooks that end the run call BP-STOP (the ^] escape is not
# recognised while the Z80 is parked, so a hot hook cannot be interrupted by it).  Same
# image as Part K: JP 0100 at 0100; at 0600 LD A,(1234) ; LD (1235),A ; JP 0600.
if want N; then
TAG=N
{
  printf '\x1d'
  printf 'F\r'
  printf '0 variable hits\r'
  printf '0 variable vn\r0 variable vt\r0 variable va\r0 variable vp\r0 variable vb\r'
  printf ': tal 2drop 2drop drop 1 hits +! hits @ 20 = if bp-stop then ;\r'
  printf '\x01\x01\x01\x01'                              # a colon definition compiles slowly
  printf ': cnt 2drop 2drop drop 1 hits +! ;\r'
  printf '\x01\x01\x01\x01'                              # a colon definition compiles slowly
  printf ': rec vb ! vp ! va ! vt ! vn ! 1 hits +! hits @ 3 = if bp-stop then ;\r'
  printf '\x01\x01\x01\x01'                              # a colon definition compiles slowly
  printf ': one 2drop 2drop drop bp-stop ;\r'
  printf '\x01\x01\x01\x01'                              # a colon definition compiles slowly
  printf 'mon\r'
  printf 'B 1 1234 R nosuch\r'                       # unknown word -> ? NO SUCH WORD
  printf 'B 0 100 X tal\r'                           # hook on an execute slot
  printf 'B 1 1234 R rec\r'                          # hook on a data slot (type then word)
  printf 'B 2 1235 one\r'                            # word alone: type defaults to X
  printf 'B\r'
  printf 'BC 2\r'
  printf 'G\r'                                       # 20 hits of slot 0, then tal calls BP-STOP
  printf '\x01\x01\x01'
  printf 'R\r'                                       # the operator has the console again
  printf 'F\r'
  printf 'hits @ . cr\r'                             # 20
  printf 'SSP_BP_HOOK @ hex. cr\r'                     # BP_HOOK: slots 0 and 1
  printf '0 hits !\r'
  printf 'mon\r'
  printf 'BC 0\r'
  printf 'G 600\r'                                   # LD A,(1234): slot 1 hook, 3 hits, stop
  printf '\x01\x01\x01'
  printf 'F\r'
  printf 'hits @ . cr\r'                             # 3
  printf 'vn @ . cr\r'                               # slot 1
  printf 'vt @ . cr\r'                               # BP-R = 2
  printf 'va @ hex. cr\r'                            # EEFD234
  printf 'vp @ hex. cr\r'                            # PC = 0603 (next instruction)
  printf 'vb @ hex. cr\r'                            # BY = 0600
  printf 'mon\r'
  printf 'BC 1\r'
  printf 'B 2 1235 W one\r'
  printf 'G\r'                                       # G steps LD (1235),A: hook BP-STOPs
  printf 'B\r'
  printf 'BC 2\r'
  printf 'F\r'
  printf '0 hits !\r'
  printf 'mon\r'
  printf 'B 1 1234 R cnt\r'                          # a hook slot and an interactive slot
  printf 'B 3 1234 R\r'                              # on the same address
  printf 'G 600\r'
  printf '\x01\x01\x01'
  printf 'F\r'
  printf 'hits @ . cr\r'                             # 1: the hook ran before the report
  printf 'mon\r'
  printf 'BC\r'
  printf 'F\r'
  printf 'SSP_BP_HOOK @ hex. cr\r'                     # BP_HOOK clear
} | runmodel N +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part N console ---"; cat "$WORK/N.norm.log"
check "unknown hook word"                             '^\? NO SUCH WORD$'
check "listing shows the hook word"                   '^B0 X-- 0100 -> EEFC100  HOOK tal$'
check "type then word"                                '^B1 -R- 1234 -> EEFD234  HOOK rec$'
check "word alone: execute slot"                      '^B2 X-- 1235 -> EEFD235  HOOK one$'
check "BC clears slot 2's hook"                       '^B2 OFF$'
check "20 hits ran the hook; BP-STOP stopped on the 20th" '^BREAK 0 X @EEFC100 PC=0100$'
check "hits = 20"                                     '^hits @ \. cr +20 *$'
check "BP_HOOK = slots 0 and 1"                       '^SSP_BP_HOOK @ hex\. cr +00000003 *$'
check "data hook: BREAK after the 3rd read"           '^BREAK 1 R @EEFD234 BY 0600 PC=0603$'
check "hits = 3"                                      '^hits @ \. cr +3 *$'
check "context: slot"                                 '^vn @ \. cr +1 *$'
check "context: type is BP-R"                         '^vt @ \. cr +2 *$'
check "context: physical address"                     '^va @ hex\. cr +0EEFD234 *$'
check "context: PC"                                   '^vp @ hex\. cr +00000603 *$'
check "context: BY"                                   '^vb @ hex\. cr +00000600 *$'
check "G's own step hit a hooked write slot"          '^BREAK 2 W @EEFD235 BY 0603 PC=0606$'
check "interactive slot beside a hook slot: reported" '^BREAK 3 R @EEFD234 BY 0600 PC=0603$'
check "...and the hook slot's word ran first"         '^hits @ \. cr +1 *$'
check "BC clears BP_HOOK"                             '^SSP_BP_HOOK @ hex\. cr +00000000 *$'
n_brN=$(grep -ac '^BREAK ' "$WORK/N.norm.log")
[ "$n_brN" -eq 4 ] && echo "  ok: 4 BREAK lines (the 20 + 3 + 1 quiet hook hits printed nothing)" \
  || { echo "  FAIL: expected 4 BREAK lines, got $n_brN"; fail=1; }
n_goN=$(grep -ac '^GO$' "$WORK/N.norm.log")
n_g6N=$(grep -ac '^GO 0600$' "$WORK/N.norm.log")
[ "$n_goN" -eq 1 ] && [ "$n_g6N" -eq 2 ] \
  && echo "  ok: GO only for the operator's own G (1 plain, 2 G 600); hook releases print nothing" \
  || { echo "  FAIL: expected 1 'GO' and 2 'GO 0600', got $n_goN and $n_g6N"; fail=1; }
n_x0=$(grep -aEc 'p1a-bp .*slots=0001 type=001 addr=eefc100' "$WORK/N.events.log")
[ "$n_x0" -eq 20 ] && echo "  ok: the hardware saw exactly 20 execute hits of slot 0" \
  || { echo "  FAIL: expected 20 execute hits, got $n_x0"; fail=1; }
absent "no unknown words"                             'not found'
if grep -aq 'p1a-ERR' "$WORK/N.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part N)"; fail=1; fi
fi

# ---- Part O: OSD source file -> SDRAM (ssp_filedl) -> Forth loader -------------
# The file arrives while the guest runs (it is paused, not reset); block 0 is
# NUL-terminated lines, block 1 classic 64-column rows.
if want O; then
echo "--- Part O: source file load"
python3 - "$WORK" <<'PYEOF'
import sys
text = b': sq dup * ;\r\n\\ comment\r\n7 sq .\r\n'
rows = [': cube dup sq * ;', '3 cube .']
data = text.ljust(1024, b'\0') + b''.join(r.ljust(64).encode() for r in rows)
open(sys.argv[1] + '/file.hex', 'w').write(''.join('%02x\n' % b for b in data))
open(sys.argv[1] + '/file.len', 'w').write(str(len(data)))
PYEOF
TAG=O
{ printf '\x01\x1d\x01F\rfile-info\r0 loadt\r1 load\rmon\rE 0 3\r'; } \
  | runmodel O +OM=1 +LINEWAIT=1 +FILE="$WORK/file.hex" +FILE_LEN="$(cat "$WORK/file.len")" +FILE_AT=200000
ev    "file arrived whole"              '^\[p1a-file @[0-9]+\] end len=1152'
check "file-info"                       'SIZE 1152 +BLOCKS 2 +GEN 1'
check "delimited text compiled and ran" '49  ?ok\.'
check "classic block compiled and ran"  '27  ?ok\.'
check "monitor still works afterwards"  '^0000: C3 00 01'
absent "no loader errors"               'FAILED|STOPPED|not found|NOT PARKED'
fi

# ---- Part P: autoload.  The file arrives while the guest owns the console; the
# monitor loads block 0 by itself, and the words are there after the escape.
if want P; then
echo "--- Part P: autoload"
python3 - "$WORK" <<'PYEOF'
import sys
data = b'\\ index\r\n: auto-t 6 7 * ;\r\n'
open(sys.argv[1] + '/auto.hex', 'w').write(''.join('%02x\n' % b for b in data))
open(sys.argv[1] + '/auto.len', 'w').write(str(len(data)))
PYEOF
TAG=P
{ printf '\x01\x01\x01\x01\x01\x1d\x01F\rauto-t .\r'; } \
  | runmodel P +OM=1 +LINEWAIT=1 +AUTOLOAD +FILE="$WORK/auto.hex" \
      +FILE_LEN="$(cat "$WORK/auto.len")" +FILE_AT=2000000
check "autoloaded word is there"    '42  ?ok\.'
absent "no failure reported"        'AUTOLOAD FAILED|not found'
fi

# ---- Part Q: autoload while the monitor sits idle at its prompt ----------------
# The file arrives after the escape; waiting there must not starve WDG_PARK.
if want Q; then
echo "--- Part Q: autoload at the prompt"
TAG=Q
{ printf '\x1d'; printf '\x01%.0s' $(seq 60); printf 'F\rauto-t .\r'; } \
  | runmodel Q +OM=1 +LINEWAIT=1 +AUTOLOAD +FILE="$WORK/auto.hex" \
      +FILE_LEN="$(cat "$WORK/auto.len")" +FILE_AT=8000000
check "loaded at the prompt, word is there" '42  ?ok\.'
absent "no failure reported"        'AUTOLOAD FAILED|not found|NOT PARKED'
ev    "file arrived after the banner" '^\[p1a-file @8000000\] start'
if grep -aq 'WDG_PARK expired' "$WORK/Q.events.log"; then
  echo "  FAIL: WDG_PARK expired while autoload waited at the prompt"; fail=1
else echo "  ok: WDG_PARK never expired"; fi
fi

# ---- Part R: R name value -- set Z80 registers (D-48) ----------------------------
# The first set settles the park (one injected NOP; PC and R put back), every set
# is a whole-vector load (REG_CTL.LOAD).  Then argument errors, a PC change that G
# resumes at, and a HALTed CPU that a PC change takes out of HALT.
if want R; then
TAG=R
{
  printf '\x1d'
  printf 'R\r'
  printf 'R BC 1234\r'
  printf 'R AF 12FE\r'
  printf "R hl' beef\r"
  printf 'R B 99\r'
  printf 'R IX A1B2\rR IY C3D4\rR SP 8000\rR I 3F\rR R 7F\rR IM 2\rR IFF 3\r'
  printf "R DE' 5566\r"
  printf 'R ZZ 1\rR BC 12345\rR IM 3\rR PC\rR PC 1 2\r'   # five errors -> ?
  printf 'R PC 0300\r'
  printf 'G\r'
  printf '\x1d'; printf 'R\r'                       # resumed at 0300, values kept
  printf 'D 5000\r76\r.\r'                          # HALT at 5000
  printf 'G 5000\r'
  printf '\x1d'; printf 'R\r'                       # halted: *HALT*, PC=5001
  printf 'R PC 0200\r'                              # leaves HALT
  printf 'G\r'
  printf '\x1d'; printf 'R\r'
  printf '?\r'                                      # help names the new form
} | runmodel R +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part R console ---"; cat "$WORK/R.norm.log"
check "help lists R NAME VAL"                  '^R \[NAME VAL\]'
check "R before: the BFM's reset values"       '^PC=0100 SP=FFFE AF=005A BC=0000 '
check "R BC: set, PC put back after the settle" '^PC=0100 SP=FFFE AF=005A BC=1234 '
check "R AF: A high byte, F low byte"          '^PC=0100 SP=FFFE AF=12FE BC=1234 '
check "R HL' (lower case): shadow HL"          "HL'=BEEF *\$"
check "R B: high byte of BC only"              '^PC=0100 SP=FFFE AF=12FE BC=9934 '
check "every field after the sets"             '^PC=0100 SP=8000 AF=12FE BC=9934 DE=0000 HL=0000 *$'
check "IX IY and the shadow set"               "^IX=A1B2 IY=C3D4 AF'=FF00 BC'=0000 DE'=5566 HL'=BEEF *\$"
check "I R IM IFF (R stays while parked)"      '^I=3F R=7F IM=2 IFF=3 *$'
n_qR=$(grep -ac '^?$' "$WORK/R.norm.log")
[ "$n_qR" -eq 5 ] && echo "  ok: five '?' (unknown name, too wide, IM 3, no value, extra token)" \
  || { echo "  FAIL: expected 5 '?' replies, got $n_qR"; fail=1; }
check "R PC: shown at once"                    '^PC=0300 SP=8000 AF=12FE BC=9934 '
n_pc3=$(grep -ac '^PC=0300 ' "$WORK/R.norm.log")
[ "$n_pc3" -eq 2 ] && echo "  ok: G resumed at the new PC (PC=0300 again after the escape)" \
  || { echo "  FAIL: expected two PC=0300 lines, got $n_pc3"; fail=1; }
check "halted: R shows *HALT* and PC=HALT+1"    '^PC=5001 '
n_halt=$(grep -ac '^\*HALT\* *$' "$WORK/R.norm.log")
[ "$n_halt" -eq 1 ] && echo "  ok: *HALT* once (the PC set left HALT)" \
  || { echo "  FAIL: expected one *HALT* line, got $n_halt"; fail=1; }
n_pc2=$(grep -ac '^PC=0200 ' "$WORK/R.norm.log")
[ "$n_pc2" -eq 2 ] && echo "  ok: out of HALT, G ran from 0200 (PC=0200 twice)" \
  || { echo "  FAIL: expected two PC=0200 lines, got $n_pc2"; fail=1; }
absent "no refused register write"            'REG ERR|NOT PARKED|not found'
if grep -aq 'p1a-ERR' "$WORK/R.events.log"; then
  echo "  FAIL: BUSRQ released during an engine cycle (Part R)"; fail=1
fi
fi

# ---- Part S: performance counters at the prompt and from breakpoint hooks ----------
# z80_bfm.v adds 1000 * (i + 1) to counter i at each latch, so every measurement gives
# just that.  Same loop at 0600 as in Part N.
if want S; then
TAG=S
{
  printf '\x1d'
  printf 'F\r'
  printf 'platform . cr\r'                           # 132
  printf 'perf? . cr\r'                              # -1
  printf 'perf-start perf-stop\r'
  printf '\x01'
  printf '8 perf@ ud. cr\r'                          # 9000
  printf 'perf-start perf-start perf-delta 0 perf@ ud. cr\r'     # the later start counts
  printf 'perf-reset perf-delta 0 perf@ ud. cr\r'   # less than at the start: 0
  printf 'perf-clear depth . cr\r'
  printf ': fin bp-perf-lap pf-runs @ 5 = if bp-stop then ;\r'
  printf '\x01\x01\x01\x01'
  printf 'mon\r'
  printf 'B 0 600 bp-perf-start\r'
  printf 'B 1 603 fin\r'
  printf 'G 600\r'                                  # five times round the loop
  printf '\x01\x01\x01\x01\x01\x01\x01\x01\x01\x01'
  printf 'F\r'
  printf '.perf-laps\r'
  printf '\x01'
  printf 'mon\r'
  printf 'BC 1\r'
  printf 'B 1 603 bp-perf-break\r'
  printf 'G\r'                                      # once more, printed, stopped
  printf '\x01\x01\x01'
  printf 'BC\r'
  printf 'E D9 1\r'
} | runmodel S +OM=1 +LINEWAIT=2 +QUIET=150000
echo "--- Part S console ---"; cat "$WORK/S.norm.log"
check "PLATFORM"                           '^platform \. cr +132 *$'
check "PERF?"                              '^perf\? \. cr +-1 *$'
check "PERF-STOP: a counter below 2^32"    '^Cache read hits +1000 +33\.3%$'
check "PERF-STOP: the last counter"        '^Interrupts +12000$'
check "PERF@"                              '^8 perf@ ud\. cr +9000 *$'
check "the later PERF-START counts"        '^perf-start perf-start perf-delta 0 perf@ ud\. cr +1000 *$'
check "counters reset meanwhile: 0"        '^perf-reset perf-delta 0 perf@ ud\. cr +0 *$'
check "nothing left on the stack"          '^perf-clear depth \. cr +0 *$'
check "hooks: stopped after five runs"     '^BREAK 1 X @EEFC603 PC=0603$'
check "PERF-LAP: five runs"                '^5 runs +average +least +most$'
check "PERF-LAP: all the same"             '^T-states +5000 +5000 +5000$'
n_rep=$(grep -aEc '^50 MHz clocks +10000$' "$WORK/S.norm.log")
n_brS=$(grep -aEc '^BREAK 1 X @EEFC603' "$WORK/S.norm.log")
[ "$n_rep" -eq 2 ] && [ "$n_brS" -eq 2 ] && echo "  ok: BP-PERF-BREAK printed once and stopped" \
  || { echo "  FAIL: expected 2 reports and 2 BREAKs, got $n_rep and $n_brS"; fail=1; }
absent "no errors"                         'not found|I/O FAILED|NOT PARKED|STEP ERR'
if grep -aq 'p1a-ERR' "$WORK/S.events.log"; then echo "  FAIL: BUSRQ released during an engine cycle (Part S)"; fail=1; fi
fi

# ---- Part T: the counters read while the Z80 runs: parked for it, then let go ---------
if want T; then
echo "--- Part T: counters while the Z80 runs"
python3 - "$WORK" <<'PYEOF'
import sys
data = b'perf-start perf-delta\r\n'
open(sys.argv[1] + '/perf.hex', 'w').write(''.join('%02x\n' % b for b in data))
open(sys.argv[1] + '/perf.len', 'w').write(str(len(data)))
PYEOF
TAG=T
{ printf '\x01\x01\x01\x01\x01\x1d\x01F\r1 perf@ ud. cr\r'; } \
  | runmodel T +OM=1 +LINEWAIT=1 +AUTOLOAD +FILE="$WORK/perf.hex" \
      +FILE_LEN="$(cat "$WORK/perf.len")" +FILE_AT=2000000
check "read while the Z80 ran"      '^1 perf@ ud\. cr +2000 *$'
absent "no failure reported"        'AUTOLOAD FAILED|not found|I/O FAILED'
fi

[ $fail -eq 0 ] && echo "p1a_smoke: PASS" || echo "p1a_smoke: FAIL"
exit $fail
