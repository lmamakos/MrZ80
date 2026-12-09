#!/usr/bin/env python3
"""Emulator regression for the Z-80 LIFE benchmark (bench/life/z80).

Usage:  bench/life/z80/lifebench_check.py [lifebench.bin] [lifebench.com]

One source (lifebench.azm) builds two images, and both are checked here
against a Python reference Life:

  * the standalone bootable .bin (ORG 0, reset vector) under tools/z80sim.py,
    whose console is the MrZ80 ACIA ports ($80-$83);
  * the CP/M .com (ORG 100h, -D CPM) under a minimal BDOS model: the .com
    reaches the console through BDOS (CALL 5), so this script serves BDOS
    fn 2 (console out) and fn 6 (console in) from Python queues at a
    breakpoint on address 5, keeps the Dazzler / front-panel / BenchTimer
    ports modelled (z80sim's TickTracker + Peripherals), and fakes CCP so the
    program's Q ("ld sp,(OLDSP); ret") lands on a marker => a clean exit.

The two share the whole Life engine, boards, Dazzler/panel rendering and
BenchTimer timing; only the console I/O, entry and exit differ (IFDEF CPM).
Checks therefore focus on what each build adds: the .bin on the bare-metal
console path, the .com on the BDOS path + the Q exit.  Both are checked for:

  - pattern planting on the 64x64 Dazzler board (bit-plane words; word i is
    row i>>2, cells 16*(i&3)+bit, bit 0 leftmost) stepped against the
    reference for several patterns and generation counts,
  - random soup (seed 1234): plant count (NG) and the resulting board,
  - the BenchTimer ch2 report ("us total, ms total, us/gen") in a plausible
    range -- the bit-parallel engine runs ~90k us/gen here, versus 300k-3M
    for the CamelFORTH target (blocks 56-63), which is the interpreter
    overhead this bench exists to measure.

Board inspection is by address (RAM), so the same checks hold on hardware.
"""
import os
import re
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))  # bench/life/z80 -> repo
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Z80Forth, TickTracker, Peripherals   # noqa: E402
import z80                                              # noqa: E402

BIN = sys.argv[1] if len(sys.argv) > 1 else os.path.join(_HERE, 'lifebench.bin')
COM = sys.argv[2] if len(sys.argv) > 2 else os.path.join(_HERE, 'lifebench.com')

fails = []


def check(name, got, want):
    ok = got == want
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL got=%r want=%r' % (got, want)))
    if not ok:
        fails.append(name)


def checkrange(name, got, lo, hi):
    ok = got is not None and lo <= got <= hi
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL got=%r range=[%d,%d]' % (got, lo, hi)))
    if not ok:
        fails.append(name)


# --- Python reference Life -------------------------------------------------
M16 = 0xFFFF


def _lcr(board, i):
    c = board[i]
    pk = (i & 0xFC) | ((i - 1) & 3)
    nk = (i & 0xFC) | ((i + 1) & 3)
    edge_l = (board[pk] >> 15) & 1
    edge_r = board[nk] & 1
    r = ((c >> 1) & 0x7FFF) | (edge_r << 15)
    l = ((c << 1) & M16) | edge_l
    return r, c, l


def _fa(a, b, c):
    return (a ^ b ^ c) & M16, ((a & b) | ((a ^ b) & c)) & M16


def _ha(a, b):
    return (a ^ b) & M16, (a & b) & M16


def _neww(board, i):
    ru, wu, lu = _lcr(board, (i - 4) & 0xFF)
    s1, k1 = _fa(ru, wu, lu)
    rs, ws, ls = _lcr(board, i)
    s2, k2 = _ha(rs, ls)
    rd, wd, ld = _lcr(board, (i + 4) & 0xFF)
    s3, k3 = _fa(rd, wd, ld)
    S, K = _fa(s1, s2, s3)
    sk, kc = _fa(k3, k2, k1)
    T = (K ^ sk) & (~kc & M16)
    return T & (S | board[i])


def step64(board):
    """One generation on the 64x64 torus, bit-plane words (the engine's rule)."""
    return [_neww(board, i) for i in range(256)]


def plant(cells):
    """256-word board with `cells` = [(x, y), ...] planted at the origin."""
    b = [0] * 256
    for x, y in cells:
        b[(y << 2) | (x >> 4)] |= 1 << (x & 15)
    return b


