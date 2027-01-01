#!/usr/bin/env python3
"""Run TEKDEMO.COM in the `z80` Python emulator.  Its terminal is the 4014 model of sim/tek4014/, behind
a BDOS that spoils the registers; it knows function 6, and those for files, from bench/life/cpmsim.py.
The floating point unit is the model in tools/gamedev.py.

    JOBS=6 python3 testing/test_tekdemo.py [DIR]      (after make -C testing; half a minute)

It has several parts, and JOBS of them run at a time (default 6).  ONLY=files,roses selects parts.  With DIR the pictures go there as .png files.  Needs the emulator package (pip install --user z80).
Exits 1 on any failure.
"""
import contextlib
import io
import math
import multiprocessing
import os
import struct
import sys
import tempfile

import z80

HERE = os.path.dirname(os.path.abspath(__file__))
for d in ('sim/tek4014', 'tools', 'bench/life'):
    sys.path.insert(0, os.path.join(HERE, '..', *d.split('/')))
from cpmsim import CPM                                                      # noqa: E402
from gamedev import Fpp                                                     # noqa: E402
from tekmodel import DOTS, ROWS, Tek, picture, write_png                    # noqa: E402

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


class Files:
    """the file functions of the BDOS, on the files in a directory"""
    _path, _search, _file = CPM._path, CPM._search, CPM._file

    def __init__(self, m, drive):
        self.m, self.drive, self.dma, self.found, self.opened = m, drive, 0x80, [], []

    def call(self, f, de):
        if f == 26:
            self.dma = de
            return 0
        if f == 15:
            self.opened.append(bytes(self.m.memory[de:de + 12]))
        return self._file(f, de) if f in (15, 17, 18, 20) else None


