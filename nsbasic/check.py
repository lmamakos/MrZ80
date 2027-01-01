#!/usr/bin/env python3
"""Test the programs in build/ in the CP/M emulator: arithmetic against exact results, programs and
data files on a North Star disk, and the errors.  The versions for the floating point unit use
its model (tools/gamedev.py).  Without a copy of North Star's disk there is only FPBASIC to test.
All four precisions at the same time, a few seconds."""
import os
import random
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor
from decimal import ROUND_HALF_UP, Context, Decimal

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, '..', d) for d in ('bench/life', 'tools')]
from cpmsim import CPM                      # noqa: E402
import gamedev                              # noqa: E402

PAIRS = 60


class Basic:
    def __init__(self, com, drive, tail='', new=False, unit=True):
        self.c = CPM(os.path.join(HERE, 'build', com + '.COM'), drive=drive, tail=tail, block=True)
        self.unit = gamedev.GameDevices(self.c, vdp=False).fpp if unit else None
        if new:
            self.c.type('Y')
        self.hello = self.c.run(until='READY\r' if unit else None, limit=10**9)

    def say(self, line, limit=3 * 10**9):
        """Type a line; what BASIC answers, without the echo and READY."""
        self.c.type(line + '\r')
        if line[0].isdigit():
            return self.c.run(limit=limit)
        out = self.c.run(until='READY\r', limit=limit).split('\n')
        return [s.strip() for s in out if s.strip() and s not in (line, 'READY')]

    def program(self, *lines):
        self.say('SCR')
        for s in lines:
            assert 'ERROR' not in self.say(s), s


def same(what, got, want):
    if got != want:
        raise SystemExit('%s: %r instead of %r' % (what, got, want))


def arithmetic(b, digits):
    """How many of + - * / are not the exact result, rounded."""
    r, ctx = random.Random(5), Context(prec=digits, rounding=ROUND_HALF_UP)
    lo, hi = 10**(digits - 1), 10**digits
    pairs = [(Decimal(r.randrange(lo, hi)).scaleb(-r.randrange(digits)), Decimal(r.randrange(lo, hi)).scaleb(-1))
             for _ in range(PAIRS)]
    b.program('10 FOR I=1 TO %d' % PAIRS, '20 READ A,B',
              '30 PRINT A+B\\PRINT A-B\\PRINT A*B\\PRINT A/B', '40 NEXT',
              *['%d DATA %s,%s' % (100 + i, p, q) for i, (p, q) in enumerate(pairs)])
    out = [Decimal(s) for s in b.say('RUN')]
    same('results', len(out), 4 * PAIRS)
    bad = [0] * 4
    for i, (p, q) in enumerate(pairs):
        for k, w in enumerate((ctx.add(p, q), ctx.subtract(p, q), ctx.multiply(p, q), ctx.divide(p, q))):
            got = out[4 * i + k]
            bad[k] += got != w
            if abs(got - w) > 9 * Decimal(1).scaleb(w.adjusted() - digits + 1):
                raise SystemExit('%s and %s: %s instead of %s' % (p, q, got, w))
    return bad


def one(digits):
    text = []
    coms = ['NSBAS%d' % digits, 'FPBAS%d' % digits]
    if digits == 8:                             # from the source, and the disk's own
        coms = ['FPBASIC'] + (['NSBASIC', 'FPDISK'] if built('NSBASIC') else [])
    for com in coms:
        with tempfile.TemporaryDirectory() as d:
            b = Basic(com, d, new=True)
            assert '%d digit' % digits in b.hello, b.hello
            same('size of the disk', os.path.getsize(os.path.join(d, 'NSBASIC.NSI')), 358400)
            bad = arithmetic(b, digits)
            same(com + ' + * /', bad[0:1] + bad[2:], [0, 0, 0])     # - may differ in the last digit
            same('1/0', b.say('PRINT 1/0'), ['DIVIDE ZERO ERROR'])
            same('overflow', b.say('PRINT 1E60*1E60'), ['NUMERIC OV ERROR'])
            x = [float(b.say('PRINT RND(-1)')[0]) for _ in range(3)]
            assert len(set(x)) > 1 and all(0 <= v < 1 for v in x), x
            b.program('10 OPEN#0,"DATA"', '20 FOR I=1 TO 200\\WRITE#0,I/4,"LINE"\\NEXT', '30 CLOSE#0',
                      '40 OPEN#1,"DATA"\\T=0', '50 FOR I=1 TO 200\\READ#1,X,A$', '60 IF A$<>"LINE" THEN 90',
                      '70 T=T+X\\NEXT\\CLOSE#1', '80 PRINT T\\END', '90 PRINT "BAD"')
            same('CREATE', b.say('CREATE "DATA",20'), [])
            same('NSAVE', b.say('NSAVE PROG'), [])
            same('data file', b.say('RUN'), ['5025'])
            same('CAT', [s.split()[0] for s in b.say('CAT')], ['DATA', 'PROG'])
            # the disk outlives the program
            b.c.type('BYE\r')
            b.c.run()
            assert b.c.exited, 'BYE'
            assert (b.unit.ops > 0) == com.startswith('FP'), b.unit.ops
            b = Basic(com, d, tail='NSBASIC')
            same('LOAD', b.say('LOAD PROG'), [])
            same('LIST', b.say('LIST 80,80'), ['80 PRINT T\\END'])
            same('DESTROY', b.say('DESTROY "DATA"'), [])
            same('CAT', [s.split()[0] for s in b.say('CAT')], ['PROG'])
        text.append('%s: %d subtractions of %d differ from the exact result in the last digit' % (com, bad[1], PAIRS))
        if com.startswith('FP'):
            assert 'needs the floating point unit' in Basic(com, HERE, unit=False).hello
    return '\n'.join(text)


def built(com):
    return os.path.exists(os.path.join(HERE, 'build', com + '.COM'))


def main():
    if not built('FPBASIC'):
        sys.exit('no programs in build/: make first')
    every = built('NSBASIC')
    with ProcessPoolExecutor(4) as pool:
        for text in pool.map(one, (8, 10, 12, 14) if every else (8,)):
            print(text)
    print('ok' if every else 'ok, but only FPBASIC: the others need a copy of the North Star disk')


if __name__ == '__main__':
    main()
