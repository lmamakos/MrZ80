#!/usr/bin/env python3
"""Emulator regression for GLIFE, Conway's Life on the bitmap graphics page.

Usage:  forth/life/glife_check.py [picture.png]      (after make -C forth/blocks)

Runs blocks 144-156 in tools/z80sim.py on both bootable kernels, camel80 and camelf, with
the inner loops in machine code and in Forth, the four at the same time, and compares the board and every byte of the picture memory with a
reference in Python after each generation.  With a file name: also writes a picture of a
running game.  The times printed count T-states without memory wait states.
"""
import multiprocessing
import os
import random
import re
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Z80Forth, build_kernel   # noqa: E402

W, H = 160, 100
DEAD, BORN, DIED, LIVE = 0x00, 0x1C, 0xC0, 0x92
BLK = os.path.join(ROOT, 'forth/blocks/forth.blk')


def step(live):
    n = {}
    for x, y in live:
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if dx or dy:
                    k = ((x + dx) % W, (y + dy) % H)
                    n[k] = n.get(k, 0) + 1
    return {k for k, v in n.items() if v == 3 or (v == 2 and k in live)}


def picture(before, now, colors=(DEAD, BORN, DIED, LIVE)):
    """The picture memory: 51 lines of 320 bytes in each 16 KB, the rest DEAD."""
    pic = bytearray([colors[0]]) * 65536
    for x, y in before | now:
        c = bytes([colors[2 * ((x, y) in before) + ((x, y) in now)]]) * 2
        for r in (2 * y, 2 * y + 1):
            a = r // 51 * 16384 + r % 51 * 320 + 2 * x
            pic[a:a + 2] = c
    return bytes(pic)


def soup(n, rnd):
    """The cells of GSPARK."""
    live = set()

    def pick(m):
        nonlocal rnd
        rnd ^= rnd << 7 & 0xFFFF
        rnd ^= rnd >> 9
        rnd ^= rnd << 8 & 0xFFFF
        return rnd * m >> 16
    while len(live) < n:
        x = pick(W)
        live.add((x, pick(H)))
    return live


