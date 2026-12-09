#!/usr/bin/env python3
"""Emulator regression for the SSP LIFE benchmark (bench/life/ssp).

Usage:  bench/life/ssp/lifebench_check.py            (rebuilds what is stale)
        SKIP_SUITES=1 bench/life/ssp/lifebench_check.py   (skip LB/FP-SUITE)

Runs the bench in the p1a Verilator model (real ssp_top + Z80 BFM) on the
dictionary built from the current sources: escape -> F (FORTH REPL) -> the
bench words, paced line-at-a-time (+LINEWAIT=1).  The console is rebuilt
from the harness's own tx trace ("[tb-tx @n] byte hh", +DBG), so it is
interleaving-proof.

The checks mirror bench/life/forth/lifebench_check.py against the same
Python reference Life (B3/S23 torus, the block-54 xorshift soup):

  - RNDX: the seed-1234 sequence of the block-54 16-bit xorshift
  - PATTERN n: the 64x64 bit-plane board words and the monochrome Dazzler
    window bytes (quadrant formula from doc/DAZZLER.md), read back through
    the bench's own inspection words, so they apply on hardware too
  - stepping vs the reference: blinker (period 2), glider, pulsar (48 cells,
    period 3), and the seed-1234 1200-cell soup board
  - LB-CK64 / LB-CKFP position-weighted checksums (the BASIC V command)
  - FPSTEP (32x8 torus, byte-per-cell) vs the reference, FP-SOUP, and the
    guards (bad pattern, does not fit 32x8)
  - LB-SUITE / FP-SUITE end-to-end with LBN=1: banners, 8 / 7 timing lines,
    and the "us total, ms total, us/gen" report in a plausible range (the
    1 MHz SSP_TICK_US is model-true)
  - the LED framebuffer writes ($A2/$A6) appear in the harness io trace
    (smoke: this lane has no panel device, the writes are tapped, not answered)
  - no "not found" anywhere, and the data stack clean after every phase

The console is one continuous trace, so each command's output is extracted
by a cursor that consumes the echoes in session order (Parser below); the
dump words print a fixed count of numbers, which pins each extraction.

The dictionary is rebuilt (sim/ssp/dictbuild.sh, ~12 min) when a source is
newer than ssp/fw/build/mecrisp-ssp-app.hex, like sim/ssp/p1a_smoke.sh.
"""
import os
import re
import subprocess
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))  # -> repo
MODEL = os.path.join(ROOT, 'sim/ssp/obj_p1a/ssp_p1a')
APP = os.path.join(ROOT, 'ssp/fw/build/mecrisp-ssp-app.hex')
WORK = '/tmp/opencode/lifebench-ssp'
os.makedirs(WORK, exist_ok=True)

# sources the dictionary bytes depend on (p1a_smoke.sh's set + the bench)
SRCS = ['ssp/fw/apps/monitor.fs', 'bench/life/ssp/lifebench.fs',
        'forth/disasm/z80dis.fth', 'ssp/fw/terminal.s',
        'ssp/fw/mecrisp/multitask.fs']

# model-true 1 MHz tick: us/gen = model cycles / 50 (ssp_bridge CLK_HZ=50).
# Sanity bounds with ~2x margin around the measured p1a values: Dazzler
# patterns ~12.6-13.7k us/gen and soup(1200) ~23k, panel ~5.6k.  Native RV32
# Mecrisp is ~25x+ faster than interpreted Z80 CamelFORTH on the same engine
# (300k..3M us/gen Dazzler).  Wide enough that the deterministic Verilator
# timing never false-fails, tight enough to catch a generation that stalls or
# runs away.
DZ_LO, DZ_HI = 8000, 40000           # us/gen, Dazzler 64x64
FP_LO, FP_HI = 3000, 10000           # us/gen, panel 32x8

LINETO = 500000000         # per-line release valve.  Bounds the one-time
                           # F->REPL stall (the REPL blocks in `query` and
                           # prints no "ok." until it reads its first line, so
                           # the harness holds the first bench line for LINETO
                           # cycles).  500M is far above the slowest suite line
                           # (LBN=1: ~15 single generations), so suites can
                           # never be cut off early.
