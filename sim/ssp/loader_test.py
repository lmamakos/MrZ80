#!/usr/bin/env python3
"""loader_test.py -- the SSP Forth source loader (ssp/fw/apps/loader.fs) on qemu.

The loader core runs unchanged; only its port is replaced: the "file" is a
region of guest DRAM instead of the SDRAM window.  Covers both text formats,
nesting, error recovery, listing, BLOCK, and tools/mkforthlib.py.

usage: sim/ssp/loader_test.py          (make -C sim loader)
"""
import os
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from qforth import QForth                       # noqa: E402
from mkforthlib import build                    # noqa: E402

AT = 0x80100000                                 # test images, in free guest DRAM

PORT = """
0 variable t-base
0 variable t-size
0 variable t-gen
: ld-read ( off addr u -- f )  >r >r t-base @ + r> r> move true ;
: ld-size ( -- u )  t-size @ ;
: ld-gen ( -- u )  t-gen @ ;
: ld-flags ( -- u )  2 ;
"""


def row(text):
    assert len(text) <= 64, text
    return text.ljust(64).encode()


def blocks(*bodies):
    """Each body is a list of rows; one 1 KB block each."""
    out = b''
    for rows in bodies:
        out += b''.join(row(r) for r in rows).ljust(1024)
    return out


def nul(data):
    return data + b'\0' * (1024 - len(data) % 1024)


IMAGES = {
    'lf': b': sq dup * ;\n\\ comment line\n\n: cube\n  dup sq\n  * ;\n3 cube .',
    'crlf': b': a1 11 ;\r\n\t: a2 a1 2 * ;\r\na2 .\r\n',
    'eofz': b'1 .\n2 .\x1a 3 .\n',
    'long': b'1 .\n' + b' ' * 300 + b'\n2 .\n',
    'max': b' ' * 252 + b'7 .\r\n',
    'cross': b'\\ ' + b'x' * 200 + b'\n' + b''.join(b'\\ %04d\n' % i for i in range(200)) + b'77 .\n',
    'err': b': ok1 1 ;\nnosuchword\n: ok2 2 ;\n',
    'cls': blocks([': two 2 ;', '\\ comment hides only its own row', ': four two two + ;'],
                  ['four .'],
                  ['10', '.']),
    'clserr': blocks(['1 drop', '', 'bogus']),
    'nest': nul(b'1 loadt 42 .\n') + nul(b': inner 5 ;\ninner .\n'),
    'deep': nul(b'0 loadt\n'),
    'thru': blocks(['1 2 thru'], ['100'], ['23 + .']),
    'auto': build([('t.fs', b': auto-t 31 ;\n')], ['t.fs']),
    'lib': build([('one.fs', b': one 1 ;\none .\n'),
                  ('two.fs', b'\\ ' + b'-' * 100 + b'\n' + b'\\ pad\n' * 200 + b'2 .\n')]),
}