def png(path, pic):
    def rgb(c):
        r, g, b = c >> 5, c >> 2 & 7, c & 3
        return bytes((r * 255 // 7, g * 255 // 7, b * 85))
    raw = b''
    for r in range(400):
        a = r // 2 // 51 * 16384 + r // 2 % 51 * 320
        raw += b'\0' + b''.join(rgb(c) * 2 for c in pic[a:a + 320])

    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 640, 400, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def session(job):
    custom, forth = job
    out, name = [], ('camelf' if custom else 'camel80') + (', Forth' if forth else ', code')
    f = Z80Forth(build_kernel(custom), blk=BLK, custom=custom)

    def check(what, ok):
        out.append(('ok   ' if ok else 'FAIL ') + name + ': ' + what)

    def send(line, limit=60000):
        n = len(f.out)
        text, ok = f.send(line, limit=limit)
        if not ok or re.search(r'\S\?\s', bytes(f.out[n:]).decode('latin1')):
            raise RuntimeError('%s: %r gave %r' % (name, line, text[-200:]))
        return text

    def number(expr):
        return int(send(expr + ' U.').split()[-2])

    def cells(before=False):
        raw = f.peek(gb, 4242)
        return {(x, y) for y in range(H) for x in range(W)
                if raw[y * 42 + x // 8 + 22 * before] >> (x & 7) & 1}

    def same(now, before, **kw):
        return cells() == now and cells(True) == before and bytes(f.pic) == picture(before, now, **kw)

    def follow(what, now, gens):
        """gens generations one by one from `now`; -> the last two boards"""
        before, bad = set(), []
        for g in range(1, gens + 1):
            before, now = now, step(now)
            send('1 GRUN')
            if not same(now, before):
                bad.append(g)
        check('%s: board and picture, %d generations' % (what, gens), not bad)
        return before, now

    try:
        send('INIT')
        send('DECIMAL')
        here = number('HERE')
        send('144 151 THRU')
        gb = number('GB')
        if forth:
            send('152 156 THRU')
            send('GFORTH')
        out.append('     %s: %d bytes of dictionary, to %d' % (name, number('HERE') - here, number('HERE')))
        f.pic[:] = random.Random(1).randbytes(65536)
        f.periph.bm_first = 7

        send('GCLEAR')
        check('GCLEAR', bytes(f.pic) == bytes(65536) and not cells() and f.periph.bm_first == 0
              and f.periph.bm_ctl == 0)
        # a glider across the corner, where both edges meet, and a blinker on two pages of
        # the picture
        now = {((x + 157) % W, (y + 97) % H) for x, y in ((1, 0), (2, 1), (0, 2), (1, 2), (2, 2))}
        now |= {(80, 24), (80, 25), (80, 26)}
        for x, y in sorted(now):
            send('%d %d GPLANT' % (x, y))
        check('GPLANT', cells() == now)
        follow('glider over the corner', now, 24)
        check('GRUN leaves the picture on', f.periph.bm_ctl == 0x80)

        send('GCLEAR 1234 GSEED 4000 GSPARK')
        now = soup(4000, 1234)
        check('GSPARK: the reference cells', cells() == now)
        before, now = follow('soup', now, 12)
        t = f.tracker.now()
        more = 5 if forth else 20
        send('%d GRUN' % more)
        ticks = (f.tracker.now() - t) / more
        out.append('     %s: about %.0f ms a generation at 25 MHz, %.0f at 10 MHz'
                   % (name, ticks / 25000, ticks / 10000))
        for _ in range(more):
            before, now = now, step(now)
        check('soup: %d more at once' % more, same(now, before))
        image = bytes(f.pic)

        send('GCLEAR 9 GSEED 0 GSPARK 0 GRUN')
        check('no cells, no generations', not cells() and bytes(f.pic) == bytes(65536))
        send('1 2 3 4 GCOLORS GCLEAR 10 10 GPLANT 11 10 GPLANT 12 10 GPLANT 2 GRUN')
        a, b = {(10, 10), (11, 10), (12, 10)}, {(11, 9), (11, 10), (11, 11)}
        check('GCOLORS', same(a, b, colors=(1, 2, 3, 4)))
        send('0 28 192 146 GCOLORS')
        check('GSPARK: at most half the board',
              number('GCLEAR 5 GSEED 60000 GSPARK DEPTH') == 0 and len(cells()) == W * H // 2)

        # the game: runs until a key, then the terminal comes back
        n = len(f.out)
        f.inq.extend(b'3000 77 %s!\r' % (b'FLIFE' if forth else b'GLIFE'))
        t = f.tracker.now()
        while f.periph.bm_ctl != 0x80 and f.tracker.now() - t < 5e8:
            f.m.ticks_to_stop = 100000
            f.m.run()
        out.append('     %s: %.1f s at 25 MHz until the picture is on' % (name, (f.tracker.now() - t) / 25e6))
        f.m.ticks_to_stop = 100000000
        f.m.run()
        check('GLIFE!: runs with the picture on', f.periph.bm_ctl == 0x80 and b'ok' not in f.out[n + 15:])
        f.inq.extend(b' ')
        f.settle(limit=60000)
        m = re.search(rb'(\d+) generations, \d+ ms each\s+ok', bytes(f.out[n:]))
        check('GLIFE!: a key ends it', bool(m) and f.periph.bm_ctl == 0)
        now, before = soup(3000, 77), set()
        for _ in range(int(m.group(1)) if m else 0):
            before, now = now, step(now)
        check('GLIFE!: board and picture after %s generations' % (m and m.group(1).decode()),
              same(now, before))
        check('data stack empty', number('DEPTH') == 0)
        if forth:
            t = send('1 GCOMPARE')
            out.append('     %s: %s' % (name, t.split('\n')[1]))
            check('GCOMPARE: the same boards', 'machine code' in t and 'DIFFER' not in t)
            check('GCOMPARE: the terminal is back', f.periph.bm_ctl == 0)

        f.periph.bm_ctl = None
        text, _ = f.send('100 1 GLIFE!')
        check('a core without the page', 'no bitmap graphics' in text)
        return out, image
    except (RuntimeError, ValueError, IndexError) as e:
        return out + ['FAIL ' + str(e)], None


def main():
    with multiprocessing.Pool(4) as pool:
        results = pool.map(session, [(c, f) for f in (False, True) for c in (False, True)], 1)
    for out, image in results:
        print('\n'.join(out))
    if len(sys.argv) > 1 and results[0][1]:
        png(sys.argv[1], results[0][1])
    bad = any(line.startswith('FAIL') for out, _ in results for line in out)
    print('FAILED' if bad else 'ALL TESTS PASS')
    sys.exit(bad)


if __name__ == '__main__':
    main()