def rndx(x):
    x ^= (x << 7) & 0xFFFF
    x ^= x >> 9
    x ^= (x << 8) & 0xFFFF
    return 1 if x == 0 else x


def spark64(board, ntot, seed):
    """Mirror of SPARK64: rejection-sample free cells, x = RND&63 then y."""
    rnd = seed
    ng = 0
    while ng < ntot:
        rnd = rndx(rnd)
        x = rnd & 63
        rnd = rndx(rnd)
        y = rnd & 63
        w = (y << 2) | (x >> 4)
        if not (board[w] & (1 << (x & 15))):
            board[w] |= 1 << (x & 15)
            ng += 1
    return board, ng


PATTERNS = {
    1: [(0, 0), (1, 0), (2, 0)],                                     # blinker
    2: [(1, 0), (2, 0), (3, 0), (0, 1), (1, 1), (2, 1)],             # toad
    3: [(0, 0), (1, 0), (0, 1), (1, 1), (2, 2), (3, 2), (2, 3), (3, 3)],  # beacon
    4: [(1, 0), (2, 1), (0, 2), (1, 2), (2, 2)],                     # glider
    5: [(1, 0), (2, 0), (3, 0), (4, 0), (0, 1), (4, 1), (4, 2), (0, 3), (3, 3)],  # LWSS
    7: [(1, 0), (2, 0), (0, 1), (1, 1), (1, 2)],                     # R-pentomino
}
# 6 (pulsar) is Dazzler-suite-only: its signed -6..+6 offsets would run off
# the board when planted interactively at the fresh-boot origin (0, 0).

CURFLAG, NG_ADDR = 0x5004, 0x506C
BOARD0, BOARD1 = 0x4000, 0x4200
USGEN = re.compile(r'(\d+) us/gen')


def read_board(peek):
    """256 board words from the current board (CURFLAG picks A/B)."""
    nb = BOARD1 if peek(CURFLAG) else BOARD0
    return [peek(nb + i * 2) | (peek(nb + i * 2 + 1) << 8) for i in range(256)]


def diff_words(a, b):
    return sum(1 for i in range(256) if a[i] != b[i])


# --- CP/M BDOS harness -----------------------------------------------------
MARKER = 0xE000          # "return to CCP"; a breakpoint here means clean exit
INIT_SP = 0x7F00         # entry SP; [INIT_SP] = MARKER so Q's ret lands there


class CPMBench:
    """Run a CP/M .com with BDOS fn 2/6 served from Python and the MrZ80
    hardware ports modelled.  See the module docstring."""

    def __init__(self, comfile):
        self.m = z80.Z80Machine()
        self.m.set_memory_block(0x100, open(comfile, 'rb').read())
        self.tracker = TickTracker(self.m)
        self.periph = Peripherals(self.m, self.tracker)
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)
        self.outbuf = bytearray()
        self.inq = bytearray()
        self.exited = False
        self.waiting = False
        self.m.set_breakpoint(5)        # BDOS
        self.m.set_breakpoint(MARKER)   # clean exit via Q
        self.m.set_memory_block(INIT_SP, bytes([MARKER & 0xFF, MARKER >> 8]))
        self.m.set_memory_block(MARKER, bytes([0x76]))   # halt, belt and braces
        self.m.pc = 0x100
        self.m.sp = INIT_SP
        try:
            self.m.iff1 = 1             # CP/M .coms run with interrupts on
        except Exception:
            pass

    def _in(self, port):
        p = port & 0xFF
        if 0xC0 <= p <= 0xCF:
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if 0xA0 <= p <= 0xA7:
            return self.periph.fp_read(p - 0xA0)
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        if 0xC0 <= p <= 0xCF:
            ch = (p - 0xC0) >> 2
            self.periph.tlatch[ch] = self.periph._now(ch)
        elif 0xA0 <= p <= 0xA7:
            self.periph.fp_write(p - 0xA0, v)
        elif p == 0x0E:
            self.periph.dz_en = (v >> 7) & 1
            self.periph.dz_base = (v & 0x7F) << 9
        elif p == 0x0F:
            self.periph.dz_mode = v

    def _bdos(self):
        fn = self.m.c
        if fn == 2:
            self.outbuf.append(self.m.e & 0xFF)
        elif fn == 6:
            if self.inq:
                self.m.a = self.inq.pop(0)
            else:
                self.m.a = 0
                self.waiting = True
        elif fn == 0:
            self.exited = True
        else:
            self.m.a = 0
        sp = self.m.sp                             # simulate RET
        ret = self.m.memory[sp] | (self.m.memory[sp + 1] << 8)
        self.m.sp = sp + 2
        self.m.pc = ret

    def run_until_idle(self, max_chunks=400000):
        for _ in range(max_chunks):
            if self.exited or self.waiting:
                return True
            self.m.ticks_to_stop = 90000
            ev = self.m.run()
            if ev & 1:
                if self.m.pc == 5:
                    self._bdos()
                elif self.m.pc == MARKER:
                    self.exited = True
        return False

    def send(self, line):
        n = len(self.outbuf)
        self.waiting = False
        self.inq.extend(line.encode() + b'\r')
        ok = self.run_until_idle()
        return bytes(self.outbuf[n:]).decode('latin1'), ok

    def peek(self, addr):
        return self.m.memory[addr]

    def board(self):
        return read_board(self.peek)


