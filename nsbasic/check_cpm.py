#!/usr/bin/env python3
"""Test the BASIC that keeps its files in CP/M's on real versions of CP/M: 2.2, ZSDOS and CP/M 3, which
RomWBW boots in the emulator (tools/wbwsim.py) from a copy of its combined disk image.  Afterwards the
files are read from the image by cpmtools, which also has to find the disk in order.

Needs RomWBW (`make romwbw`) and cpmtools.  The emulator for RomWBW has no floating point unit, so this is
CNSBASIC.  All three at the same time, about half a minute.  ROMWBW= names another RomWBW tree.
"""
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'tools'))
import wbwsim                               # noqa: E402

ROMWBW = os.environ.get('ROMWBW', os.path.expanduser('~/RomWBW'))
COMBO = os.path.join(ROMWBW, 'Binary', 'hd1k_combo.img')
SLICE = 8 << 20                             # a slice, behind 1 MB at the beginning
SYSTEMS = (0, 'CP/M 2.2'), (1, 'ZSDOS'), (3, 'CP/M 3')


def tool(*a):
    p = subprocess.run(a, capture_output=True, text=True, cwd=os.path.join(ROMWBW, 'Tools', 'cpmtools'))
    if p.returncode or p.stderr:
        raise SystemExit('%s: %s' % (' '.join(a), p.stderr))
    return p.stdout


