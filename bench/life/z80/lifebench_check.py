#!/usr/bin/env python3
"""Emulator regression for the Z-80 Life benchmark.

Usage:  bench/life/z80/lifebench_check.py   (after make)

Runs lifebench.bin on a bare Z-80 and lifebench.com on the CP/M model in
../cpmsim.py.  After each of the four cases it checks the Dazzler window or
the LED framebuffer against the reference in ../lifecommon.py.  The timing
lines are real 10 MHz figures.
"""
import os
import re
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))
import cpmsim                       # noqa: E402  (puts tools/ on sys.path)
import lifecommon as lc             # noqa: E402
from z80sim import Z80Forth         # noqa: E402

BIN = os.path.join(_HERE, 'lifebench.bin')
COM = os.path.join(_HERE, 'lifebench.com')
WINDOW = 0x6000
fails = []


def check(name, ok):
    print('%-50s %s' % (name, 'ok' if ok else 'FAIL'))
    if not ok:
        fails.append(name)


class Bare:
    """The standalone image: serial console, same interface as cpmsim.CPM."""

    def __init__(self):
        f = Z80Forth(BIN)
        self.m, self.periph, self.tracker = f.m, f.periph, f.tracker
        self.f = f
        self.pos = 0

    def type(self, text):
        self.f.inq += text.replace('\n', '\r').encode()

    def run(self, until=None, limit=10**9):
        """Like CPM.run, returning the output not yet returned (the next
        case's label may already be on the way when `until` appears)."""
        start = self.tracker.now()
        while until is None or self.f.out.find(until.encode(), self.pos) < 0:
            self.m.ticks_to_stop = 1000    # stop before the window changes
            self.m.run()
            if until is None and not self.f.inq and self.f.idle > 300:
                break
            if self.tracker.now() - start > limit:
                raise RuntimeError('no %r in %r' % (until, self.f.out[-200:]))
        end = (len(self.f.out) if until is None else
               self.f.out.find(until.encode(), self.pos) + len(until))
        first, self.pos = self.pos, end
        return self.f.out[first:end].decode('latin1').replace('\r', '')

    def peek(self, addr, n):
        return list(self.m.memory[addr:addr + n])


def session(label, c, gens):
    c.run()
    if gens != lc.GENS:
        c.type('G%d\n' % gens)
        c.run()
    c.type('\n')
    for name, (w, h, _) in lc.CASES.items():
        out = c.run('ms/gen\r\n')
        m = re.search(name + r': (\d+) us total, ([\d.]+) ms/gen', out)
        if not m:
            sys.exit('no timing line for %s: %r' % (name, out[-300:]))
        print('  %s' % m.group(0))
        check('%s %s: us/gen == total/%d' % (label, name, gens),
              int(round(float(m.group(2)) * 1000)) == int(m.group(1)) // gens)
        want = lc.run(name, gens)
        if w == lc.DZ_W:
            check('%s %s: window == reference' % (label, name),
                  c.peek(WINDOW, lc.DZ_BYTES) == lc.window(want))
            check('%s %s: Dazzler format/base' % (label, name),
                  (c.periph.dz_mode, c.periph.dz_base) == (lc.DZ_FORMAT, WINDOW))
        else:
            check('%s %s: LEDs == reference' % (label, name),
                  c.periph.fp_fb == lc.leds(want))


session('bin', Bare(), lc.GENS)
cpm = cpmsim.CPM(COM)
session('com', cpm, lc.GENS)
cpm.run()
check('com: Dazzler off at the end', cpm.periph.dz_en == 0)
cpm.type('Q\n')
cpm.run(limit=10**8)
check('com: Q returns to CP/M', cpm.exited)
session('com G37', cpmsim.CPM(COM), 37)     # odd count, other boards

print()
if fails:
    sys.exit('FAILED: ' + ' | '.join(fails))
print('ALL TESTS PASS')
