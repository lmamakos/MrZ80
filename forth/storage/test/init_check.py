#!/usr/bin/env python3
"""Test how CamelFORTH starts and finds its library: INIT, the tool loaders,
.UNITS and text files that end as CP/M's do; and the words that all versions
share: double numbers, ports, the MrZ80's hardware, PLATFORM.

  - both standalone kernels under tools/z80sim.py, a disk image mounted;
  - camel80cpm.com and camelf.com under bench/life/cpmsim.py, on CP/M with and
    without RomWBW's HBIOS;
  - each without a library, and with the older way of loading it.
forth/romwbw/wbw_check.py tests the same for the version in the RomWBW ROM.
Needs: pip install --user z80; make -C forth.  Exit status 1 on failure.
"""
import os
import re
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../../..'))
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'bench/life')]
import forthdisk                                   # noqa: E402
from check import make_image, normal               # noqa: E402
from cpmsim import CPM                             # noqa: E402
from z80sim import Z80Forth                        # noqa: E402

FORTHBLK = os.path.join(ROOT, 'forth/blocks/forth.blk')
AGAIN = 'THE LIBRARY IS ALREADY LOADED.'
TEXT = b': T-Z 4 5 * . ;\r\nT-Z\r\n'
# How a text file copied from CP/M ends: ^Z to the end of the record, and
# whatever was in the block before; and the two characters each on its own
ENDS = [(TEXT + b'\x1a').ljust(128, b'\x1a') + b' STALE ' * 128,
        (TEXT + b'\x1a').ljust(1024, b'\0'),
        TEXT + b'\0' + b' STALE ' * 146,
        TEXT + b'T-Z\x1a' + b' STALE ' * 145]


def library(path):
    """The block library with ENDS behind it, from block 256."""
    data = open(FORTHBLK, 'rb').read()
    assert len(data) == 256 * 1024
    with open(path, 'wb') as f:
        f.write(data + b''.join(e[:1024].ljust(1024) for e in ENDS))


class Boot:
    """A standalone kernel."""

    def __init__(self, kernel, blk, img=None):
        self.f = Z80Forth(os.path.join(ROOT, 'forth', kernel), blk=blk, img=img,
                          custom=kernel == 'camelf.bin')
        self.start = bytes(self.f.out).decode('latin1')

    def send(self, line):
        return self.f.send(line, limit=20000)[0]


class Cpm:
    """The CP/M program, with DIR as its drive."""

    def __init__(self, drive, name, kernel, **kw):
        self.c = CPM(os.path.join(ROOT, 'forth', kernel), drive=drive, tail=name, block=True,
                     custom=kernel == 'camelf.com', **kw)
        self.start = self.c.run()

    def send(self, line):
        self.c.type(line + '\n')
        return self.c.run()


