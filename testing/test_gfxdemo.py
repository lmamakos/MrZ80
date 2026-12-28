#!/usr/bin/env python3
"""Run both builds of gfxdemo in the `z80` Python emulator, with a model of MMU frame 2,
the picture memory and the bitmap ports, and compare every picture with what it should
be.

    python3 testing/test_gfxdemo.py        (after make -C testing; a few seconds)

Needs the emulator package (pip install --user z80).  Exits 1 on any failure.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'utils'))
from test_mzinfo import Sim                                     # noqa: E402

ROWS = 204
PAGE = 16384
F2 = 0x8000
OWN = 0x9E                              # the page that belongs in frame 2


class Machine(Sim):
    """What is mapped in frame 2 is in the emulator's memory; the rest of the picture
    memory is in pic."""

    def __init__(self, com, bitmap=True, **kw):
        super().__init__(com, **kw)
        self.bitmap = bitmap
        self.ctl = self.first = 0
        self.pic = bytearray(random.Random(1).randbytes(4 * PAGE))
        self.own = self.own_now = random.Random(2).randbytes(PAGE)
        self.m.set_memory_block(F2, self.own)
        self.top = bytes(self.m.memory[0xC000:0xEF00])
        self.trouble = set()

    def _map(self, new):
        old, self.frames[2] = self.frames[2], new
        now = bytes(self.m.memory[F2:F2 + PAGE])
        if old >> 8 == 0x20:
            self.pic[(old & 3) * PAGE:((old & 3) + 1) * PAGE] = now
        elif old == OWN:
            self.own_now = now
        if new >> 8 == 0x20:
            self.m.set_memory_block(F2, bytes(self.pic[(new & 3) * PAGE:][:PAGE]))
        elif new == OWN:
            self.m.set_memory_block(F2, self.own_now)

    def _in(self, port):
        p = port & 0xFF
        if 0xDC <= p <= 0xDF:
            return (self.ctl, 0, self.first, 0)[p - 0xDC] if self.bitmap else 0xFF
        return super()._in(port)

    def _out(self, port, v):
        p = port & 0xFF
        if p == 0xB2:                   # the low byte clears the high one
            self._map(v)
        elif p == 0xB6:
            self._map(self.frames[2] & 0xFF | v << 8)
        elif p == 0xDC:
            self.ctl = v & 0x81
        elif p == 0xDE:
            self.first = v if v < ROWS else self.first
        else:
            self.trouble.add('wrote to port %02X' % p)

    def finish(self):
        text = self.run()
        if self.frames[2] != OWN or bytes(self.m.memory[F2:F2 + PAGE]) != self.own:
            self.trouble.add('frame 2 not as it was')
        if bytes(self.m.memory[0xC000:0xEF00]) != self.top:
            self.trouble.add('wrote above C000h')
        if self.ctl:
            self.trouble.add('the picture is still on')
        if self.m.sp != 0xF000:
            self.trouble.add('stack pointer')
        return text


class Demo(Machine):
    """seen: (control, first row, visible rows) at the end of every frame that the
    program waits for with the picture on.  script(n) -> the key at poll n, or 0."""

    def __init__(self, name, script, boot=False, bram=False, **kw):
        super().__init__(os.path.join(HERE, name), **kw)
        self.boot, self.script = boot, script
        self.seen, self.npoll, self.phase, self.key = [], 0, 0x80, 0
        if boot:
            self.m.set_memory_block(0, open(os.path.join(HERE, name), 'rb').read())
            for a in (0, 8, 0xFE00):
                self.m.clear_breakpoint(a)
            self.frames[0] = 0x2000 if bram else 0
            self.m.pc = 0

    def visible(self):
        pic = self.pic
        if self.frames[2] >> 8 == 0x20:         # what is mapped is newer
            n = self.frames[2] & 3
            pic = bytes(pic[:n * PAGE]) + bytes(self.m.memory[F2:F2 + PAGE]) + bytes(pic[(n + 1) * PAGE:])
        out = []
        for y in range(180 if self.ctl & 1 else 200):
            r = (self.first + y) % ROWS
            a = r // 51 * PAGE + r % 51 * 320
            out.append(bytes(pic[a:a + 320]))
        return out

    def poll(self):
        self.npoll += 1
        return self.script(self.npoll)

    def _in(self, port):
        p = port & 0xFF
        if p == 0xDD and self.bitmap:           # a frame passes every other read
            self.phase ^= 0x80
            if self.phase and self.ctl & 0x80:
                self.seen.append((self.ctl, self.first, self.visible()))
            return self.phase
        if self.boot and p == 0x80:
            if not self.key and self.ctl & 0x80:       # not while it prints
                self.key = self.poll()
            return 2 | (self.key != 0)
        if self.boot and p == 0x81:
            k, self.key = self.key, 0
            return k
        return super()._in(port)

    def _out(self, port, v):
        if self.boot and port & 0xFF == 0x81:
            self.out.append(v)
        else:
            super()._out(port, v)

    def _bdos(self):
        if self.frames[2] != OWN:
            self.trouble.add('BDOS call with the picture in frame 2')
        if self.m.c == 6:
            self.m.a = self.poll()
        else:
            super()._bdos()

    def go(self):
        if not self.boot:
            return self.finish()
        for _ in range(20000):
            self.m.ticks_to_stop = 200000
            self.m.run()
            if self.m.halted:
                break
        else:
            self.trouble.add('did not stop')
        if self.ctl:
            self.trouble.add('the picture is still on')
        return self.out.decode('latin1').replace('\r', '')


# ---- what the pictures should be ---------------------------------------------

def chart():
    return [bytes(y // 12 * 16 + x // 20 if y < 192 else 0 for x in range(320)) for y in range(200)]


def grid(h):
    return [bytes(0xFF if x in (0, 319) or y in (0, h - 1) else 0x49 if x % 16 == 0 or y % 16 == 0 else 0
                  for x in range(320)) for y in range(h)]


def rule30(n):
    c, rows = [x == 160 for x in range(320)], []
    for g in range(n):
        color = (g + 1) // 2 & 255 | 0x92
        rows.append(bytes(color if v else 0 for v in c))
        c = [c[x - 1] ^ (c[x] or c[(x + 1) % 320]) for x in range(320)]
    return rows


FAILS = []


def check(name, ok, info=''):
    print('PASS' if ok else 'FAIL', name, '' if ok else info)
    if not ok:
        FAILS.append(name)


def pictures(what, seen):
    """a whole round of the five pictures"""
    want = [(0x80, 0, chart())] * 300 + [(0x80, 0, grid(200))] * 300 + [(0x81, 0, grid(180))] * 300
    xor = [bytes((x ^ y) & 255 for x in range(320)) for y in range(ROWS)]
    # each frame is seen before the register changes for the next one
    for f in list(range(ROWS)) + [0] + list(range(ROWS - 1, 0, -1)):
        want.append((0x81, f, [xor[(f + y) % ROWS] for y in range(180)]))
    ca = rule30(1200 + 200)
    want += [(0x80, n % ROWS, ca[n:n + 200]) for n in range(1200)]
    check(what + ': number of frames', len(seen) == len(want), '%d, not %d' % (len(seen), len(want)))
    bad = [n for n, (a, b) in enumerate(zip(seen, want)) if a != b]
    check(what + ': every frame', not bad, 'the first wrong one is %s' % bad[:1])


def main():
    whole = 3 * 300 + 2 * ROWS + 1200
    for what, name, boot in (('CP/M', 'gfxdemo.com', False), ('boot image', 'gfxdemo.bin', True)):
        # Esc at the first poll of the second round
        d = Demo(name, lambda n: 27 if n > whole else 0, boot)
        text = d.go()
        check(what + ': texts', 'Bitmap graphics demo' in text and 'End of the demo' in text, repr(text))
        check(what + ': clean', not d.trouble, d.trouble)
        pictures(what, d.seen[:whole])
        # a key in each picture goes on to the next one, Ctrl-C ends the program
        d = Demo(name, lambda n: 0 if n % 5 else 3 if n == 30 else 32, boot)
        d.go()
        check(what + ': keys', [s[0] for s in d.seen] == [0x80] * 10 + [0x81] * 10 + [0x80] * 10
              and not d.trouble, (len(d.seen), d.trouble))
        d = Demo(name, lambda n: 0, boot, bitmap=False)
        check(what + ': core without the page', 'no bitmap graphics page' in d.go() and not d.trouble, d.trouble)
    d = Demo('gfxdemo.bin', lambda n: 0, True, bram=True)
    check('boot image: in the block RAM', 'SDRAM' in d.go() and not d.seen)
    sys.exit(bool(FAILS))


if __name__ == '__main__':
    main()