MAXCYCLES = 6000000000     # whole session
QUIET = 150000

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


def checkin(name, hay, needle):
    ok = needle in hay
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL %r not in output' % needle))
    if not ok:
        fails.append(name)


# --- Python reference Life (same as bench/life/basic + forth checkers) -------
def rndx(x):
    x ^= (x << 7) & 0xFFFF
    x ^= x >> 9
    x ^= (x << 8) & 0xFFFF
    return 1 if x == 0 else x


def rndx_seq(seed, n):
    x, out = seed, []
    for _ in range(n):
        x = rndx(x)
        out.append(x)
    return out


def step(cells, w, h):
    n = {}
    for (x, y) in cells:
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if dx or dy:
                    k = ((x + dx) % w, (y + dy) % h)
                    n[k] = n.get(k, 0) + 1
    return {k for k, v in n.items() if v == 3 or (v == 2 and k in cells)}


def step32(b):
    nb = bytearray(len(b))
    for y in range(8):
        for x in range(32):
            n = 0
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx or dy:
                        n += b[((y + dy) % 8) * 32 + (x + dx) % 32]
            nb[y * 32 + x] = 1 if (n == 3 or (n == 2 and b[y * 32 + x])) else 0
    return nb


_rows = ['..XXX...XXX..', '.............', 'X....X.X....X', 'X....X.X....X',
         'X....X.X....X', '..XXX...XXX..', '.............', '..XXX...XXX..',
         'X....X.X....X', 'X....X.X....X', 'X....X.X....X', '.............',
         '..XXX...XXX..']
PATTERNS = {
    1: [(0, 0), (1, 0), (2, 0)],
    2: [(1, 0), (2, 0), (3, 0), (0, 1), (1, 1), (2, 1)],
    3: [(0, 0), (1, 0), (0, 1), (1, 1), (2, 2), (3, 2), (2, 3), (3, 3)],
    4: [(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)],
    5: [(1, 0), (2, 0), (3, 0), (4, 0), (0, 1), (4, 1), (4, 2), (0, 3), (3, 3)],
    6: [(c - 6, r - 6) for r, row in enumerate(_rows)
        for c, ch in enumerate(row) if ch == 'X'],
    7: [(1, 0), (2, 0), (0, 1), (1, 1), (1, 2)],
}


def plant64(cells, ox=32, oy=32):
    return {((ox + dx) % 64, (oy + dy) % 64) for dx, dy in cells}


def plant32(cells, ox=16, oy=4):
    b = bytearray(256)
    for dx, dy in cells:
        b[((oy + dy) % 8) * 32 + (ox + dx) % 32] = 1
    return b


def cells_to_words(cells):
    words = [0] * 256
    for (x, y) in cells:
        i = (y << 2) | (x >> 4)
        words[i] |= 1 << (x & 15)
    return words


def spark64(seed, ntot):
    rnd, cells = seed, set()
    while len(cells) < ntot:
        rnd = rndx(rnd); x = rnd & 63
        rnd = rndx(rnd); y = rnd & 63
        cells.add((x, y))
    return cells


def fpsoup(seed, ntot):
    rnd, cells = seed, set()
    while len(cells) < ntot:
        rnd = rndx(rnd); x = rnd & 31
        rnd = rndx(rnd); y = rnd & 7
        cells.add((x, y))
    b = bytearray(256)
    for (x, y) in cells:
        b[y * 32 + x] = 1
    return b


def window64(cells):
    win = [0] * 2048
    for (x, y) in cells:
        q = 2 * (y >= 32) + (x >= 32)
        wx, wy = x % 32, y % 32
        off = q * 512 + wy * 16 + wx // 2
        if wx % 2 == 0:
            win[off] = (win[off] & 0xF0) | 0x0F
        else:
            win[off] = (win[off] & 0x0F) | 0xF0
    return win


def ck64(cells):
    return sum(y * 64 + x + 1 for (x, y) in cells)


def ckfp(b):
    return sum((i + 1) * v for i, v in enumerate(b))


