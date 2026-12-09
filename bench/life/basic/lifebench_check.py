#!/usr/bin/env python3
"""Emulator regression for the BASIC LIFE benchmark (bench/life/basic).

Usage:  bench/life/basic/lifebench_check.py

Runs lifebench.bas under BASMON + NASCOM BASIC v4.7b in tools/z80sim.py.  The
boot image is decoded at run time from the in-repo BASMON.HEX (the "Z80 CPM
and bootloader (basmon)" tree); it is byte-identical to the basmon.bin the
manual smoke tests load.  z80sim's Peripherals model the BenchTimer
($C0-$C3), the front-panel LED framebuffer ($A0-$A7) and the Dazzler
enable/base; the two 64x64 boards ($8000/$9000), the panel boards ($A000) and
the Dazzler window ($A200) are plain RAM, read back with peek().

The boards are byte-per-cell, so the reference is a plain B3/S23 Life on a
torus.  (The engine sums a 3x3 block and subtracts the cell itself -- the same
rule, written to keep the inner loop free of a branch.)  Checks:

  - banner and the startup RAM-top guards (cold start answers 53249)
  - P<n> plant: the 64x64 board AND all 2048 Dazzler-window bytes vs the
    reference (quadrant formula from doc/DAZZLER.md)
  - stepping vs the reference: blinker (period 2), glider, pulsar (period 3,
    signed offsets -> pins the mod-64 wrap), R-pentomino
  - soup: plant count == 1200 (structural; RND is unseedable under BASMON, so
    the board is NOT compared against the seed-1234 reference the other
    targets use)
  - the BenchTimer report "<ms> ms total, <ms/gen> ms/gen" in a plausible
    range (the interpreted byte engine is ~430k ms/gen on the 64x64 board)
  - V: position-weighted checksums vs the reference board
  - A / F suites: 8 timing lines each; after F the panel LED framebuffer must
    equal the panel's current board half (FPSTEP keeps them in sync)
  - bad-pattern message

Timing runs are slow under the interpreter (~9 s/wall-generation on the 64x64
board), so a full run takes a few minutes.
"""
import os
import re
import sys
import tempfile

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))  # -> repo
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Z80Forth  # noqa: E402

BASMON_HEX = os.path.join(
    ROOT, 'Z80 CPM and bootloader (basmon)', 'hexFiles', 'BASMON.HEX')
SRC = os.path.join(_HERE, 'lifebench.bas')

TOP = 53249           # cold-start answer; LSTRAM = TOP - 2 = $CFFF
BB, CB, PB, WB = 0x8000, 0x9000, 0xA000, 0xA200
PANEL_CUR = PB + 256  # panel board half the LEDs show after one FPSTEP

# generous wait limits; _wait returns as soon as the prompt is back, so these
# only bound how long a genuinely hung command is allowed to run
LIM_FAST = 60000
LIM_RUN = 700000      # a timed Dazzler run (8 gens ~ 350k chunks)
LIM_FP = 200000       # the panel suite (256-cell board, much faster)

fails = []


def check(name, got, want):
    ok = got == want
    print('%-58s %s' % (name, 'ok' if ok
                         else 'FAIL got=%r want=%r' % (got, want)))
    if not ok:
        fails.append(name)


def checkrange(name, got, lo, hi):
    ok = got is not None and lo <= got <= hi
    print('%-58s %s' % (name, 'ok' if ok
                         else 'FAIL got=%r range=[%d,%d]' % (got, lo, hi)))
    if not ok:
        fails.append(name)


# --- BASMON boot image: decode the in-repo Intel HEX -----------------------
def decode_hex(path):
    """Flat RAM image ($0000..) from an Intel HEX file; gaps read as 0."""
    data, base, hi = {}, 0, 0
    for line in open(path):
        line = line.strip()
        if not line.startswith(':'):
            continue
        b = bytes.fromhex(line[1:])
        n, off, rt = b[0], (b[1] << 8) | b[2], b[3]
        if rt == 0:
            for i in range(n):
                data[base + off + i] = b[4 + i]
            hi = max(hi, base + off + n)
        elif rt == 2:
            base = (b[4] << 8 | b[5]) << 4
        elif rt == 4:
            base = (b[4] << 8 | b[5]) << 16
    flat = bytearray(hi)
    for a, v in data.items():
        flat[a] = v
    return bytes(flat)