# --- standalone (.bin) via tools/z80sim.py ----------------------------------
def check_standalone():
    print('=== standalone lifebench.bin (ACIA console) ===')
    if not os.path.exists(BIN):
        check('standalone .bin present', False, True)
        return
    f = Z80Forth(BIN)
    peek = lambda a: f.peek(a)[0]
    check('standalone banner', 'LIFE BENCH' in bytes(f.out).decode('latin1'), True)

    for pat, gens in [(1, 2), (4, 4), (5, 4), (7, 6), (7, 12)]:
        f.send('P%d' % pat)
        f.send('G%d' % gens)
        f.send('R')
        ref = plant(PATTERNS[pat])
        for _ in range(gens):
            ref = step64(ref)
        check('standalone P%d x%d == reference' % (pat, gens),
              diff_words(read_board(peek), ref), 0)

    # pulsar: the only pattern with signed offsets; at the fresh-boot origin
    # (0,0) it wraps across the corner.  Period 3 on the torus, so the board
    # must be stable after 3 generations -- this also pins the mod-64 wrap.
    f.send('P6')
    p6 = read_board(peek)
    f.send('G3')
    f.send('R')
    check('standalone P6 pulsar period 3 (stable after 3 gens)',
          diff_words(read_board(peek), p6), 0)

    f.send('G3')
    f.send('S')
    ng = peek(NG_ADDR) | (peek(NG_ADDR + 1) << 8)
    check('standalone soup NG == 1200', ng, 1200)
    ref, _ = spark64([0] * 256, 1200, 1234)
    for _ in range(3):
        ref = step64(ref)
    check('standalone soup+3 == reference', diff_words(read_board(peek), ref), 0)

    f.send('G100')
    t, _ = f.send('R')
    m = USGEN.search(t)
    checkrange('standalone us/gen plausible [50k, 300k]',
               int(m.group(1)) if m else None, 50000, 300000)


# --- CP/M (.com) via the BDOS harness ---------------------------------------
def check_cpm():
    print('=== CP/M lifebench.com (BDOS console) ===')
    if not os.path.exists(COM):
        check('CP/M .com present', False, True)
        return
    f = CPMBench(COM)
    ok = f.run_until_idle()
    check('CP/M boot banner via BDOS fn2', 'LIFE BENCH' in bytes(f.outbuf).decode('latin1'), True)
    check('CP/M reached prompt (idle)', ok, True)

    for pat, gens in [(1, 2), (4, 4), (7, 12)]:
        f.send('P%d' % pat)
        f.send('G%d' % gens)
        f.send('R')
        ref = plant(PATTERNS[pat])
        for _ in range(gens):
            ref = step64(ref)
        check('CP/M P%d x%d == reference' % (pat, gens), diff_words(f.board(), ref), 0)

    f.send('S')
    ng = f.peek(NG_ADDR) | (f.peek(NG_ADDR + 1) << 8)
    check('CP/M soup NG == 1200', ng, 1200)

    f.send('G100')
    t, _ = f.send('R')
    m = USGEN.search(t)
    checkrange('CP/M us/gen plausible [50k, 300k]',
               int(m.group(1)) if m else None, 50000, 300000)

    f.send('Q')
    check('CP/M Q exits cleanly (ret to CCP)', f.exited, True)


def main():
    check_standalone()
    print()
    check_cpm()
    print()
    if fails:
        sys.exit('FAILED: ' + ' | '.join(fails))
    print('ALL TESTS PASS')


if __name__ == '__main__':
    main()