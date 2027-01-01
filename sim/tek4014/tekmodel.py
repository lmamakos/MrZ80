# SPDX-License-Identifier: GPL-3.0-or-later
"""A Tektronix 4014 in Python, written from doc/TEK4014_DESIGN.md 3 and not from the VHDL.

Tek().feed(bytes) gives the dots in memory (mem, 780 rows of 1040 bytes, the top row
first; 1 is a stored dot, 2 one that is only written through), the replies (out), the number of bells and the state.  picture() is
what the screen shows of the bytes in the real memory, which also tell when a dot was struck.
"""
import functools
import math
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
        self.gx, self.gy = 512, 390                 # the crosshair, in dots
        self.enter()
        self.active = False

    @classmethod
    def new(cls):
        """after a reset and CSI ? 38 h"""
        m = cls()
        m.enter()
        return m

    def enter(self):
        """CSI ? 38 h"""
        self.active = True
        self.mode = 'alpha'
        self.bypass = False
        self.gin = False            # then bypass is True, and mode is 'alpha'
        self.seq = None             # the bytes since ESC, inside a sequence

    # ---- drawing -----------------------------------------------------------------
    def dot(self, x, y):
        """beam: 1 defocused, 2 write-through"""
        for a, b in ((0, 0), (1, 0), (0, 1), (1, 1)) if self.beam == 1 else ((0, 0),):
            if 0 <= y + b < ROWS:
                i = (ROWS - 1 - y - b) * DOTS + x + a
                self.mem[i] = (self.mem[i] or 2) if self.beam == 2 else 1

    def vector(self, x0, y0, x1, y1):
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
        self.mode, self.bypass, self.gin = 'alpha', False, False
        self.x, self.y, self.margin = 0, HOME, 0
        self.reg['ex'] = 0

    def page(self):
        """the PAGE key"""
        self.seq = None
        self.erase()

    def cursor(self, now):
        """the dots of the cursor, as sums() wants them; or the place of the crosshair"""
        if self.active and self.gin:
            return self.gx, ROWS - 1 - self.gy
        if not self.active or self.mode != 'alpha' or now & 32:
            return None
        x, y = self.x // 4, ROWS - 1 - self.y // 4
        return (x + 1, x + 8, y - 12, y) if SIZES[self.size][2] == 'large' else (x, x + 5, y - 9, y)

    # ---- graphic input (3.6) ---------------------------------------------------------------
    def move(self, dx, dy):
        """by cursor keys or the mouse"""
        if self.gin:
            self.gx = max(0, min(1023, self.gx + dx))
            self.gy = max(0, min(779, self.gy + dy))

    def key(self, b):
        """a key that is one byte, or a mouse button"""
        if self.gin:
            self.out += bytes([b]) + self.place(self.gx, self.gy)
            self.gin = False

    @staticmethod
    def place(x, y):
        return bytes([32 + x // 32, 32 + x % 32, 32 + y // 32, 32 + y % 32, 13])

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
                self.active = self.gin = False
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
        if b == 5 and self.gin:
            self.out += self.place(self.gx, self.gy)
            self.gin = False
        elif b == 5:
            status = (0x35 if self.mode == 'alpha' else 0x39) + 2 * self.margin
            self.out += bytes([status]) + self.place(self.x // 4, self.y // 4)
            self.bypass = True
        elif b == 26:
            self.mode, self.gin, self.bypass = 'alpha', True, True
        elif b == 12:
            self.erase()
        elif b == 24:
            self.bypass = True
        elif b == 23:
            self.bypass = self.gin
        elif b == 3:
            self.active = self.gin = False
        elif b == 28:
            if not self.gin:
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
            self.bypass, self.dark = self.gin, False
        elif b in (28, 29, 30):
            if not self.gin:
                self.plot({28: 'point', 29: 'graph', 30: 'step'}[b])
        elif b == 31:
            self.mode, self.bypass = 'alpha', self.gin
        elif b == 13:
            self.bypass = self.gin = False
            self.reg['ex'] = 0
            if alpha or self.executed:
                self.x = self.left()
            self.mode = 'alpha'
        elif b == 10:
            self.bypass = self.gin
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


# ---- the picture's memory (4.2) --------------------------------------------------------------

STORED = bytes([0, 1] + [3] * 62 + [2] * 64 + [1] * 128)    # 3: no dot at all


def stored(mem):
    """1 for each byte that is a stored dot, 2 for one that is written through, 0 for a dark one"""
    return mem.translate(STORED)


# ---- the screen (4.3) -----------------------------------------------------------------

PEAK, REST, CURSOR, CROSS = 63, 35, 24, 44


def color(s):
    s = min(s, 378)
    if s <= 210:
        r, g, b = 30 * s // 210, 18 + 172 * s // 210, 8 + 62 * s // 210
    else:
        s -= 210
        r, g, b = 30 + 195 * s // 168, 190 + 65 * s // 168, 70 + 155 * s // 168
    return bytes([r & 0xFC | r >> 6, g, b & 0xFC | b >> 6])


COLORS = [color(s) for s in range(1500)]


def bright(v, now):
    """a byte of the memory in frame "now" """
    if v & 0x80:
        return round(REST + (PEAK - REST) * math.exp(-((now - v) % 128) / 8))
    if v & 0x40:
        age = (now - v) % 64
        return PEAK if age < 3 else round(PEAK * math.exp(-(age - 2) / 2))
    return REST if v == 1 else 0


def sums(mem, now, cursor=None):
    """the brightness of 520 lines of 694 pixels
    cursor: its first and last column and row, or the crosshair's column and row"""
    table = bytes(bright(v, now) for v in range(256))
    if not cursor and not any(mem):
        return [[0] * 694] * 520
    out = []
    for v in range(520):
        base = v // 2 * 3
        pair = []
        for r in (base, base + 1) if v % 2 == 0 else (base + 2, base + 1):
            row = bytearray(mem[r * DOTS:(r + 1) * DOTS].translate(table) + bytes(2))
            if cursor and len(cursor) == 2:
                for x in range(len(row)) if r == cursor[1] else cursor[:1]:
                    row[x] = max(row[x], CROSS)
            elif cursor and cursor[2] <= r <= cursor[3]:
                for x in range(cursor[0], cursor[1] + 1):
                    row[x] = max(row[x], CURSOR)
            pair.append(row)
        rows = [2 * p + q for p, q in zip(*pair)]
        line = []
        for u in range(0, 1041, 3):
            line += (2 * rows[u] + rows[u + 1], 2 * rows[u + 2] + rows[u + 1])
        out.append(line)
    return out


def picture(mem, title, now, cursor=None, light=None):
    """960x540 pixels, 3 bytes each.  With a title line, the top 20 rows are left black.
    light: from flash()"""
    black = [bytes(960 * 3)]
    out = black * (20 if title else 10)
    lines = sums(mem, now, cursor)
    if light:
        lines = light(lines)
    for line in lines:
        # a sum of the filter stops at 511 before the light is added, but so does the table at 378
        out.append(bytes(133 * 3) + b''.join([COLORS[s] for s in line]) + bytes((960 - 133 - 694) * 3))
    return b''.join(out + black * (540 - len(out)))


# ---- the flash (4.4) ---------------------------------------------------------------------

TUBE_ERASED, BOOM_ERASED, APART, ERASE_FRAMES = 2, 24, 30, 60


def fading(level, k):
    """after k frames"""
    for _ in range(k):
        level = max(0, level - level // 8 - 1)
    return level


def tube(k):
    """the light in frame k of a tube's flash"""
    return 120 if k == 0 else 240 if k < 8 else fading(240, k - 7)


def radius(k):
    return 16 + sum(30 - i if i < 16 else 14 for i in range(k))


def fall(i):
    return max(0, round(390 * math.exp(-i / 16) - 12)) if i < 63 else 0


@functools.lru_cache(1)
def places():
    """for each pixel its distance from the middle, and for each line the pixels that are sparks"""
    lines, state = [], 0xACE1
    for v in range(520):
        if v % 2 == 0:
            sparks = []
            for u in range(0, 694, 2):
                if not state & 0b1010010100010011:
                    sparks += (u, u + 1)
                state = state << 1 & 0xFFFF | (state >> 15 ^ state >> 13 ^ state >> 12 ^ state >> 10) & 1
        lines.append(([math.isqrt((u - 347) ** 2 + (v - 260) ** 2) for u in range(694)], sparks))
    return lines


def flash(kind, k, old=False):
    """what frame k of a flash makes of the lines of sums(); old: the old picture is still there"""
    if kind == 0:
        level = tube(k)
        return lambda lines: [[s + level for s in line] for line in lines]

    def light(lines):
        if k >= 56:
            return lines
        add, spark, r = [0] * 512, [0] * 512, radius(k)
        for d in range(min(r + 1, 512)):
            inner = fading(300, k)
            if k >= 9 and d <= radius(k - 9):
                inner += fall((radius(k - 9) - d) // 2) // 2
            add[d] = inner + fall((r - d) // 2)
            spark[d] = inner + fall((r - d) // 16 + k // 4)
        out = []
        for line, (dist, sparks) in zip(lines, places()):
            new = [(0 if old and d <= r else s) + add[d] for s, d in zip(line, dist)]
            for u in sparks:
                if dist[u] <= r:
                    new[u] += spark[dist[u]] - add[dist[u]]
            out.append(new)
        return out
    return light


def write_png(name, rgb, w=960, h=540):
    import struct
    import zlib

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    rows = b''.join(b'\0' + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    with open(name, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(rows, 6)) + chunk(b'IEND', b''))