# --- build what is stale ------------------------------------------------------
def build():
    if not os.access(MODEL, os.X_OK):
        print('(building the p1a model: make -C sim p1a)')
        subprocess.run(['make', '-C', os.path.join(ROOT, 'sim'), 'p1a'],
                       check=True, stdout=subprocess.DEVNULL)
    need = (not os.path.exists(APP)) or any(
        os.path.exists(s) and os.path.getmtime(os.path.join(ROOT, s))
        > os.path.getmtime(APP) for s in SRCS)
    if need:
        print('(building the monitor dictionary: sim/ssp/dictbuild.sh, ~12 min)')
        log = os.path.join(WORK, 'dictbuild.log')
        with open(log, 'w') as f:
            rc = subprocess.run([os.path.join(ROOT, 'sim/ssp/dictbuild.sh')],
                                cwd=ROOT, stdout=f,
                                stderr=subprocess.STDOUT).returncode
        if rc:
            print('FAIL: dictionary build; tail of log:')
            print('\n'.join(open(log, errors='replace').read()
                            .splitlines()[-15:]))
            sys.exit(1)


# --- the session ---------------------------------------------------------------
# The command lines, in order.  A "|" entry is a bare marker (no output check);
# the rest are typed at the FORTH REPL after the escape + F.
SESSION = [
    '1234 SEED RNDX . RNDX . RNDX . RNDX . RNDX . RNDX .',
    'LB-DZM-INIT',
    '1 PATTERN',
    'LB-ALLW',
    'LB-VDUMP',
    '1536 LB-WNC .',
    '1537 LB-WNC .',
    '1538 LB-WNC .',
    '0 LB-WNC .',
    'DEPTH .',
    '4 PATTERN',
    '4 LB-RUN',
    'LB-ALLW',
    '6 PATTERN',
    'LB-ALLW',
    '3 LB-RUN',
    'LB-ALLW',
    'LB-CK64',
    '8 PATTERN',
    '1234 SEED',
    'LB-DZM-INIT',
    '1200 SPARK',
    'NG @ .',
    'LB-ALLW',
    'LB-CK64',
    'FP-INIT',
    '1 FP-PATTERN',
    'LB-FPDUMP',
    'LB-FPSTEP',
    'LB-FPSTEP',
    'LB-FPDUMP',
    '4 FP-PATTERN',
    'LB-FPSTEP', 'LB-FPSTEP', 'LB-FPSTEP', 'LB-FPSTEP',
    'LB-FPSTEP', 'LB-FPSTEP', 'LB-FPSTEP', 'LB-FPSTEP',
    'LB-FPDUMP',
    '6 FP-PATTERN',
    '8 FP-PATTERN',
    'FP-INIT',
    '1234 SEED',
    '64 FP-SOUP',
    'NG @ .',
    'LB-FPDUMP',
    'LB-CKFP',
    'DEPTH .',
]
SUITES = ['1 LBN !', 'LB-SUITE', 'FP-SUITE', 'DEPTH .']


def run_session():
    lines = SESSION + (SUITES if not os.environ.get('SKIP_SUITES') else [])
    stdin = b'\x1d' + b'F\r' + ''.join(l + '\r' for l in lines).encode()
    log = os.path.join(WORK, 'session.console.log')
    info = os.path.join(WORK, 'session.info.log')
    with open(log, 'wb') as out, open(info, 'wb') as err:
        rc = subprocess.run(
            [MODEL, '+ROM=' + APP, '+MAXCYCLES=%d' % MAXCYCLES,
             '+IDLE=3000000', '+ECHO=0', '+PAUSE=600000', '+DBG',
             '+OM=1', '+LINEWAIT=1', '+QUIET=%d' % QUIET, '+LINETO=%d' % LINETO],
            cwd=ROOT, input=stdin, stdout=out, stderr=err,
            timeout=7200).returncode
    if rc != 0:
        print('FAIL: harness exit %d' % rc)
        print(open(info, errors='replace').read()[-400:])
        sys.exit(1)
    events = subprocess.run(['grep', '-aoE', r'\[(p1a|tb-tx)[^]]*\].*', log],
                            stdout=subprocess.PIPE).stdout.decode('latin1')
    raw = ''.join(chr(int(h, 16)) for h in
                  re.findall(r'^\[tb-tx @\d+\] byte ([0-9a-f]+) ',
                             events, re.M))
    norm = re.sub(r'\x1b\[[0-9;]*m', '', raw).replace('\r', '\n')
    open(os.path.join(WORK, 'session.norm.log'), 'w').write(norm)
    return norm, events, open(info, errors='replace').read()


