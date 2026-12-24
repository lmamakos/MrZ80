#!/usr/bin/env python3
"""Emulator regression for the CamelFORTH Life benchmark.

Usage:  bench/life/forth/lifebench_check.py   (after make -C forth/blocks)

Loads blocks 50-63 into CamelFORTH on tools/z80sim.py and runs the four
cases, checking the Dazzler window or the LED framebuffer after each against
the reference in ../lifecommon.py.  It does this for both kernels: stock
(camel80.bin) and with the core's custom instructions (camelf.bin).  The
timing lines are 10 MHz figures.
"""
import os
import re
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))
import cpmsim                                      # noqa: E402,F401  (path)
import lifecommon as lc                            # noqa: E402
from z80sim import Z80Forth, build_kernel          # noqa: E402

fails = []


def check(name, ok):
    print('%-50s %s' % (name, 'ok' if ok else 'FAIL'))
    if not ok:
        fails.append(name)


def session(label, custom):
    print(label)
    f = Z80Forth(build_kernel(custom), custom=custom,
                 blk=os.path.join(cpmsim.ROOT, 'forth/blocks/forth.blk'))

    def send(line, limit=60000):
        n = len(f.out)
        f.inq.extend(line.encode() + b'\r')
        if f.settle(limit=limit) < 0:
            sys.exit('no prompt after %r: %r' % (line, f.out[-200:]))
        out = f.out[n:].decode('latin1')
        if re.search(r'\S \?\s', out) and line != 'blocks':
            sys.exit('error from %r: %r' % (line, out[-200:]))
        return out


    for line in ('0 LOAD', '1 LOAD', 'blocks', '50 63 THRU', 'DECIMAL'):
        send(line)
    window = int(re.search(r'(\d+)\s+ok', send('WIN U.')).group(1))
    depth = send('DEPTH .')


    def case(name, line):
        """Run `line`, which prints one timing line."""
        out = send(line)
        m = re.search(r'(\d+) us total, ([\d.]+) ms/gen', out)
        if not m:
            sys.exit('no timing line for %s: %r' % (name, out[-300:]))
        print('  %s: %s' % (name, m.group(0)))
        check(name + ': us/gen == total/10',
              int(round(float(m.group(2)) * 1000)) == int(m.group(1)) // lc.GENS)
        want = lc.run(name)
        if lc.CASES[name][0] == lc.DZ_W:
            check(name + ': window == reference',
                  list(f.peek(window, lc.DZ_BYTES)) == lc.window(want))
            check(name + ': Dazzler format/base',
                  (f.periph.dz_mode, f.periph.dz_base) == (lc.DZ_FORMAT, window))
        else:
            check(name + ': LEDs == reference', f.periph.fp_fb == lc.leds(want))


    case('DZ SOUP', 'DZSOUP DZCASE')
    case('DZ RPENT', 'DZRP DZCASE')
    send('FP-INIT')
    case('FP SOUP', "FPSOUP FPDRAW ' FPGEN TIMED")
    case('FP RPENT', "FPRP FPDRAW ' FPGEN TIMED")
    out = send('LB-ALL', limit=200000)
    check('LB-ALL: four labelled timing lines',
          [n for n in re.findall(r'((?:DZ|FP) \w+): \d+ us', out)] == list(lc.CASES))
    check('LB-ALL: Dazzler off at the end', f.periph.dz_en == 0)
    # LIFE3: the same at the three CPU speeds (port D8h).  The emulator has no
    # memory wait states, so the times are in the ratio of the clocks.
    send('128 131 THRU')
    send('1 CPU!')
    out = send('2 LIFE3', limit=200000)
    rows = re.findall(r'((?:Dazzler|Panel) [\w-]+) +([\d.]+) +([\d.]+) +([\d.]+) +([\d.]+)x +([\d.]+)x', out)
    check('LIFE3: a row for each case', len(rows) == 4)
    check('LIFE3: 1.67 and 2.50 times as fast', all(r[4:] == ('1.67', '2.50') and
          abs(float(r[1]) / float(r[2]) - 5 / 3) < .01 and abs(float(r[1]) / float(r[3]) - 2.5) < .01
          for r in rows))
    check('LIFE3: the same boards', 'the same at all speeds' in out and 'DIFFER' not in out)
    check('LIFE3: the speed is put back', f.periph.speed == 0x81)
    send('1 L3H 10 + +!')
    check('L3.: tells when a board differs', 'FINAL BOARDS DIFFER' in send('L3.'))
    f.periph.speed = 0xFF
    check('LIFE3: refuses without the port', 'no CPU speed port' in send('2 LIFE3'))
    f.periph.speed = 0
    check('data stack clean', send('DEPTH .') == depth)


session('camel80 (stock Z-80)', False)
session('camelf (custom instructions)', True)

print()
if fails:
    sys.exit('FAILED: ' + ' | '.join(fails))
print('ALL TESTS PASS')