def run(job):
    what, kernel = job
    cpm, hbios = kernel.endswith('.com'), what == 'hbios'
    bad = []
    if what == 'stock':                         # on a CPU without the custom instructions
        if cpm:
            c = CPM(os.path.join(ROOT, 'forth', kernel), block=True)
            text, stopped = c.run(), c.exited
        else:
            f = Z80Forth(os.path.join(ROOT, 'forth', kernel))
            text = bytes(f.out).decode('latin1')
            stopped = 'Press SPACE' not in text
        return [] if stopped and 'does not have the custom instructions' in text else [repr(text)]
    with tempfile.TemporaryDirectory(prefix='init_check.') as tmp:
        blk, img = os.path.join(tmp, 'WORK.BLK'), os.path.join(tmp, 'd.img')
        library(blk)
        make_image(img)
        with open(os.path.join(tmp, 'EMPTY.BLK'), 'wb') as f:
            f.truncate(256 * 1024)
        if cpm:
            f = Cpm(tmp, {'empty': 'EMPTY.BLK', 'nofile': 'NONE.BLK'}.get(what, 'WORK.BLK'), kernel,
                    hbios=hbios)
        else:
            f = Boot(kernel, os.path.join(tmp, 'EMPTY.BLK') if what == 'empty' else blk, img)

        def expect(line, want):
            got = normal(f.send(line), line)
            if not (want.fullmatch(got) if hasattr(want, 'fullmatch') else got == want):
                bad.append('%s: %r, not %r' % (line, got, want))

        if what in ('empty', 'nofile'):
            expect('INIT', re.compile('NO LIBRARY: .*'))
            expect('INIT', re.compile('NO LIBRARY: .*'))
            expect(': T 6 7 * . ; T', '42')
            return bad
        if cpm and 'Type INIT to load the block library.' not in f.start:
            bad.append('start: %r' % f.start)
        if what == 'old':                       # as it was done before INIT did all
            expect('0 LOAD 1 LOAD blocks', 'LOADING.. DONE')
            expect('INIT', AGAIN)
            expect('see SEE BOUNDS', re.compile(r'SEE\.\. DONE, \d+ BYTES : BOUNDS OVER \+ SWAP ;'))
            return bad
        expect('HEX INIT DECIMAL', 'LOADING.. DONE')
        expect('DEPTH .', '0')
        expect('HERE INIT HERE - .', AGAIN + ' 0')
        expect('VOL.', 'SLICE 0 UNIT 0')
        # A number wider than its column: no spaces, and not 65535 of them
        for line, want in (('-1 SPACES 0 SPACES 2 SPACES 1 .', '  1 '),
                           ('123 2 .R -45 2 .R 678 1 U.R 9 3 .R', '123-45678  9'),
                           ('99 100 INDEX', ' 99: 0| ( 099 )\n100: 0| ( 100')):
            got = f.send(line).replace('\r', '')
            if want not in got.replace(line, '', 1) or len(got) > 200:
                bad.append('%s: %r' % (line, got[:200]))
        # Double numbers, ports and the MrZ80's hardware: the same words everywhere
        expect('PLATFORM .', str(128 + (64 if kernel.startswith('camelf') else 0) + (2 if cpm else 1)))
        expect('1 2 2>R 3 2R> . . .', '2 1 3')
        expect('70000 0 D. -5 -1 D. 1 1 D. -1 -1 UD.', '4464 -5 65537 4294967295')
        expect('65535 1 1 0 D+ D. 0 1 1 0 D- D. 5 0 7 0 D- D.', '131072 65535 -2')
        expect('16960 15 3 7 M*/ D. 16960 15 -3 7 M*/ D. -7 -1 5 2 M*/ D. '
               '-1 32767 30000 30000 M*/ D.', '428571 -428571 -17 2147483647')
        expect('7 0 192 P! 193 P@ DROP 200 PC@ DROP .', '7')
        expect(': W US@ BEGIN US@ 2OVER D- 34464 1 D- NIP 0< 0= UNTIL 2DROP ;', '')
        expect('MS@ W MS@ 2SWAP D- D.', re.compile(r'10\d'))       # 100 ms
        expect('CREATE B 512 ALLOT B 512 65 FILL 3000 >PHYS B 300 MEM>PHYS '
               'B 512 ERASE 3000 >PHYS B 300 PHYS>MEM B C@ . B 299 + C@ .', '65 65')
        expect('6000 0 B RDSEC@ . B 299 + C@ . B 300 + C@ . RDSIZE D.', '0 65 0 16384')
        expect('B PERF-READ B 95 + C@ .', '0')
        if not cpm:
            expect('SVC', 'SVC?')
        elif hbios:
            expect('HBIOS? .', '-1')
            for word in ('SVC', 'API'):
                expect('4660 22136 %d 8 %s 8 RSHIFT . U. U. U.' % (0xF805, word),
                       '%d %d %d %d' % (0xF8, 0xF808, 22138, 4661))
            if f.c.calls != [(4660, 22136, 0xF805)] * 2:
                bad.append('HBIOS was called with %r' % f.c.calls)
        else:
            expect('HBIOS? .', '0')
            expect('1 2 3 8 SVC', 'NO ROMWBW HBIOS HERE')
        expect('DEPTH .', '0')
        if cpm != ('CP/M' in f.start) or ('custom instructions' in f.start) != kernel.startswith('camelf'):
            bad.append('sign-on: %r' % f.start)
        for n in range(len(ENDS)):
            expect('%d LOADT' % (256 + n), '20 20' if n == 3 else '20')
        expect('256 LISTT', '1 | : T-Z 4 5 * . ; 2 | T-Z')
        expect('DEPTH .', '0')
        if cpm:
            expect('.UNITS', '0 BLOCK FILE 260 BLOCKS 1 RAM DISK 8192 BLOCKS')
            expect('1 DEVNAME TYPE 2 DEVNAME . .', 'RAM DISK0 0')
            expect('0 1 VOLUME 5 BUFFER 1024 66 FILL UPDATE FLUSH EMPTY-BUFFERS 5 BLOCK C@ .', '66')
            if f.c.rd[5 * 1024:6 * 1024] != b'B' * 1024:
                bad.append('RAM disk: block 5 was not written')
            expect('0 0 VOLUME VOL.', 'SLICE 0 UNIT 0')
        else:
            expect('.UNITS', '0 RAM DISK 8192 BLOCKS 1 CARD IMAGE NOT MOUNTED 2 SD CARD NOT MOUNTED')
            expect('2 1 VOLUME .UNITS',
                   '0 RAM DISK 8192 BLOCKS 1 CARD IMAGE 3 SLICES 2 SD CARD NOT MOUNTED')
            expect('3 DEVNAME . .', '0 0')
        # The tools come from the library, whichever volume is current
        here = 'SLICE 0 UNIT 0' if cpm else 'SLICE 2 UNIT 1'
        for tool in ('editor', 'screen', 'see', 'disasm', 'perf'):
            expect(tool, re.compile(r'[A-Z ]+\.\. DONE, [1-9]\d{2,3} BYTES'))
        expect('VOL. DEPTH .', here + ' 0')
        expect('SEE BOUNDS', ': BOUNDS OVER + SWAP ;')
        expect('HEX 100 1 DISASM DECIMAL', re.compile('0100: .*'))
        # an error in the block that is loaded: back on the same volume
        f.send('0 0 VOLUME 99 BUFFER 1024 BLANK S" NO-SUCH" 99 BUFFER SWAP CMOVE UPDATE')
        f.send('%s VOLUME' % ('0 0' if cpm else '2 1'))
        expect('99 99 LIB-THRU', re.compile(r'NO-SUCH\? STOPPED IN BLOCK 99 ROW 0'))
        expect('VOL. DEPTH .', here + ' 0')
    return bad


JOBS = [('new', 'camel80.bin'), ('new', 'camelf.bin'), ('new', 'camel80cpm.com'),
        ('new', 'camelf.com'), ('hbios', 'camelf.com'), ('hbios', 'camel80cpm.com'),
        ('old', 'camel80.bin'), ('old', 'camel80cpm.com'),
        ('empty', 'camel80.bin'), ('empty', 'camel80cpm.com'), ('nofile', 'camelf.com'), ('stock', 'camelf.com'), ('stock', 'camelf.bin')]


def main():
    bad = []
    if forthdisk.text_image(ENDS[0]) != TEXT + b'\0':
        bad.append('forthdisk.py put --text does not end the text at ^Z')
    with ProcessPoolExecutor(max_workers=6) as pool:
        for (what, kernel), b in zip(JOBS, pool.map(run, JOBS)):
            print('%-8s %-15s %s' % (what, kernel, 'FAILED' if b else 'ok'))
            for t in b:
                print('  ' + t)
            bad += b
    print('init_check: %d failed' % len(bad))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