def main():
    work = tempfile.mkdtemp(prefix='loader_test.')
    at, where, loads = AT, {}, []
    for name, data in IMAGES.items():
        path = os.path.join(work, name)
        with open(path, 'wb') as f:
            f.write(data)
        where[name] = (at, len(data))
        loads.append((path, at))
        at += (len(data) + 4095) // 4096 * 4096

    src = PORT.splitlines()
    for f in ('ssp/fw/apps/loader-port.fs', 'forth/storage/loader.fth', 'ssp/fw/apps/loader.fs'):
        src += open(os.path.join(ROOT, f)).read().splitlines()
    q = QForth(loads=loads)
    failures = []

    def send(text, quiet=0.4):
        return q.line(text, quiet=quiet)[0]

    def use(name):
        at, size = where[name]
        send('ld-whole $%x t-base ! %d t-size ! 1 t-gen +!' % (at, size))

    def expect(cmd, *wanted, absent=()):
        out = send(cmd, 10 if 'ok.' in wanted else 0.4)     # long comments load silently
        shown = out[len(cmd):]                  # past the echo
        for w in wanted:
            if w not in shown:
                failures.append('%s: missing %r in %r' % (cmd, w, shown))
        for w in absent:
            if w in shown:
                failures.append('%s: unexpected %r in %r' % (cmd, w, shown))

    # compiled to flash, as in the ROM
    send('compiletoflash')
    for line in src:
        line = line.rstrip()
        if not line.strip() or line.lstrip().startswith('\\'):
            continue
        out, ok = q.line(line)
        if not ok:
            sys.exit('FAIL: compiling: %r -> %r' % (line, out))
    send('compiletoram')

    use('lf')
    expect('0 loadt', '27 ', 'ok.')
    expect('depth .', '0 ')
    use('crlf')
    expect('0 loadt', '22 ', 'ok.')
    use('eofz')
    expect('0 loadt', '1 2 ', 'ok.', absent=('3 ',))         # as a CP/M text file ends
    use('long')
    expect('0 loadt', '1 ', 'LINE TOO LONG', 'STOPPED IN BLOCK 0 LINE 2')
    expect('depth . 5 .', '0 5 ', 'ok.')
    use('max')
    expect('0 loadt', '7 ', 'ok.')
    use('cross')
    expect('0 loadt', '77 ', 'ok.')
    use('err')
    expect('0 loadt', 'nosuchword not found', 'STOPPED IN BLOCK 0 LINE 2')
    expect('ok1 .', '1 ', 'ok.')
    expect('ok2', 'not found')
    use('lf')
    expect('0 loadt', '27 ', 'ok.')             # loads again after an error
    expect('nosuchword', 'not found', absent=('STOPPED',))      # hook restored

    use('cls')
    expect('0 load', 'ok.')
    expect('four .', '4 ')
    expect('1 load', '4 ', 'ok.')
    expect('0 1 thru', '4 ', 'ok.')
    expect('2 load', '10 ', 'ok.')              # a number on one row, used on the next
    expect('7 8 2 load . .', '8 7 ')            # the data stack is the loaded code's
    expect('0 list', ' 0 | : two 2 ;', ' 2 | : four two two + ;', '15 | ')
    expect('3 load', 'BLOCK OUTSIDE FILE')
    use('clserr')
    expect('0 load', 'bogus not found', 'STOPPED IN BLOCK 0 ROW 2')
    use('thru')
    expect('0 load', '123 ', 'ok.')
    expect('depth .', '0 ')

    use('nest')
    expect('0 loadt', '5 42 ', 'ok.')
    use('deep')
    expect('0 loadt', 'LOAD NESTED TOO DEEP', 'STOPPED IN BLOCK 0 LINE 1')
    expect('1 .', '1 ', 'ok.')

    use('lib')
    expect('0 listt', 'BLOCK  FILE', '    1  one.fs', '    2  two.fs')
    expect('0 loadt', 'ok.', absent=('not found',))      # the index is all comments
    expect('1 loadt', '1 ', 'ok.')
    expect('2 loadt', '2 ', 'ok.')
    expect('1 block 6 type', ': one ')
    expect('2 block c@ emit', '\\')
    expect('1 block 1023 + c@ .', '0 ')
    expect('99 block', 'BLOCK OUTSIDE FILE')
    expect('file-info', 'SIZE %d ' % where['lib'][1], 'ok.', absent=('NO FILE',))

    use('auto')                                 # what autoload runs
    expect('ld-auto', 'ok.')
    expect('auto-t .', '31 ')
    use('cls')                                  # one row of text, no LF or NUL
    expect('ld-classic? .', '-1 ')
    use('lib')
    expect('ld-classic? .', '0 ')
    use('crlf')
    expect('ld-classic? .', '0 ')

    q.close()
    for f in failures:
        print('FAIL: ' + f)
    print('loader: %s' % ('FAIL' if failures else 'PASS'))
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