class Machine:
    def __init__(self, tek=True, cr=True, fpu=True, drive='/nowhere', tail=b'', bdos=0xF000):
        """tail: 12 bytes, drive and name as the CCP puts them at 5Ch"""
        self.m, self.t = z80.Z80Machine(), Tek()
        self.fpu, self.files, self.answer = Fpp() if fpu else None, Files(self.m, drive), 0
        self.has_tek, self.cr = tek, cr
        self.now, self.latched, self.ended, self.bad = 0, 0, False, []
        self.keys, self.text, self.fresh, self.cubes = [], bytearray(), True, []
        with open(os.path.join(HERE, 'tekdemo.com'), 'rb') as f:
            com = f.read()
        self.top = 0x100 + len(com)
        for at, code in ((0x0000, 'D3 12 18 FE'),                           # the end: OUT (12h), and stay
                         (0x0005, 'C3 %02X %02X' % (bdos & 255, bdos >> 8)), (0x0100, com.hex()),
                         (0x005C, (tail or bytes([0]) + b' ' * 11).hex()),
                         # function 6: E = FF reads, others write; then garbage in the registers
                         # others: DE at F080h, and OUT (11h),function; IN A,(11h) is the answer
                         (bdos, '79 FE 06 28 0A ED 53 80 F0 D3 11 DB 11 18 0B 7B 3C 28 05 3D D3 10 18 02 DB 10'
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
        if port == 0x11:
            return self.answer
        if port in (0xDA, 0xDB):
            return self.fpu.read(port) if self.fpu else 0xFF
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
        elif port == 0x11:
            self.answer = self.files.call(v, self.m.memory[0xF080] | self.m.memory[0xF081] << 8)
            if self.answer is None:
                self.bad.append('BDOS %d' % v)
                self.answer = 0
        elif port in (0xDA, 0xDB) and self.fpu:
            self.fpu.write(port, v)
        elif port == 0xDB:
            pass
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


def near(a, b, far=1):
    """the number of dots of one picture that have none of the other in this distance"""
    def grown(m):
        rows = [m[i:i + DOTS] for i in range(0, len(m), DOTS)]
        wide = [int.from_bytes(r, 'big') for r in rows]
        wide = [w | w << 8 | w >> 8 for w in wide]
        return [wide[max(0, i - 1)] | wide[i] | wide[min(ROWS - 1, i + 1)] for i in range(ROWS)]
    lost = 0
    for p, q in (a, b), (b, a):
        big = grown(q)
        lost += sum(bin(int.from_bytes(p[i * DOTS:(i + 1) * DOTS], 'big') & ~big[i]).count('1') for i in range(ROWS))
    return lost


def single(x):
    return struct.unpack('<f', struct.pack('<f', x))[0]


K = {name: single(v) for name, v in P['SINGLES'].items()}
MENU = dots(P['menu']())
COMPUTED = b'\x1b:' + P['label'](8, 8, b'computed now by the Z-80, with its floating point unit')


def equation(name, paths):
    return dots(COMPUTED + P['title'](name) + b'\x1b8' + P['strokes'](paths))


def rose(n, d):
    """with Python's own sine and its double precision"""
    def curve(step):
        return [(512 + round(350 * math.sin(math.radians(n * k * step)) * math.cos(math.radians(k * step))),
                 372 + round(350 * math.sin(math.radians(n * k * step)) * math.sin(math.radians(k * step)))) for k in range(361)]
    return equation(b'Maurer rose, N = %d, D = %d' % (n, d), [curve(d), curve(1)])


def lorenz(rounded):
    """with single precision, or with Python's"""
    f = single if rounded else float
    p, out = [1., 1., 20.], []
    k = K if rounded else P['SINGLES']

    def slope(q):
        x, y, z = q
        return (f(f(y - x) * k['K_SIGMA']), f(f(f(k['K_RHO'] - z) * x) - y), f(f(x * y) - f(z * k['K_BETA'])))
    for _ in range(6000):
        out.append((512 + round(f(f(p[0] * k['K_LXX']) + f(p[1] * k['K_LXY']))), 28 + round(f(p[2] * k['K_LYZ']))))
        half = [f(a + f(b * k['K_HALFST'])) for a, b in zip(p, slope(p))]
        p = [f(a + f(b * k['K_STEP'])) for a, b in zip(p, slope(half))]
    return out


def waves():
    """with Python's own root and cosine.  -> the paths as tekdemo.asm joins them"""
    top, out = [0] * 181, []
    for j in range(62):
        y, seen = -11 + j * 22 / 61, None
        for i in range(181):
            x, h = -11 + i * 22 / 180, 0
            for a, row in (-4, 24.5), (4, 38.5):
                r = math.hypot(x - a, y - (-11 + row * 22 / 61))
                h += math.cos(2.1 * r) / (1 + .28 * r)
            h = 130 + 7 * j + round(62 * h)
            if h > top[i]:
                if seen is None:
                    seen = [(64 + 5 * i - 5, top[i - 1])] if i else []
                    out.append(seen)
                seen.append((64 + 5 * i, h))
                top[i] = h
            elif seen is not None:
                seen.append((64 + 5 * i, top[i]))
                seen = None
    return [p if len(p) > 1 else p * 2 for p in out]


def shown(m, want, seconds, far=0):
    """runs until the picture is there; the time it took"""
    at = m.now
    while m.now < at + seconds * 1000 * TMS:
        if m.stored() == want or far and near(m.stored(), want) <= far:
            return (m.now - at) / TMS / 1000
        m.run(250 if far else 50)                                           # near() takes long
    return None


def gallery():
    m = Machine().run(500)
    check(m.stored() == MENU, 'the menu')
    want = [dots(d) for d in P['gallery']()]
    m.press('5', ms=300)
    check(0 < sum(m.stored()) < sum(want[0]) // 2, 'the gallery draws slowly')
    for i, w in enumerate(want):
        t = shown(m, w, 15)
        check(t is not None and t > 2, 'picture %d of the gallery, in %.1f s' % (i + 1, t or 0))
        m.show('gallery%d' % (i + 1))
        m.run(200)
        m.press('x', ms=100)
    m.run(300)
    check(m.stored() == MENU, 'then the menu')
    m.press('5', ms=300)
    m.press('x', ms=600)
    check(m.stored() == want[0], 'a key while it draws: full speed')
    m.press('x', ms=300)
    m.press('\x1b')
    check(m.stored() == MENU and not m.bad, 'Esc while it draws: the menu')


def no_fpu():
    m = Machine(fpu=False).run(500).press('6', ms=300)
    page = dots(b'\x1b8\r\n\nThese pictures are computed with the floating point unit,\r\n'
                b'and this core has none: nothing answers at port DBh.\r\n\nAny key: the menu')
    check(m.stored() == page, 'without the floating point unit it says so')
    m.show('nofpu')
    m.press('x')
    check(m.stored() == MENU and not m.bad, 'a key: the menu')


def roses():
    m = Machine().run(500)
    for i, (n, d) in enumerate(P['ROSES'] + P['ROSES'][:1]):
        m.press('6', ms=100)
        t = shown(m, rose(n, d), 8, 12)
        lost = near(m.stored(), rose(n, d))
        check(t is not None, 'the rose %d, %d: %.1f s, %d dots that are not next to one of Python\'s' % (n, d, t or 0, lost))
        m.show('rose%d' % (i + 1))
        m.run(200)
        m.press('\x1b', ms=300)
        check(m.stored() == MENU, 'Esc: the menu')


def chaos():
    m = Machine().run(500).press('6', ms=300)
    m.press('x', ms=1500)                                                   # full speed, and it is finished
    m.press('x', ms=100)
    path = lorenz(True)
    t = shown(m, equation(b'Lorenz attractor', [path]), 30)
    check(t is not None, 'the Lorenz attractor, every dot, in %.1f s' % (t or 0))
    m.show('lorenz')
    exact = lorenz(False)
    same = next((i for i, (a, b) in enumerate(zip(path, exact)) if max(abs(a[0] - b[0]), abs(a[1] - b[1])) > 1), 6000)
    check(same > 1500, 'for %d steps it is where double precision is' % same)
    m.run(100)
    m.press('\x1b')
    check(m.stored() == MENU and not m.bad, 'Esc: the menu')


def water():
    m = Machine().run(500).press('6', ms=300)
    m.press('x', ms=1500)
    m.press('x', ms=100)
    m.press('x', ms=4000)
    m.press('x', ms=100)
    at = m.now
    while m.m.pc and m.now < at + 30000 * TMS:                              # until nothing changes any more
        before = m.stored()
        m.run(600)
        if m.stored() == before:
            break
    want = equation(b'Two waves', waves())
    lost = near(m.stored(), want)
    check(lost < 60, 'the waves: %d of %d dots are not next to one of Python\'s; %.1f s'
          % (lost, sum(want), (m.now - at) / TMS / 1000))
    m.show('waves')
    m.press('x')
    check(m.stored() == MENU and not m.bad, 'a key after the last one: the menu')


def caption(data, name, i, n):
    return data + b'\x1b`' + P['label'](840, 4, b'%s   %d of %d' % (name, i, n), b';')


def files():
    addr, GS = P['addr'], b'\x1d'
    box = [GS + b''.join(addr(4 * x, 4 * y) for x, y in ((a, a), (900, a), (900, 700), (a, 700), (a, a))) for a in (100, 200, 300)]
    with tempfile.TemporaryDirectory() as d:
        def put(name, data):
            with open(os.path.join(d, name), 'wb') as f:
                f.write(data)
        m = Machine(drive=d).run(500).press('7', ms=300)
        check(b'There are no such files' not in m.text and m.stored() != MENU and sum(m.stored()) > 2000, 'no files: a page says so')
        m.show('nofiles')
        m.press('x')
        check(m.stored() == MENU, 'a key: the menu')
        # an own erase and a style; as from gnuplot; replies, GIN and a CSI that is not for a 4014; two pages; a full record
        put('ZEBRA.TEK', b'\x1b\x0c\x1ba' + box[0])
        put('GNU.TEK', b'\x1b[?38h\x1b\x0c' + box[1] + b'\x1fplot\x1b\x03')
        put('ALL.TEK', box[2] + b'\x1b\x05\x05\x1b\x1a\x1b[2J\x03' + box[0] + b'\x1a' + box[1])
        put('PAGES.TEK', box[0] + b'\x1b\x0c' + box[2])
        put('FULL.TEK', (box[0] + box[1]).ljust(256, b'\x1f'))
        put('OTHER.TXT', box[0])
        put('PARITY.TEK', bytes(b | 0x80 for b in box[1]))
        order = [(b'ALL.TEK', box[2] + b'\x1f' + box[0]), (b'FULL.TEK', box[0] + box[1]), (b'GNU.TEK', box[1] + b'\x1fplot'),
                 (b'PAGES.TEK', box[2]), (b'PARITY.TEK', box[1]), (b'ZEBRA.TEK', b'\x1ba' + box[0])]
        erases = []
        m.press('7', ms=0)
        for i, (name, data) in enumerate(order, 1):
            t = shown(m, dots(caption(data, name, i, len(order))), 8)
            check(t is not None and m.t.active and not m.t.gin, '%s, in %.1f s' % (name.decode(), t or 0))
            erases.append(t)
            m.show('file%d' % i)
            m.press('x', ms=0)
        check(erases[3] and erases[3] > 1.9, 'the first of two pages stays for two seconds')
        m.run(300)
        check(m.stored() == MENU and not m.bad, 'after the last one: the menu')
        m.press('7', ms=0)
        m.press('\x1b', ms=300)
        check(m.stored() == MENU, 'Esc: the menu')

        for tail, want in ((b'\x00GNU        ', [b'GNU']), (b'\x02' + b' ' * 11, [n[:-4] for n, _ in order]),
                           (b'\x00P???????   ', [b'PAGES', b'PARITY']), (b'\x00OTHER   TXT', [b'OTHER'])):
            m = Machine(drive=d, tail=tail).run(300)
            for _ in range(20):
                if m.stored() == MENU:
                    break
                m.press('x', ms=400)
            got = [f[1:9].strip() for f in m.files.opened]
            check(m.stored() == MENU and got == want and {f[0] for f in m.files.opened} == {tail[0]},
                  'TEKDEMO %r: %s, then the menu' % (tail.decode(), b' '.join(got).decode()))
        m = Machine(drive=d, tail=b'\x00NOTHERE    ').run(300)
        check(not m.files.opened and sum(m.stored()) > 2000 and m.stored() != MENU, 'a name that is not there')

    with tempfile.TemporaryDirectory() as d:
        for i in range(70):
            put(('F%02d.TEK' % (i * 37 % 70)), box[0])
        m = Machine(drive=d).run(300).press('7', ms=0)
        m.press('x', ms=300)
        while m.stored() != MENU and m.now < 60000 * TMS:
            m.press('x', ms=100)
        got = [f[1:9].strip().decode() for f in m.files.opened]
        check(len(got) == 64 and got == sorted(got), 'of 70 files it takes 64, in order')


def real_files():
    """those for the disk: they are played as they are, and nothing in them is outside of the screen"""
    with tempfile.TemporaryDirectory() as d:
        P['files'](d)
        names = sorted(os.listdir(d))
        m = Machine(drive=d).run(300).press('7', ms=0)
        for i, name in enumerate(names, 1):
            with open(os.path.join(d, name), 'rb') as f:
                data = f.read()
            t = shown(m, dots(caption(data, name.encode(), i, len(names))), 30)
            check(t is not None, '%s: %d bytes in %.1f s' % (name, len(data), t or 0))
            m.show('tek_' + name[:-4].lower())
            m.press('x', ms=0)
        m.run(300)
        check(m.stored() == MENU, 'then the menu')


def begin():
    menu, beams = MENU, dots(P['thru_page'](b'the menu'))

    m = Machine(tek=False).run(2500)
    check(m.ended and b'No Tektronix 4014' in m.text, 'without a 4014 it says so, after %.1f s' % (m.now / TMS / 1000))
    with open(os.path.join(HERE, 'tekdemo.sym')) as f:
        names = {name: int(at, 16) for at, name in (line.split() for line in f if len(line.split()) == 2)}
    end = names['BSSEND']
    check(m.top <= end + 128 and names['NAMES'] + 11 * 64 <= end <= 0xC106 - 0x806, 'the program ends at %04Xh, its memory at %04Xh' % (m.top, end))
    for bdos, name in (0xC106, 'NZCOM'), (0xD306, 'Z3PLUS'), (0xD806, 'CP/M 2.2'):
        m = Machine(bdos=bdos).run(500)
        check(m.stored() == menu, 'there is enough memory if the BDOS begins at %04Xh, as with %s' % (bdos, name))
    m = Machine(bdos=end + 0x805).run(500)
    check(m.ended and m.text.startswith(b'Not enough memory'), 'and not a byte too little')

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


def sketch(cr):
    """cr: a CR after the answers.  xterm sends none"""
    menu = MENU
    m = Machine(cr=cr).run(500)
    for _ in 1, 2:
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


def battle_files(d):
    """those of the battle computer in a directory, and what the screen shows of them"""
    P['files'](d)
    for name in os.listdir(d):
        if not name.startswith('BATTLE'):
            os.unlink(os.path.join(d, name))
    return [dots(caption(data, b'BATTLE%d.TEK' % i, i, 3)) for i, data in enumerate(P['battle'](), 1)]


def battles():
    menu, d = MENU, tempfile.TemporaryDirectory()
    m = Machine(drive=d.name).run(500).press('4', ms=300)
    check(m.stored() != menu and sum(m.stored()) > 2000 and not m.bad, 'without its files there is a message')
    m.show('nobattle')
    m.press('x')
    check(m.stored() == menu, 'a key: the menu')
    battle = battle_files(d.name)
    with open(os.path.join(d.name, 'OTHER.TEK'), 'wb') as f:
        f.write(b'not this one')
    m = Machine(drive=d.name, tail=b'\x02OTHER      ').run(500).press('x').press('x')
    check(m.stored() == menu, 'the menu after a file of drive B')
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
    check({(f[0], f[1:9]) for f in m.files.opened} == {(2, b'OTHER   ')} | {(0, b'BATTLE%d ' % i) for i in (1, 2, 3)},
          'it takes them from the current drive')
    d.cleanup()


def in_turn(fpu):
    menu, beams = MENU, dots(P['thru_page'](b'the menu'))
    d = tempfile.TemporaryDirectory()
    battle = battle_files(d.name) if fpu else []
    m = Machine(fpu=fpu, drive=d.name).run(500)
    m.press(' ', ms=100)
    seen, scenes = [], {dots(P['plot']()): 'plot', beams: 'beams', **{b: 'battle %d' % i for i, b in enumerate(battle, 1)},
                        **{dots(g): 'gallery %d' % i for i, g in enumerate(P['gallery'](), 1)},
                        equation(b'Lorenz attractor', [lorenz(True)]): 'Lorenz'}
    order = ['plot', 'beams', 'gallery 1', 'gallery 2', 'gallery 3', 'Lorenz', 'battle 1', 'battle 2', 'battle 3', 'plot', 'beams']
    if not fpu:
        order = [n for n in order if n != 'Lorenz' and not n.startswith('battle')]
    for _ in range(400):
        name = scenes.get(m.stored())
        if name and name not in seen[-1:]:
            seen.append(name)
        if len(seen) == len(order):
            break
        m.run(500)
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
    d.cleanup()


PARTS = [(in_turn, True), (in_turn, False), (roses,), (water,), (real_files,), (files,), (begin,), (battles,), (sketch, True),
         (sketch, False), (gallery,), (chaos,), (no_fpu,)]


def part(what):
    global failed
    failed, out = 0, io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            what[0](*what[1:])
        except Exception as e:                                              # the others go on
            check(False, '%s: %r' % (what[0].__name__, e))
    return failed, '---- %s %s\n%s' % (what[0].__name__, ' '.join(map(str, what[1:])), out.getvalue())


def main():
    bad, only = 0, os.environ.get('ONLY')
    parts = [p for p in PARTS if not only or p[0].__name__ in only.split(',')]
    with multiprocessing.Pool(min(len(parts), int(os.environ.get('JOBS', 6)))) as pool:
        for n, text in pool.imap(part, parts, chunksize=1):
            bad += n
            print(text, end='', flush=True)
    print('all passed' if not bad else '%d FAILED' % bad)
    sys.exit(bad != 0)


if __name__ == '__main__':
    main()
