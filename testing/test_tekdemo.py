#!/usr/bin/env python3
"""Run TEKDEMO.COM in the `z80` Python emulator.  Its terminal is the 4014 model of sim/tek4014/, behind
a BDOS that knows function 6 only and spoils the registers.

    python3 testing/test_tekdemo.py [DIR]      (after make -C testing; half a minute)

With DIR the pictures go there as .png files.  Needs the emulator package (pip install --user z80).
Exits 1 on any failure.
"""
import contextlib
import io
import os
import sys

import z80

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'sim', 'tek4014'))
from tekmodel import Tek, picture, write_png                                # noqa: E402

ENTER, ERASE = b'\x1b[?38h', b'\x1b\x0c'
TMS = 25000                                                                 # T-states in a ms


def pictures():
    """the names in tekpics.py"""
    names = {'__file__': os.path.join(HERE, 'tekpics.py')}
    argv, sys.argv = sys.argv, ['tekpics.py', 'tektest']
    with contextlib.redirect_stdout(io.StringIO()), open(names['__file__']) as f:
        exec(compile(f.read(), 'tekpics.py', 'exec'), names)
    sys.argv = argv
    return names


P = pictures()
failed = 0


def check(ok, what):
    global failed
    failed += not ok
    print('%s: %s' % ('ok' if ok else 'FAIL', what))


class Machine:
    def __init__(self, tek=True, cr=True):
        self.m, self.t = z80.Z80Machine(), Tek()
        self.has_tek, self.cr = tek, cr
        self.now, self.latched, self.ended, self.bad = 0, 0, False, []
        self.keys, self.text, self.fresh, self.cubes = [], bytearray(), True, []
        with open(os.path.join(HERE, 'tekdemo.com'), 'rb') as f:
            com = f.read()
        self.top = 0x100 + len(com)
        for at, code in ((0x0000, 'D3 12 18 FE'),                           # the end: OUT (12h), and stay
                         (0x0005, 'C3 00 F0'), (0x0100, com.hex()),
                         # function 6: E = FF reads, others write; then garbage in the registers
                         (0xF000, '79 FE 06 28 03 D3 11 C9 7B 3C 28 05 3D D3 10 18 02 DB 10'
                                  '01 55 55 11 AA AA 21 5A 5A DD 21 A5 A5 C9')):
            self.m.set_memory_block(at, bytes.fromhex(code))
        self.m.set_memory_block(0xEFFE, b'\0\0')                            # the CCP's return address
        self.m.sp, self.m.pc = 0xEFFE, 0x100
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)

    def _in(self, port):
        port &= 0xFF
        if port == 0x10:
            return self.keys.pop(0) if self.keys else 0
        if port in (0xC4, 0xC5):
            return self.latched >> 8 * (port - 0xC4) & 255
        self.bad.append('IN %02X' % port)
        return 0xFF

    def _out(self, port, v):
        port, t = port & 0xFF, self.t
        if port == 0x10 and not t.active:
            self.text.append(v)
            if self.text.endswith(ENTER) and self.has_tek:
                t.enter()
                if self.fresh:
                    t.erase()
                self.fresh = False
        elif port == 0x10:
            if v == ord('p') and t.seq == '':                               # the cube before is gone
                self.cubes.append(self.now / TMS)
                t.mem = bytearray(t.mem.translate(bytes([0, 1, 0]) + bytes(253)))
            t.feed(bytes([v]))
            self.answers()
        elif port == 0xC4:
            self.latched = self.now // TMS & 0xFFFFFFFF
        elif port == 0x12:
            self.ended = True
        else:
            self.bad.append('OUT %02X' % port)

    def answers(self):
        if self.t.out:
            self.keys += self.t.out if self.cr else self.t.out.rstrip(b'\r')
            self.t.out = bytearray()

    def run(self, ms):
        end = self.now + ms * TMS
        while self.now < end and not self.ended:
            self.m.ticks_to_stop = 500
            self.m.run()
            self.now += 500
        return self

    def press(self, *what, ms=1500):
        """keys, or movements of the crosshair"""
        for k in what:
            if isinstance(k, tuple):
                self.t.move(*k)
            elif self.t.active and self.t.gin:
                self.t.key(ord(k))
                self.answers()
            else:
                self.keys.append(ord(k))
            self.run(50 if self.cr else 150)                                # so long it waits for a CR
        return self.run(ms)

    def stored(self):
        return bytes(self.t.mem.translate(bytes([0, 1, 0]) + bytes(253)))

    def show(self, name):
        if len(sys.argv) > 1:
            write_png(os.path.join(sys.argv[1], name + '.png'),
                      picture(bytes(self.t.mem.translate(bytes([0, 1, 0x40]) + bytes(253))), True, 0, self.t.cursor(0)))


def dots(data):
    t = Tek.new()
    t.feed(data)
    return bytes(t.mem)


