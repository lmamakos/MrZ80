#!/usr/bin/env python3
"""Test the programs in build/ in the CP/M emulator: arithmetic against exact results, programs and
data files on a North Star disk or, for the programs with a C before the name, in CP/M files, and
the errors.  The versions for the floating point unit use its model (tools/gamedev.py).
check_cpm.py has more about CP/M files, on real versions of CP/M.
Both precisions at the same time, a few seconds."""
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
    for com in ('NSBASIC', 'FPBASIC') if digits == 8 else ('NSBAS%d' % digits, 'FPBAS%d' % digits):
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


def files(digits):
    """The programs whose files are CP/M's."""
    n = digits // 2 + 1                         # bytes of a number
    for com in ('CNSBASIC', 'CFPBASIC') if digits == 8 else ('CNSBAS%d' % digits, 'CFPBAS%d' % digits):
        with tempfile.TemporaryDirectory() as d:
            def data(name):
                with open(os.path.join(d, name), 'rb') as h:
                    return h.read()

            b = Basic(com, d)
            say = b.say
            assert '%d digit' % digits in b.hello, b.hello
            bad = arithmetic(b, digits)
            same(com + ' + * /', bad[0:1] + bad[2:], [0, 0, 0])
            # programs
            same('CAT of nothing', say('CAT'), [])
            b.program('10 PRINT "ONE"', '20 END')
            same('SAVE of a new name', say('SAVE ONE'), ['ARG ERROR'])
            same('NSAVE', say('NSAVE ONE'), [])
            same('NSAVE of an old name', say('NSAVE one'), ['ARG ERROR'])
            assert data('ONE.NSB').endswith(b'\x01') or b'\r\x01' in data('ONE.NSB'), data('ONE.NSB')
            say('10 PRINT "TWO"')
            say('15 REM ' + 'X' * 60)
            for k in range(5):
                say('%d REM %s' % (30 + k, 'Y' * 60))
            same('SAVE', say('SAVE A:ONE.NSB'), [])
            same('length', len(data('ONE.NSB')), 512)
            same('no temporary file', sorted(os.listdir(d)), ['ONE.NSB'])
            same('SCR', say('SCR'), [])
            same('LOAD', say('LOAD ONE,1'), [])
            same('RUN', say('RUN'), ['TWO'])
            b.program('100 PRINT "THREE"')
            same('APPEND', say('APPEND ONE'), ['LINE NUMBER ERROR'])
            b.program('1 PRINT "THREE"', '2 CHAIN "ONE"')
            same('CHAIN', say('RUN'), ['THREE', 'TWO'])
            for line, want in (('LOAD NONE', 'ARG'), ('LOAD ONE.BAK', 'TYPE'), ('NSAVE A*', 'ARG'),
                               ('NSAVE LONGERNAME', 'ARG'), ('NSAVE X.LONG', 'ARG'), ('NSAVE', 'ARG'),
                               ('NSAVE A=B', 'ARG'), ('NSAVE X,0', 'ARG'), ('CREATE "ONE.NSB",1', 'FILE'),
                               ('CREATE "Q:X",1', 'FILE'), ('OPEN#0,"NONE"', 'FILE'), ('OPEN#0,"ONE"', 'TYPE'),
                               ('DESTROY "NONE"', 'FILE'), ('OPEN#0,"ONE?"', 'FILE')):
                same(line, say(line), [want + ' ERROR'])
            same('LIST after errors', say('LIST 10,10'), ['10 PRINT "TWO"'])
            # data
            same('CREATE', say('CREATE "DATA",3'), [])
            same('a new file', data('DATA'), b'\x01' * 768)
            same('FILE', say('PRINT FILE("DATA"),FILE("ONE"),FILE("ONE.NSB"),FILE("NONE")'), ['3 2 2 -1'])
            b.program('10 OPEN#0,"DATA",S\\PRINT S,TYP(0)', '20 FOR I=1 TO 200\\WRITE#0,I/4,"LINE"\\NEXT',
                      '30 PRINT FILEPTR(0)', '40 CLOSE#0\\OPEN#1,"DATA"\\T=0',
                      '50 IF TYP(1)=0 THEN 70', '60 READ#1,X,A$\\T=T+X\\GOTO 50',
                      '70 PRINT T,A$', '80 PRINT FILEPTR(1)')
            size = 200 * (n + 6)
            same('data file', say('RUN'), ['3 0', str(size), '5025LINE', str(size)])
            blocks = size // 256 + 1
            same('it grew', len(data('DATA')), 256 * blocks)
            same('FILESIZE', say('PRINT FILESIZE(1)'), [str(blocks)])
            same('open files stay', say('DESTROY "DATA"'), ['FILE ERROR'])
            # far behind the end, and what is between; bytes; two numbers for one file
            b.program('10 OPEN#0,"DATA"\\WRITE#0%10000,&7,&8,NOENDMARK', '20 READ#0%9000,&A\\READ#0%10001,&B',
                      '30 OPEN#1,"DATA",S\\READ#1%10000,&C', '40 PRINT A,B,C,S,FILESIZE(0)',
                      '50 ERRSET 70,L,E\\READ#0%10240,&A', '60 PRINT "BAD"', '70 READ#0%10300,&A')
            same('random access', say('RUN'), ['1 8 7 40 40', 'OUT OF BOUNDS ERROR IN LINE 70'])
            say('PRINT')                        # after an error comes the line, to be edited
            same('the gap', data('DATA')[256 * blocks:10002], b'\x01' * (10000 - 256 * blocks) + b'\x07\x08')
            same('CAT', say('CAT'), ['DATA            40', 'ONE.NSB          2'])
            same('CAT names', say('CAT *.nsb') + say('CAT D*') + say('CAT A:O?E') + say('CAT X') + say('CAT 1'),
                 ['ONE.NSB          2', 'DATA            40', 'ONE.NSB          2', 'DATA            40',
                  'ONE.NSB          2'])
            say('CLOSE#0')
            say('CLOSE#1')
            same('DESTROY', say('DESTROY "DATA"') + say('CREATE "EMPTY",0') + say('CREATE "T",2,2'), [])
            same('the directory', sorted(os.listdir(d)), ['EMPTY', 'ONE.NSB', 'T.NSB'])
            # CP/M would stop the program if it wrote to these
            os.chmod(os.path.join(d, 'ONE.NSB'), 0o444)
            same('read only file', say('SAVE ONE') + say('DESTROY "ONE"'), ['FILE ERROR'] * 2)
            os.chmod(os.path.join(d, 'ONE.NSB'), 0o644)
            b.c.ro_drives = 1
            same('read only disk', say('SAVE ONE') + say('CREATE "N",1') + say('DESTROY "T"'), ['FILE ERROR'] * 3)
            say('OPEN#0,"EMPTY"')
            say('WRITE#0,1')                    # it goes to the disk when BASIC is READY
            assert 'DISK ACCESS ERROR' in say('PRINT 5'), 'read only data'
            say('CLOSE#0')
            b.c.ro_drives = 0
            same('the directory', sorted(os.listdir(d)), ['EMPTY', 'ONE.NSB', 'T.NSB'])
            b.c.type('BYE\r')
            b.c.run()
            assert b.c.exited, 'BYE'
            # a program from CP/M's command line
            b = Basic(com, d, tail='ONE')
            same('program on the command line', b.hello.replace('\n', ' ').split(), ['TWO', 'READY'])
            c = CPM(os.path.join(HERE, 'build', com + '.COM'), drive=d, tail='NONE', block=True)
            gamedev.GameDevices(c, vdp=False)
            assert 'no such program' in c.run() and c.exited
    return 'CP/M files, %d digits: ok' % digits