def one(system):
    number, name = system

    def same(what, got, want):
        if got != want:
            raise SystemExit('%s, %s: %r instead of %r' % (name, what, got, want))

    with tempfile.TemporaryDirectory() as d:
        disk, part = os.path.join(d, 'disk.img'), os.path.join(d, 'slice.img')
        with open(COMBO, 'rb') as h:
            image = bytearray(h.read())
        at = (1 << 20) + number * SLICE
        with open(part, 'wb') as h:
            h.write(image[at:at + SLICE])
        tool('cpmcp', '-f', 'wbw_hd1k', part, os.path.join(HERE, 'build', 'CNSBASIC.COM'), '0:CNSBASIC.COM')
        with open(part, 'rb') as h:
            image[at:at + SLICE] = h.read()
        with open(disk, 'wb') as h:
            h.write(image)
        del image

        w = wbwsim.Wbw(img=disk)
        w.boot()

        def say(line, limit=600000):
            """What comes back, without the echo and READY."""
            # a program that only looks for control C seems to wait for input, so wait for READY
            to_basic = not line[0].isdigit() and line.split()[0] not in ('CNSBASIC', 'BYE', 'STAT', 'SET')
            text, ok = w.send(line, limit=limit, until='READY\r' if to_basic else None)
            if not ok:
                raise SystemExit('%s: no end of %r: %r' % (name, line, text[-300:]))
            return [s.strip() for s in text.split('\n') if s.strip() and s.strip() not in (line, 'READY')]

        say('2.%d' % number)
        hello = say('CNSBASIC')
        assert any('8 digit precision' in s for s in hello), (name, hello)
        for s in ('10 PRINT "ONE"', '20 REM ' + 'X' * 60, '30 REM ' + 'X' * 60, '40 REM ' + 'X' * 60,
                  '50 REM ' + 'X' * 60):
            say(s)
        same('NSAVE', say('NSAVE ONE') + say('NSAVE TWO'), [])
        say('10 PRINT "TWO"')
        same('SAVE', say('SAVE TWO'), [])
        same('CAT', say('CAT *.NSB'), ['ONE.NSB          2', 'TWO.NSB          2'])
        same('LOAD', say('LOAD ONE') + say('RUN'), ['ONE'])
        same('no such file', say('LOAD NONE') + say('SAVE NONE'), ['ARG ERROR'] * 2)
        say('SCR')
        # a file of 80 KB, which has several extents, written one after the other, then here and there
        same('CREATE', say('CREATE "DATA",2'), [])
        for s in ('10 OPEN#0,"DATA"\\FOR I=1 TO 320\\WRITE#0%256*I-5,I,NOENDMARK\\NEXT\\CLOSE#0',
                  '20 OPEN#0,"DATA",S\\OPEN#1,"DATA"\\T=0\\FOR I=320 TO 1 STEP -7\\READ#0%256*I-5,A',
                  '30 READ#1%256*(321-I)-5,B\\T=T+ABS(A-I)+ABS(B-321+I)\\NEXT\\PRINT S,T',
                  '40 WRITE#1%200000,&9,NOENDMARK\\READ#1%150000,&A\\READ#1%200000,&B',
                  '50 PRINT A,B,FILESIZE(1)\\CLOSE#1\\CLOSE#0'):
            say(s)
        same('a large file', say('RUN'), ['320 0', '1 9 782'])
        same('CAT', say('CAT D?TA'), ['DATA           782'])
        # the RAM disk is full before this is done; nothing of it stays there
        before = say('CAT B:')
        same('full disk', say('CREATE "B:BIG",9000', 3000000), ['FILE ERROR'])
        same('the full disk', say('CAT B:'), before)
        for s in ('10 CREATE "B:FILL",1\\OPEN#0,"B:FILL"', '20 ERRSET 40,L,E\\FOR I=1 TO 90000 STEP 8',
                  '30 WRITE#0%I*256,&1,NOENDMARK\\NEXT', '40 PRINT "FULL"'):
            say(s)
        out = say('RUN', 3000000)
        same('a file that fills the disk', out[:1], ['FULL'])
        same('SAVE to a full disk', say('NSAVE B:P')[-1:], ['DISK ACCESS ERROR'])
        say('CLOSE#0')
        left = [s for s in say('CAT B:') if s not in before]
        same('what is on the full disk', [s.split()[0] for s in left], ['FILL'])
        same('DESTROY', say('DESTROY "B:FILL"') + say('NSAVE P,2') + say('DESTROY "B:P"'), [])
        same('wrong name', say('NSAVE A*'), ['ARG ERROR'])
        say('BYE')
        # write protected.  CP/M would leave BASIC
        if name == 'CP/M 3':
            say('SET TWO.NSB [RO]')
        else:
            say('STAT TWO.NSB $R/O')
        say('CNSBASIC TWO')
        same('program of the command line', say('LIST 10,10'), ['10 PRINT "TWO"'])
        same('read only', say('SAVE TWO') + say('DESTROY "TWO"'), ['FILE ERROR'] * 2)
        say('BYE')
        out = say('CNSBASIC NONE')
        assert any('no such program' in s for s in out), (name, out)

        with open(disk, 'rb') as h:
            h.seek(at)
            image = h.read(SLICE)
        with open(part, 'wb') as h:
            h.write(image)
        assert not tool('fsck.cpm', '-n', '-f', 'wbw_hd1k', part).count('Error'), name
        names = tool('cpmls', '-f', 'wbw_hd1k', part, '0:*.*').lower().split()
        assert 'two.nsb' in names and not any('$$$' in s for s in names), names
        tool('cpmcp', '-f', 'wbw_hd1k', part, '0:data', os.path.join(d, 'data'))
        with open(os.path.join(d, 'data'), 'rb') as h:
            data = h.read()
        same('length', len(data), 782 * 256)
        same('the numbers', [data[256 * i - 5:256 * i].hex() for i in (1, 77, 320)], ['1000000041', '7700000042', '3200000043'])
        same('between them', set(data[:251]) | set(data[320 * 256:200000]), {1})
    return '%s: ok' % name


def main():
    for f in (COMBO, wbwsim.ROM, os.path.join(HERE, 'build', 'CNSBASIC.COM')):
        if not os.path.exists(f):
            sys.exit('no ' + f)
    with ProcessPoolExecutor(3) as pool:
        for text in pool.map(one, SYSTEMS):
            print(text)


if __name__ == '__main__':
    main()
