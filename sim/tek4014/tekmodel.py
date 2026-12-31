# SPDX-License-Identifier: GPL-3.0-or-later
"""A Tektronix 4014 in Python, written from doc/TEK4014_DESIGN.md 3 and not from the VHDL.

Tek().feed(bytes) gives the dots in memory (mem, 780 rows of 1040 bytes, the top row
first), the replies (out), the number of bells and the state.  picture() is what the screen shows.
"""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import vt_font                                                              # noqa: E402

ROWS, DOTS = 780, 1040
SIZES = {'8': (56, 88, 'large'), '9': (51, 82, 'large'), ':': (34, 53, 'small'), ';': (31, 48, 'small')}
# font file: rows above the baseline, that row included
FONTS = {'large': (vt_font.read_bdf('10x20.bdf'), 10, 16), 'small': (vt_font.read_bdf('7x14.bdf'), 7, 12)}
LINES = {0: (1, 0), 1: (1, 3), 2: (8, 3, 1, 3), 3: (4, 4), 4: (12, 6)}      # dots on, off, ...
STEPS = {'D': (0, 1), 'E': (1, 1), 'A': (1, 0), 'I': (1, -1), 'H': (0, -1), 'J': (-1, -1),
         'B': (-1, 0), 'F': (-1, 1)}
HOME = 3071