# --- BasMon harness --------------------------------------------------------
# Ready detection keys on the per-chunk idle *delta*, not an absolute count:
# NASCOM BASIC does break-checks (IN $82) while it computes (~18/chunk), while
# the genuine "waiting for a command" conin loop polls ~1562x/chunk.
READY_DELTA = 500
CHUNK = 100000


class BasMon:
    def __init__(self, binpath, top):
        self.f = Z80Forth(binpath)
        self.send(' ', 4000)        # activate console on ACIA1 ($82/$83)
        self.send('B', 4000)        # -> BASIC
        self.f.inq.extend(b'C')     # cold start
        self._wait(4000)
        self.send(str(top), 40000)  # answer "Memory top?"

    def _wait(self, limit, stable_need=5, minc=3):
        prev = self.f.idle
        last, stable = -1, 0
        for i in range(limit):
            self.f.m.ticks_to_stop = CHUNK
            self.f.m.run()
            delta = self.f.idle - prev
            prev = self.f.idle
            cur = len(self.f.out)
            if cur == last:
                stable += 1
            else:
                stable, last = 0, cur
            if delta >= READY_DELTA and stable >= stable_need \
                    and not self.f.inq and i > minc:
                return True
        return False

    def send(self, line, limit=LIM_FAST):
        n = len(self.f.out)
        self.f.inq.extend(line.encode() + b'\r')
        ok = self._wait(limit)
        return bytes(self.f.out[n:]).decode('latin1').replace('\r', ''), ok

    def type_program(self, lines, limit=LIM_FAST):
        out, bad = '', []
        for ln in lines:
            t, ok = self.send(ln, limit)
            out += t
            if not ok or 'ERROR' in t.upper():
                bad.append((ln, t))
        return out, bad

    def run(self, limit=120000):
        return self.send('RUN', limit)

    def peek(self, a, n=1):
        return self.f.peek(a, n)


# --- Python reference Life (byte-per-cell, B3/S23 on a torus) --------------
def step(board, w, h):
    nb = [0] * (w * h)
    for y in range(h):
        for x in range(w):
            n = 0
            for dy in (-1, 0, 1):
                ny = (y + dy) % h
                for dx in (-1, 0, 1):
                    if dx == 0 and dy == 0:
                        continue
                    n += board[ny * w + (x + dx) % w]
            sf = board[y * w + x]
            nb[y * w + x] = 1 if (n == 3 or (sf == 1 and n == 2)) else 0
    return nb


def plant(cells, ox, oy, w=64, h=64):
    b = [0] * (w * h)
    for dx, dy in cells:
        b[((oy + dy) % h) * w + (ox + dx) % w] = 1
    return b


def weighted(board, w, h):
    return sum((y * w + x + 1) * board[y * w + x]
               for y in range(h) for x in range(w))


def window(board):
    """2048-byte Dazzler window from a 64x64 board (doc/DAZZLER.md formula)."""
    win = [0] * 2048
    for y in range(64):
        for x in range(64):
            if board[y * 64 + x]:
                q = 2 * (y >= 32) + (x >= 32)
                wx, wy = x % 32, y % 32
                off = q * 512 + wy * 16 + wx // 2
                if wx % 2 == 0:
                    win[off] = (win[off] & 0xF0) | 0x0F
                else:
                    win[off] = (win[off] & 0x0F) | 0xF0
    return win


def parse_patterns(path):
    """Pattern cells straight from the BASIC DATA (count, then dx,dy pairs).

    Reads every DATA line into one number stream and chunks it, so the
    reference can never drift from the source.  Returns {1..7: [(dx,dy),...]}.
    """
    nums = []
    for line in open(path):
        m = re.match(r'^\d+\s+DATA\s+(.*)$', line.strip())
        if not m:
            continue
        nums += [int(t) for t in m.group(1).split(',') if t.strip()]
    pats, i, pn = {}, 0, 1
    while i < len(nums) and pn <= 7:
        cnt = nums[i]
        i += 1
        cells = []
        for _ in range(cnt):
            cells.append((nums[i], nums[i + 1]))
            i += 2
        pats[pn] = cells
        pn += 1
    return pats


MSGEN = re.compile(r'(\d+)\s*ms/gen')
DZ_LO, DZ_HI = 200000, 900000     # 64x64 interpreted byte engine
FP_LO, FP_HI = 8000, 70000        # 32x8 panel engine