def copy():
    """NSCOPY: what BASIC saved on a North Star disk, as CP/M files for the other BASIC."""
    def nscopy(tail):
        c = CPM(os.path.join(HERE, 'build', 'NSCOPY.COM'), drive=d, tail=tail)
        out = c.run()
        assert c.exited, out
        return out.split('\n')

    with tempfile.TemporaryDirectory() as d:
        b = Basic('NSBASIC', d, new=True)
        b.program('10 OPEN#0,"DATA"', '20 FOR I=1 TO 200\\READ#0,A,A$\\T=T+A\\NEXT', '30 PRINT T,A$')
        b.say('CREATE "DATA",20')
        same('NSAVE', b.say('NSAVE SUMUP'), [])
        b.say('CREATE "a.b",1,7')
        b.program('10 OPEN#0,"DATA"', '20 FOR I=1 TO 200\\WRITE#0,I,"LINE"\\NEXT', '30 CLOSE#0')
        same('data', b.say('RUN'), [])
        same('NSCOPY, list', nscopy('NSBASIC'), ['DATA       20 blocks  type    3', 'SUMUP       1 blocks  type    2',
                                                 'a.b         2 blocks  type    7', ''])
        assert nscopy('NSBASIC NONE')[0].startswith('There is no such file')
        assert nscopy('NONE *')[0].startswith('There is no such disk')
        same('NSCOPY, one', nscopy('NSBASIC SUMUP'), ['SUMUP    to SUMUP.NSB', ''])
        same('NSCOPY, all', nscopy('NSBASIC.NSI *'), ['DATA     to DATA', 'SUMUP    to SUMUP.NSB  is there already',
                                                       'a.b      to A-B', ''])
        same('files', {f: os.path.getsize(os.path.join(d, f)) for f in os.listdir(d)},
             {'NSBASIC.NSI': 358400, 'DATA': 5120, 'SUMUP.NSB': 256, 'A-B': 512})
        b = Basic('CNSBASIC', d)
        same('a copied program', b.say('LOAD SUMUP') + b.say('RUN'), ['20100LINE'])
    return 'NSCOPY: ok'


def main():
    with ProcessPoolExecutor(4) as pool:
        for job in [pool.submit(f, n) for f in (one, files) for n in (8, 14)] + [pool.submit(copy)]:
            print(job.result())
    print('ok')


if __name__ == '__main__':
    main()