class Tek:
    def __init__(self):
        self.mem = bytearray(ROWS * DOTS)
        self.out = bytearray()
        self.bells = 0
        self.active = False
        self.x, self.y, self.margin = 0, HOME, 0
        self.size, self.line, self.beam = '8', 0, 0
        self.reg = dict(hy=0, ly=0, hx=0, lx=0, ex=0)
        self.enter()
        self.active = False

    def enter(self):
        """CSI ? 38 h"""
        self.active = True
        self.mode = 'alpha'
        self.bypass = False
        self.seq = None             # the bytes since ESC, inside a sequence

    # ---- drawing -----------------------------------------------------------------
    def dot(self, x, y):
        if 0 <= y < ROWS:
            self.mem[(ROWS - 1 - y) * DOTS + x] = 1

    def vector(self, x0, y0, x1, y1):
        if self.beam == 2:
            return
        x0, y0, x1, y1 = x0 // 4, y0 // 4, x1 // 4, y1 // 4
        dx, dy = x1 - x0, y1 - y0
        n, m = max(abs(dx), abs(dy)), min(abs(dx), abs(dy))
        pattern = [i % 2 == 0 for i, k in enumerate(LINES[self.line]) for _ in range(k)]
        for i in range(n + 1):
            if pattern[i % len(pattern)]:
                near = (n // 2 + i * m) // n if n else 0
                a, b = (i, near) if abs(dx) >= abs(dy) else (near, i)
                self.dot(x0 + (a if dx > 0 else -a), y0 + (b if dy > 0 else -b))

    def char(self, c):
        glyphs, w, above = FONTS[SIZES[self.size][2]]
        for i, bits in enumerate(glyphs[c]):
            for k in range(w):
                if bits >> (w - 1 - k) & 1:
                    self.dot(self.x // 4 + k, self.y // 4 + above - 1 - i)

    # ---- the beam in Alpha mode -----------------------------------------------------
    def left(self):
        return 2048 if self.margin else 0

    def forward(self):
        self.x += SIZES[self.size][0]
        if self.x > 4095:
            self.x = self.left()
            self.down()

    def down(self):
        self.y -= SIZES[self.size][1]
        if self.y < 0:
            self.y = HOME
            self.margin ^= 1
            self.x = (self.x + 2048) % 4096

    def erase(self):
        self.mem = bytearray(ROWS * DOTS)
        self.mode, self.bypass = 'alpha', False
        self.x, self.y, self.margin = 0, HOME, 0
        self.reg['ex'] = 0

    def page(self):
        """the PAGE key"""
        self.seq = None
        self.erase()

    # ---- bytes ------------------------------------------------------------------------
    def feed(self, data):
        """Returns how many bytes were taken: fewer than there are if one leaves the mode"""
        for i, b in enumerate(data):
            if not self.active:
                return i
            self.byte(b & 0x7F)
        return len(data)

    def byte(self, b):
        c = chr(b)
        if self.seq is None:
            return self.plain(b, c)
        s, self.seq = self.seq, None
        if s == '':
            if b in (0, 10, 13, 27, 127):
                self.seq = ''
            elif c in '[]':
                self.seq = c
            else:
                self.escape(b, c)
        elif s[0] == '[':
            if b in (0, 127):
                self.seq = s
            elif b < 32:
                self.plain(b, c)
            elif b < 64:
                self.seq = s + c
            elif c == 'l' and re.fullmatch(r'\[\?[0-9;]*', s) and 38 in [int(n or 0) for n in s[2:].split(';')]:
                self.active = False
        else:                                               # a string
            if s[-1] == '\x1b':
                if c != '\\':
                    self.seq = ''
                    self.byte(b)
            elif b in (0, 27) or b >= 32:
                self.seq = ']' if b != 27 else ']\x1b'
            elif b != 7:
                self.plain(b, c)

    def escape(self, b, c):
        if b == 5:
            x, y = self.x // 4, self.y // 4
            status = (0x35 if self.mode == 'alpha' else 0x39) + 2 * self.margin
            self.out += bytes([status, 32 + x // 32, 32 + x % 32, 32 + y // 32, 32 + y % 32, 13])
            self.bypass = True
        elif b == 12:
            self.erase()
        elif b == 24:
            self.bypass = True
        elif b == 23:
            self.bypass = False
        elif b == 3:
            self.active = False
        elif b == 28:
            self.plot('special')
        elif c in SIZES:
            self.size = c
        elif 0x60 <= b <= 0x77:
            self.beam, self.line = divmod(b - 0x60, 8)
            if self.line > 4:
                self.line = 0
        elif c == '?':
            self.plain(127, '\x7f')

    def plot(self, mode):
        self.mode = mode
        self.address = []               # the kinds of the bytes of this address, so far
        self.dark = True
        self.executed = False
        self.intensity = True           # the next byte is one
        self.pen = False

    def plain(self, b, c):
        alpha = self.mode == 'alpha'
        if b == 27:
            self.seq = ''
        elif b == 7:
            self.bells += 1
            self.bypass = self.dark = False
        elif b in (28, 29, 30):
            self.plot({28: 'point', 29: 'graph', 30: 'step'}[b])
        elif b == 31:
            self.mode, self.bypass = 'alpha', False
        elif b == 13:
            self.bypass = False
            self.reg['ex'] = 0
            if alpha or self.executed:
                self.x = self.left()
            self.mode = 'alpha'
        elif b == 10:
            self.bypass = False
            if alpha:
                self.down()
        elif alpha and not self.bypass and b != 127:
            if b == 8:
                self.x = max(self.x - SIZES[self.size][0], 0)
            elif b == 11:
                self.y = min(self.y + SIZES[self.size][1], HOME)
            elif b == 9 or b == 32:
                self.forward()
            elif b > 32:
                if self.beam != 2:
                    self.char(b)
                self.forward()
        elif not alpha and b >= 32:
            if self.mode == 'step':
                self.step(c)
            elif self.mode == 'special' and self.intensity:
                self.intensity = False
            else:
                self.part(b)

    def step(self, c):
        if c in 'P ':
            self.pen = c == 'P'
        elif c in STEPS:
            dx, dy = STEPS[c]
            self.x, self.y = (self.x + dx) % 4096, (self.y + dy) % 4096
            self.executed, self.bypass = True, False
            if self.pen:
                self.vector(self.x, self.y, self.x, self.y)

    def part(self, b):
        """a byte of an address"""
        kind, v, r = b >> 5, b & 31, self.reg
        if kind == 1:
            r['hx' if 3 in self.address else 'hy'] = v
        elif kind == 3:
            if self.address[-1:] == [3]:
                r['ex'] = r['ly'] & 15
            r['ly'] = v
        self.address.append(kind)
        if kind != 2:
            return
        r['lx'] = v
        self.address = []
        x = r['hx'] * 128 + r['lx'] * 4 + r['ex'] % 4
        y = r['hy'] * 128 + r['ly'] * 4 + r['ex'] // 4
        self.executed, self.bypass, self.intensity = True, False, True
        if self.mode != 'graph':
            self.vector(x, y, x, y)
        elif not self.dark:
            self.vector(self.x, self.y, x, y)
        self.dark = False
        self.x, self.y = x, y


# ---- the screen (4.3) -----------------------------------------------------------------

def color(s):
    s = min(s, 378)
    if s <= 210:
        r, g, b = 30 * s // 210, 18 + 172 * s // 210, 8 + 62 * s // 210
    else:
        s -= 210
        r, g, b = 30 + 195 * s // 168, 190 + 65 * s // 168, 70 + 155 * s // 168
    return bytes([r & 0xFC | r >> 6, g, b & 0xFC | b >> 6])


def picture(mem, title):
    """960x540 pixels, 3 bytes each.  With a title line, the top 20 rows are left black."""
    colors = [color(s) for s in range(64 * 9)]
    bright = [35 if v == 1 else 0 for v in range(256)]
    out = [bytes(960 * 3)] * (20 if title else 10)
    for v in range(520):
        base = v // 2 * 3
        a, b = (base, base + 1) if v % 2 == 0 else (base + 2, base + 1)
        near, far = (mem[r * DOTS:(r + 1) * DOTS].translate(bytes(bright)) + bytes(2) for r in (a, b))
        rows = [2 * p + q for p, q in zip(near, far)]
        line = []
        for u in range(0, 1041, 3):
            line.append(colors[2 * rows[u] + rows[u + 1]])
            line.append(colors[2 * rows[u + 2] + rows[u + 1]])
        out.append(bytes(133 * 3) + b''.join(line) + bytes((960 - 133 - 694) * 3))
    out += [bytes(960 * 3)] * (540 - len(out))
    return b''.join(out)


def write_png(name, rgb, w=960, h=540):
    import struct
    import zlib

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    rows = b''.join(b'\0' + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    with open(name, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(rows, 6)) + chunk(b'IEND', b''))