def main():
    menu = dots(P['menu']())
    battle = [dots(d) for d in P['battle']()]
    beams = dots(P['thru_page'](b'the menu'))

    m = Machine(tek=False).run(2500)
    check(m.ended and b'No Tektronix 4014' in m.text, 'without a 4014 it says so, after %.1f s' % (m.now / TMS / 1000))
    check(m.top < 0xC000, 'the program ends at %04Xh' % m.top)

    m = Machine()
    m.keys += b'xyz'                                                        # typed too early
    m.run(500)
    check(m.stored() == menu, 'the menu, from %d bytes of text' % len(m.text))
    m.show('menu')
    m.press('q')
    check(m.stored() == menu, 'a key that means nothing')
    m.press('1')
    check(m.stored() == dots(P['plot']()), 'the plot, with shortened addresses')
    m.run(20000)
    check(m.stored() != menu, 'it stays')
    m.press('x')
    check(m.stored() == menu, 'a key: the menu')

    m.press('2', ms=3000)
    gaps = [b - a for a, b in zip(m.cubes[1:], m.cubes[2:])]
    check(m.stored() == beams and len(gaps) > 50 and 31.5 < min(gaps) and max(gaps) < 33.3,
          'the beams: %d cubes, one in %.1f to %.1f ms' % (len(gaps), min(gaps), max(gaps)))
    m.show('beams')
    m.press(' ')
    n = len(m.cubes)
    m.run(500)
    check(len(m.cubes) == n, 'Space stops the cube')
    m.press(' ', ms=500)
    check(len(m.cubes) > n and m.stored() == beams, 'Space again: it goes on')
    m.press('s')
    check(sum(m.stored()) > sum(beams) + 1500, 'S stores it')
    m.press('q')
    m.press('r')
    check(m.stored() == beams, 'R draws the page again')
    m.press('\x1b')
    check(m.stored() == menu, 'Esc: the menu')

    for cr in True, False:                                                  # xterm sends no CR
        m.cr = cr
        m.press('3')
        want = Tek.new()
        want.feed(P['sketch']())
        m.press((-200, 100), 'l', (200, 0), 'L', (0, -200), ' ', (-200, 0), 'l', (0, 200), 'l')
        want.mem = bytearray(want.mem)
        x, y = m.t.gx, m.t.gy
        for a, b, c, d in ((x, y, x + 200, y), (x + 200, y, x + 200, y - 200), (x + 200, y - 200, x, y - 200), (x, y - 200, x, y)):
            want.vector(4 * a, 4 * b, 4 * c, 4 * d)
        check(m.stored() == bytes(want.mem), 'the sketch pad: a square%s' % ('' if cr else ', with answers without a CR'))
        m.press((300, -50), 'm', (50, 60), 'l', (40, -120), '\r')
        x, y = m.t.gx, m.t.gy
        want.vector(4 * (x - 90), 4 * (y + 60), 4 * (x - 40), 4 * (y + 120))
        want.feed(b'\x1d' + P['addr'](4 * x, 4 * y) + b'\x1f\x1b8%d,%d' % (x, y))
        check(m.stored() == bytes(want.mem), 'M begins a new line, and Enter writes %d,%d' % (x, y))
        m.press((-2000, -2000), '\r', (1, 7), 'A', '\x07', (20, 20), '%')
        for a, b, text in (0, 0, b'0,0'), (1, 7, b'A'), (21, 27, b'%'):
            want.feed(b'\x1d' + P['addr'](4 * a, 4 * b) + b'\x1f' + text)
        check(m.stored() == bytes(want.mem), 'the corner, and letters')
        m.show('sketch')
        m.press('r')
        check(m.stored() == dots(P['sketch']()) and m.t.gin, 'R erases')
        m.press((512 - m.t.gx, 390 - m.t.gy), '\x1b')
        check(m.stored() == menu and not m.t.gin, 'Esc: the menu')

    m.press('4', ms=300)
    part = sum(m.stored())
    check(0 < part < sum(battle[0]), 'the battle computer draws slowly')
    m.run(8000)
    check(m.stored() == battle[0], 'its first picture')
    for i, want in enumerate(battle[1:]):
        at = m.now
        m.press(' ', ms=100)
        while m.stored() != want and m.now < at + 20000 * TMS:
            m.run(50)
        took = (m.now - at) / TMS / 1000
        check(m.stored() == want and 2 < took < 6, 'picture %d, in %.1f s' % (i + 2, took))
        m.show('battle%d' % (i + 2))
        m.run(100)
    m.press('x')
    check(m.stored() == menu, 'a key after the last one: the menu')
    m.press('4', ms=200)
    m.press('x', ms=300)
    check(m.stored() == battle[0], 'a key while it draws: full speed')
    m.press('x', ms=200)
    m.press('\x1b')
    check(m.stored() == menu, 'Esc while it draws: the menu')

    m.press(' ', ms=100)
    seen, scenes = [], {dots(P['plot']()): 'plot', beams: 'beams', **{b: 'battle %d' % i for i, b in enumerate(battle, 1)}}
    for _ in range(200):
        name = scenes.get(m.stored())
        if name and name not in seen[-1:]:
            seen.append(name)
        if len(seen) > 6:
            break
        m.run(500)
    order = ['plot', 'beams', 'battle 1', 'battle 2', 'battle 3', 'plot', 'beams']
    check(seen == order, 'Space: all in turn: ' + ', '.join(seen))
    m.press('x', ms=100)
    m.run(400)
    check(m.stored() != beams, 'a key: the next one')
    m.press('\x1b')
    check(m.stored() == menu, 'Esc: the menu')
    m.press('\x1b')
    check(m.ended and not m.t.active and m.m.sp == 0xF000, 'Esc: back to CP/M')
    check(m.text.count(ENTER) == 1 and not m.bad, 'nothing but the console and the timer: %s' % m.bad)

    m = Machine().run(500).press('\x03')
    check(m.ended, 'Ctrl-C, too')
    sys.exit(failed != 0)


if __name__ == '__main__':
    main()
