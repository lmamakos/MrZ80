#!/usr/bin/env python3
"""Pack text files with tools/mkforthlib.py and load them in every Forth.

  - the --image output, mounted, in standalone CamelFORTH (z80sim)
  - the --after output as the RAM disk, and as the block file of CamelFORTH
    under CP/M (bench/life/cpmsim.py)
  - the plain output in the SSP monitor's loader (qforth, with the port of
    sim/ssp/loader_test.py)
Needs what check.py needs, and `make -C forth` for camel80cpm.com.
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../../..'))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(ROOT, d) for d in ('tools', 'sim/ssp', 'bench/life')]
import loader_test                                 # noqa: E402
from cpmsim import CPM                             # noqa: E402
from qforth import QForth                          # noqa: E402
from z80sim import Z80Forth, build_kernel          # noqa: E402

FORTHBLK = os.path.join(ROOT, 'forth/blocks/forth.blk')
FILES = {
    'one.fth': b'\\ one.fth -- the first file\n: ONE 1111 ;\nONE .\n',
    # longer than a block, CR LF, no line end after the last line
    'two.fth': b'( the second file )\r\n' + b'\\ filler\r\n' * 300 + b'2222 .',
    'three.fth': b': THREE 3333 ;\nTHREE .\n',
}
fails = []


def check(name, text, wanted, absent=()):
    bad = [w for w in wanted if w not in text] + [w for w in absent if w in text]
    print('%-44s %s' % (name, 'ok' if not bad else 'FAIL %r in %r' % (bad, text)))
    if bad:
        fails.append(name)


def session(where, send, at):
    """The same commands everywhere; the index is at block `at`."""
    out = send('%d LISTT' % at)
    check(where + ': index', out, ['%5d  one.fth    the first file' % (at + 1),
                                   '%5d  two.fth    the second file' % (at + 2),
                                   '%5d  three.fth' % (at + 5)])
    check(where + ': a file on its own', send('%d LOADT' % (at + 1)), ['1111'], ['2222', '3333'])
    check(where + ': a file of three blocks', send('%d LOADT' % (at + 2)), ['2222'], ['3333'])
    check(where + ': index loads --load files', send('%d LOADT' % at), ['3333'], ['1111', '2222'])
    check(where + ': the same in hex', send('HEX') + send('%X LOADT' % at) + send('DECIMAL'),
          ['3333'], ['1111', '2222'])


def pack(tmp, out, *opts):
    r = subprocess.run([sys.executable, '-B', os.path.join(ROOT, 'tools/mkforthlib.py'), '-o', out,
                        '--load', 'three.fth', *opts, *FILES], cwd=tmp, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def camel(**kw):
    f = Z80Forth(build_kernel(), **kw)
    for cmd in ('0 LOAD', '1 LOAD', 'blocks'):
        f.send(cmd, limit=20000)
    return lambda line: f.send(line)[0]


def main():
    tmp = tempfile.mkdtemp(prefix='lib_check.')
    path = lambda n: os.path.join(tmp, n)
    for n, data in FILES.items():
        open(path(n), 'wb').write(data)
    for out, opts in (('lib.fth', ()), ('LIB.IMG', ('--image',)), ('WORK.BLK', ('--after', FORTHBLK))):
        rc, text = pack(tmp, out, *opts)
        if rc:
            sys.exit('FAIL: mkforthlib: ' + text)
    check('an existing image is not replaced', pack(tmp, 'LIB.IMG', '--image')[1], ['exists'])
    base = os.path.getsize(FORTHBLK) // 1024

    send = camel(blk=FORTHBLK, img=path('LIB.IMG'))
    check('image: slice label', send('0 1 VOLUME') + send('.SLICES'), ['0 LIB'])
    session('image', send, 0)
    session('RAM disk', camel(blk=path('WORK.BLK')), base)

    c = CPM(os.path.join(ROOT, 'forth/camel80cpm.com'), drive=tmp, tail='WORK.BLK', block=True)
    c.run()

    def cpm(line):
        c.type(line + '\n')
        return c.run()
    for cmd in ('0 LOAD', '1 LOAD', 'blocks'):
        cpm(cmd)
    session('CP/M', cpm, base)

    q = QForth(loads=[(path('lib.fth'), loader_test.AT)])
    q.line('compiletoflash')
    lines = loader_test.PORT.splitlines()
    for f in ('ssp/fw/apps/loader-port.fs', 'forth/storage/loader.fth', 'ssp/fw/apps/loader.fs'):
        lines += open(os.path.join(ROOT, f)).read().splitlines()
    for l in lines:
        if l.strip() and not l.lstrip().startswith('\\') and not q.line(l.rstrip())[1]:
            sys.exit('FAIL: compiling %r' % l)
    q.line('compiletoram')
    q.line('ld-whole $%x t-base ! %d t-size ! 1 t-gen +!'
           % (loader_test.AT, os.path.getsize(path('lib.fth'))))
    session('SSP', lambda line: q.line(line)[0], 0)
    q.close()
    print('FAILED: %d' % len(fails) if fails else 'ALL TESTS PASS')
    sys.exit(1 if fails else 0)


main()