def main():
    pats = parse_patterns(SRC)
    check('pattern data parsed (7 patterns)',
          [len(pats.get(k, [])) for k in range(1, 8)], [3, 6, 8, 5, 9, 48, 5])

    fd, binpath = tempfile.mkstemp(prefix='basmon-', suffix='.bin')
    with os.fdopen(fd, 'wb') as t:
        t.write(decode_hex(BASMON_HEX))
    try:
        run_checks(binpath, pats)
    finally:
        os.unlink(binpath)

    print()
    if fails:
        sys.exit('FAILED: ' + ' | '.join(fails))
    print('ALL TESTS PASS')


def run_checks(binpath, pats):
    b = BasMon(binpath, TOP)
    lines = [l.rstrip('\r\n') for l in open(SRC) if l.strip()]
    _echo, bad = b.type_program(lines)
    check('program entered without errors', bad, [])
    if bad:
        for ln, t in bad[:6]:
            print('   FAIL %r: %r' % (ln[:50], t))
        return

    t, _ = b.run()
    check('banner', 'LIFE BENCH' in t, True)

    # --- bad pattern -------------------------------------------------------
    t, _ = b.send('P8')
    check('P8 -> bad pattern', 'bad pattern' in t, True)

    # --- P1 plant: board + window vs reference -----------------------------
    b.send('P1')
    ref = plant(pats[1], 32, 32)
    check('P1 board == reference', list(b.peek(BB, 4096)), ref)
    check('P1 window == reference', list(b.peek(WB, 2048)), window(ref))

    # --- V checksums (panel still untouched -> chkfp 0) --------------------
    t, _ = b.send('V')
    m64 = re.search(r'chk64\s+(\d+)', t)
    mfp = re.search(r'chkfp\s+(\d+)', t)
    checkrange('V chk64 == weighted blinker',
               int(m64.group(1)) if m64 else None, weighted(ref, 64, 64),
               weighted(ref, 64, 64))
    check('V chkfp == 0 (panel untouched)',
          int(mfp.group(1)) if mfp else None, 0)

    # --- stepping vs reference ---------------------------------------------
    first_per = None
    for pat, gens in [(1, 2), (4, 4), (6, 3), (7, 3)]:
        b.send('P%d' % pat)
        b.send('G%d' % gens)
        t, ok = b.send('R', LIM_RUN)
        check('P%d x%d reached prompt' % (pat, gens), ok, True)
        ref = plant(pats[pat], 32, 32)
        for _ in range(gens):
            ref = step(ref, 64, 64)
        check('P%d x%d board == reference' % (pat, gens),
              list(b.peek(BB, 4096)), ref)
        if first_per is None:
            m = MSGEN.search(t)
            first_per = int(m.group(1)) if m else None
    checkrange('Dazzler ms/gen plausible', first_per, DZ_LO, DZ_HI)

    # --- soup: structural only (RND unseedable) ----------------------------
    b.send('G2')
    t, ok = b.send('S', LIM_RUN)
    check('S reached prompt', ok, True)
    m = re.search(r'soup\s+(\d+)', t)
    check('soup plant count == 1200', int(m.group(1)) if m else None, 1200)
    check('soup board non-empty', sum(b.peek(BB, 4096)) > 0, True)

    # --- A suite: 8 timing lines -------------------------------------------
    b.send('G1')
    t, ok = b.send('A', LIM_RUN)
    check('A suite reached prompt', ok, True)
    pers = [int(x) for x in MSGEN.findall(t)]
    print('measured Dazzler 64x64 ms/gen (A suite, pat 1-7 + soup): %s' % pers)
    check('A suite: 8 ms/gen lines', len(pers), 8)
    check('A suite: all ms/gen plausible',
          all(DZ_LO <= p <= DZ_HI for p in pers), True)
    check('A suite soup == 1200', re.search(r'soup\s+1200', t) is not None, True)

    # --- F suite: 8 timing lines + panel LED fb in sync ---------------------
    b.send('G1')
    t, ok = b.send('F', LIM_FP)
    check('F suite reached prompt', ok, True)
    pers = [int(x) for x in MSGEN.findall(t)]
    print('measured panel 32x8 ms/gen (F suite, pat 1-7 + soup): %s' % pers)
    check('F suite: 8 ms/gen lines', len(pers), 8)
    check('F suite: all ms/gen plausible',
          all(FP_LO <= p <= FP_HI for p in pers), True)
    check('F suite soup == 64', re.search(r'soup\s+64', t) is not None, True)
    # after one FPSTEP the LED fb mirrors the panel's current board half
    check('panel LED fb == current board half',
          list(b.f.periph.fp_fb), list(b.peek(PANEL_CUR, 256)))

    b.send('Q')


if __name__ == '__main__':
    main()