class Parser:
    """Extract each command's output from the continuous console trace.

    Commands are consumed in session order; a dump's fixed number of integers
    pins where its output ends, so a later command's echo (some of which
    contain digits, e.g. "1536 LB-WNC .") is never mistaken for data.
    """

    def __init__(self, con):
        self.con = con
        self.i = 0

    def _find(self, cmd):
        j = self.con.find(cmd, self.i)
        if j < 0:
            fails.append('console missing %r' % cmd)
            return None
        return j

    def ints(self, cmd, n):
        """The n integers following cmd's echo; cursor past the last one.

        On short output the cursor advances only past the echo (the checks
        then fail loudly) -- never to the end of the scanned digits, which
        would desynchronise every later extraction.
        """
        j = self._find(cmd)
        if j is None:
            return [None] * n
        if n == 0:
            self.i = j + len(cmd)
            return []
        body = self.con[j + len(cmd):]
        vals, end = [], 0
        for m in re.finditer(r'-?\d+', body):
            vals.append(int(m.group()))
            end = m.end()
            if len(vals) == n:
                break
        if len(vals) == n:
            self.i = j + len(cmd) + end
        else:
            self.i = j + len(cmd)
            vals += [None] * (n - len(vals))
        return vals

    def one(self, cmd):
        return self.ints(cmd, 1)[0]

    def text(self, cmd, width=160):
        """The text right after cmd's echo (for message checks)."""
        j = self._find(cmd)
        if j is None:
            return ''
        self.i = j + len(cmd)
        return self.con[j + len(cmd):j + len(cmd) + width]


def main():
    build()
    con, events, info = run_session()
    p = Parser(con)

    # --- RNG -------------------------------------------------------------------
    check('RNDX(1234) first 6',
          p.ints('1234 SEED RNDX . RNDX . RNDX . RNDX . RNDX . RNDX .', 6),
          rndx_seq(1234, 6))

    # --- blinker: board words + window ----------------------------------------
    p.text('LB-DZM-INIT')
    p.text('1 PATTERN')
    check('P1 board words == reference',
          p.ints('LB-ALLW', 256), cells_to_words(plant64(PATTERNS[1])))
    check('full window == reference (blinker)',
          p.ints('LB-VDUMP', 2048), window64(plant64(PATTERNS[1])))
    check('window bytes 1536/1537/1538/0',
          [p.one('1536 LB-WNC .'), p.one('1537 LB-WNC .'),
           p.one('1538 LB-WNC .'), p.one('0 LB-WNC .')], [255, 15, 0, 0])
    check('depth clean after P1', p.one('DEPTH .'), 0)

    # --- glider x4 vs stepped reference ---------------------------------------
    p.text('4 PATTERN')
    p.text('4 LB-RUN')
    ref = plant64(PATTERNS[4])
    for _ in range(4):
        ref = step(ref, 64, 64)
    check('P4 x4 board == stepped reference',
          p.ints('LB-ALLW', 256), cells_to_words(ref))

    # --- pulsar: 48 cells, period 3 -------------------------------------------
    p.text('6 PATTERN')
    before = p.ints('LB-ALLW', 256)
    check('pulsar: 48 live cells',
          sum(bin(w & 0xFFFF).count('1') for w in before if w is not None), 48)
    check('pulsar words == reference', before,
          cells_to_words(plant64(PATTERNS[6])))
    p.text('3 LB-RUN')
    check('pulsar period 3: board stable after 3 gens',
          p.ints('LB-ALLW', 256), before)
    check('LB-CK64 == weighted pulsar', p.one('LB-CK64'),
          ck64(plant64(PATTERNS[6])))

    # --- guards ------------------------------------------------------------------
    checkin('8 PATTERN -> "bad pattern"', p.text('8 PATTERN'), 'bad pattern')

    # --- soup --------------------------------------------------------------------
    p.text('1234 SEED')
    p.text('LB-DZM-INIT')
    p.text('1200 SPARK')
    check('SPARK planted 1200', p.one('NG @ .'), 1200)
    check('soup board == spark64 reference',
          p.ints('LB-ALLW', 256), cells_to_words(spark64(1234, 1200)))
    check('LB-CK64 == soup chk64', p.one('LB-CK64'),
          ck64(spark64(1234, 1200)))

    # --- panel -------------------------------------------------------------------
    p.text('FP-INIT')
    p.text('1 FP-PATTERN')
    check('FP blinker board == reference',
          p.ints('LB-FPDUMP', 256), list(plant32(PATTERNS[1])))
    p.text('LB-FPSTEP')
    p.text('LB-FPSTEP')
    check('FP blinker period 2 (stable after 2 steps)',
          p.ints('LB-FPDUMP', 256), list(plant32(PATTERNS[1])))
    p.text('4 FP-PATTERN')
    for _ in range(8):
        p.text('LB-FPSTEP')
    ref32 = plant32(PATTERNS[4])
    for _ in range(8):
        ref32 = step32(ref32)
    check('FP glider x8 == step32 reference',
          p.ints('LB-FPDUMP', 256), list(ref32))
    checkin('6 FP-PATTERN -> "does not fit 32x8"',
          p.text('6 FP-PATTERN'), 'does not fit 32x8')
    checkin('8 FP-PATTERN -> "bad pattern"',
          p.text('8 FP-PATTERN'), 'bad pattern')
    p.text('FP-INIT')
    p.text('1234 SEED')
    p.text('64 FP-SOUP')
    check('FP-SOUP planted 64', p.one('NG @ .'), 64)
    check('FP soup board == fpsoup reference',
          p.ints('LB-FPDUMP', 256), list(fpsoup(1234, 64)))
    check('LB-CKFP == soup chkfp', p.one('LB-CKFP'), ckfp(fpsoup(1234, 64)))
    check('depth clean after panel', p.one('DEPTH .'), 0)

    # --- LED framebuffer writes reach the bus (smoke; no panel device on lane) --
    check('panel LED writes tapped ($A2/$A6 io)',
          bool(re.search(r'io_wr=\d+\((a2|a6),', info)), True)

    # --- suites -------------------------------------------------------------------
    if not os.environ.get('SKIP_SUITES'):
        p.text('1 LBN !')
        checkin('LB-SUITE banner', con,
                '=== LIFE BENCH: DAZZLER 64x64, MONOCHROME ===')
        checkin('FP-SUITE banner', con,
                '=== LIFE BENCH: FRONT PANEL 32x8 ===')
        dz = con[con.find('=== LIFE BENCH: DAZZLER'):]
        fpb = dz.find('=== LIFE BENCH: FRONT PANEL')
        if fpb >= 0:
            dz = dz[:fpb]
        pers = [int(g) for g in re.findall(r'(\d+) us/gen', dz)]
        check('LB-SUITE: 8 timed runs', len(pers), 8)
        check('LB-SUITE: all us/gen in range',
              all(DZ_LO <= x <= DZ_HI for x in pers), True)
        checkin('LB-SUITE: soup 1200', dz, 'soup 1200')
        fp = con[con.find('=== LIFE BENCH: FRONT PANEL'):]
        pers = [int(g) for g in re.findall(r'(\d+) us/gen', fp)]
        check('FP-SUITE: 7 timed runs', len(pers), 7)
        check('FP-SUITE: all us/gen in range',
              all(FP_LO <= x <= FP_HI for x in pers), True)
        checkin('FP-SUITE: soup 64', fp, 'soup 64')
        check('depth clean after suites', p.one('DEPTH .'), 0)

    # --- hygiene -------------------------------------------------------------------
    check('no unknown words in the session', con.count('not found'), 0)
    check('no stack errors',
          len(re.findall(r'stack (?:under|over)flow', con, re.I)), 0)
    check('no engine errors', events.count('p1a-ERR'), 0)

    print()
    if fails:
        sys.exit('FAILED: ' + ' | '.join(fails))
    print('ALL TESTS PASS')


if __name__ == '__main__':
    main()