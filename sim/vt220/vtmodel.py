# SPDX-License-Identifier: GPL-3.0-or-later
"""A model of the video terminal's core, written from doc/TERMINAL_DESIGN.md
and not from vt_core.vhd, to check the hardware against (test_core.py).

Cells are integers in the format of section 12.2.
"""
import bisect
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import vt_font                                                      # noqa: E402

GLYPHS = {ch: i for i, ch in enumerate(vt_font.glyph_list()) if i}
ERROR = GLYPHS['\ufffd']
GRAPHICS, SUPPLEMENTAL = vt_font.charsets(vt_font.glyph_list())
WIDTHS = vt_font.read_widths()

FLAGS = {1: 28, 2: 29, 3: 30, 5: 33, 7: 34, 8: 35, 9: 36}
OFF = {22: (28, 29), 23: (30,), 24: (31, 32), 25: (33,), 27: (34,), 28: (35,), 29: (36,)}
LEVELS = (0, 0x5F, 0x87, 0xAF, 0xD7, 0xFF)
DEFAULT = 1 << 26 | 1 << 27
PROT = 1 << 37


def cube(r, g, b):
    def near(v):
        return min(range(6), key=lambda i: (abs(LEVELS[i] - v), -i))
    return 16 + 36 * near(r) + 6 * near(g) + near(b)


class Row(list):
    size = 0        # 1 = double width, 2 / 3 = top / bottom half of double height


class Model:
    def __init__(self, fixed=False):
        self.fixed = fixed
        self.npages = 1 if fixed else 2
        self.cfg = (0, 0, 0, 0, 0)
        self.reset()

    # ---- state ----------------------------------------------------------------
    def reset(self):
        self.out = []
        self.ris()
        self.resized = False        # since the last machine reset

    def ris(self):
        wide, rows, vt, bs, self.titled = (*self.cfg, 0)[:5]
        self.titles = [None, None]          # its own and the Dazzler's; None = the page's name
        self.ended = None
        self.cols = 132 if wide and not self.fixed else 80
        self.rows = 25 if self.fixed else {1: 24, 2: 27 - self.titled}.get(rows, 25)
        self.vt, self.bs = vt, bs
        self.eight = self.strip = False
        self.arm = True
        self.page = 0
        self.tabs = {c for c in range(8, 132, 8)}
        self.last = 32
        self.soft()
        self.resize(self.cols, self.rows)
        self.state = 'ground'
        self.utf8, self.pending, self.need, self.skip = False, b'', 0, False

    def soft(self):
        self.irm = self.lnm = self.ckm = self.rev = self.org = self.pad = False
        self.awm = self.blink = self.show = self.allow = True
        self.shape = 0
        self.attr = DEFAULT
        self.charsets_default()
        self.saved = [None, None]
        self.top, self.bot = 0, self.rows - 1

    def charsets_default(self):
        self.g, self.gl, self.gr, self.ss = ['B', 'B', '<', '<'], 0, 2, 0

    def resize(self, cols, rows):
        self.resized = True
        if self.fixed:
            cols, rows = 80, 25
        self.hist, self.view = [], 0        # scrollback, and how far the view is back
        if rows == 27 and self.titled:
            rows = 26
        self.cols, self.rows = cols, rows
        self.pages = [[self.blank_row() for _ in range(rows)] for _ in range(self.npages)]
        self.x = self.y = 0
        self.wrap = False
        self.top, self.bot = 0, rows - 1

    def configure(self, wide, rows, vt, bs, titled=0):
        old, self.cfg = self.cfg, (wide, rows, vt, bs, titled)
        self.titled = titled
        if (wide, rows) != old[:2] and not self.fixed:
            self.resize(132 if wide else 80, {1: 24, 2: 27}.get(rows, 25))
        elif self.rows == (27 if titled else 26):
            self.resize(self.cols, 27)
        if vt != old[2]:
            self.vt, self.strip, self.utf8 = vt, False, False
            self.need = 0
        if bs != old[3]:
            self.bs = bs

    @property
    def scr(self):
        return self.pages[self.page]

    @property
    def shown(self):
        """the lines on the screen: scr, or what it was before"""
        return (self.hist[len(self.hist) - self.view:] + self.scr)[:self.rows]

    def blank(self, glyph=32):
        return glyph | self.attr & (0xFF << 18 | 1 << 27) | 1 << 26

    def blank_row(self):
        return Row([self.blank()] * self.cols)

    @property
    def last_col(self):
        """of the cursor's row"""
        return self.cols // (2 if self.scr[self.y].size else 1) - 1

    def settle(self):
        """the cursor does not stay beyond the end of a double-size line"""
        if self.x > self.last_col:
            self.x, self.wrap = self.last_col, False

    def line_size(self, size):
        self.wrap = False
        self.scr[self.y].size = size
        if size:
            line = self.y * self.cols
            self.erase(line + self.cols // 2, line + self.cols - 1)

    def erase_display(self, a, b, glyph=32):
        """as erase; lines erased from end to end become single-size"""
        self.erase(a, b, glyph=glyph)
        for r, row in enumerate(self.scr):
            if a <= r * self.cols and (r + 1) * self.cols - 1 <= b:
                row.size = 0

    # ---- actions --------------------------------------------------------------
    def at(self, x=None, y=None):
        if x is not None:
            self.x = max(0, min(x, self.cols - 1))
        if y is not None:
            self.y = max(0, min(y, self.rows - 1))
        self.wrap = False

    def scroll(self, top, bot, n, save=False):
        """n > 0: up.  save: lines off the top of the main page go to the scrollback"""
        rows = self.scr[top:bot + 1]
        k = min(abs(n), len(rows))
        if save and n > 0 and top == 0 and self.page == 0:
            most = 48 if self.fixed else 458
            self.hist = (self.hist + rows[:k])[-most:]
            if self.view:
                self.view = min(self.view + k, most)
        new = [self.blank_row() for _ in range(k)]
        self.scr[top:bot + 1] = rows[k:] + new if n > 0 else new + rows[:len(rows) - k]

    def index(self):
        self.wrap = False
        if self.y == self.bot:
            self.scroll(self.top, self.bot, 1, True)
        elif self.y < self.rows - 1:
            self.y += 1

    def rindex(self):
        self.wrap = False
        if self.y == self.top:
            self.scroll(self.top, self.bot, -1)
        elif self.y:
            self.y -= 1

    def erase(self, a, b, selective=False, glyph=32):
        for i in range(a, b + 1):
            r, c = divmod(i, self.cols)
            if not (selective and self.scr[r][c] & PROT):
                self.scr[r][c] = self.blank(glyph)

    def put(self, glyph):
        if self.wrap:
            self.wrap = False
            if self.awm:
                self.x = 0
                self.index()
        row = self.scr[self.y]
        if self.irm:
            row[self.x + 1:self.last_col + 1] = row[self.x:self.last_col]
        row[self.x] = glyph | self.attr
        self.last = glyph
        if self.x == self.last_col:
            self.wrap = self.awm
        else:
            self.x += 1

    def home(self):
        self.at(0, self.top if self.org else 0)

    def row_abs(self, n):
        n = max(n, 1) - 1
        self.at(y=min(n + self.top, self.bot) if self.org else n)

    def up(self, n):
        self.at(y=max(self.y - n, self.top if self.y >= self.top else 0))

    def down(self, n):
        self.at(y=min(self.y + n, self.bot if self.y <= self.bot else self.rows - 1))

    def tab(self, n):
        for _ in range(min(n, 140)):
            if self.x == self.last_col:
                break
            self.at(x=min([t for t in self.tabs if t > self.x] + [self.last_col]))

    def backtab(self, n):
        self.wrap = False
        for _ in range(min(n, 140)):
            self.at(x=max([t for t in self.tabs if t < self.x] + [0]))

    def save(self):
        self.saved[self.page] = (self.x, self.y, self.wrap, self.org, self.attr,
                                 self.g[:], self.gl, self.gr)

    def restore(self):
        s = self.saved[self.page] or (0, 0, False, False, DEFAULT, ['B', 'B', '<', '<'], 0, 2)
        self.at(s[0], s[1])
        _, _, self.wrap, self.org, self.attr, g, self.gl, self.gr = s
        self.g, self.ss = g[:], 0

    # ---- keyboard: the keys that move the view, and characters -------------------
    def key(self, kind, code, mods=''):
        code = ord(code) if isinstance(code, str) else code
        step = {(5, 5): self.rows // 2, (5, 6): -(self.rows // 2), (4, 65): 1, (4, 66): -1}.get((kind, code))
        if mods == 's' and step:
            self.view = max(0, min(self.view + step, len(self.hist))) if self.page == 0 else 0
        elif mods in ('sc', 'cs') and kind == 5 and code in (5, 6):
            self.view = len(self.hist) if code == 5 and self.page == 0 else 0
        else:
            self.view = 0
            assert kind == 0 and not mods
            self.send([code])

    # ---- replies ----------------------------------------------------------------
    def send(self, data):
        if len(self.out) + len(data) <= 63:
            self.out += data

    def csi(self, text):
        self.send(([0x9B] if self.eight and not self.utf8 else [0x1B, 0x5B]) + list(text.encode()))

    # ---- parser -------------------------------------------------------------------
    def feed(self, data):
        for b in data:
            self.byte(b)

    def byte(self, b):
        if self.strip:
            b &= 0x7F
        if self.utf8:
            self.decode(b)
        else:
            self.item(b, self.vt and 0x80 <= b < 0xA0)

    def decode(self, b):
        """UTF-8 (3.3); second bytes that make overlong forms, surrogates or
        codes above 10FFFF are errors"""
        if self.need:
            first = {0xE0: (0xA0, 0xBF), 0xED: (0x80, 0x9F), 0xF0: (0x90, 0xBF), 0xF4: (0x80, 0x8F)}
            lo, hi = first.get(self.pending[0], (0x80, 0xBF)) if len(self.pending) == 1 else (0x80, 0xBF)
            if lo <= b <= hi:
                self.pending += bytes([b])
                if len(self.pending) == self.need:
                    self.need = 0
                    self.character(ord(self.pending.decode()))
                return
            self.need = 0
            self.skip = True
            self.character(0xFFFD)
        if b < 0x80:
            self.skip = False
            self.item(b, False)
        elif 0xC2 <= b <= 0xF4:
            self.pending, self.need = bytes([b]), 2 if b < 0xE0 else 3 if b < 0xF0 else 4
            self.skip = False
        elif not (b < 0xC0 and self.skip):
            self.skip = True
            self.character(0xFFFD)

    def character(self, code):
        """a character from U+0080"""
        if code < 0xA0:
            self.item(code, True)
        elif self.state == 'string':
            self.length += 1
            width = WIDTHS[bisect.bisect_right(WIDTHS, (code, 9)) - 1][1]
            self.string += [[GLYPHS.get(chr(code), ERROR)], [], [ERROR, 32]][width]
            if self.length == 4096:
                self.state = 'ground'
        elif self.state == 'ground':
            width = WIDTHS[bisect.bisect_right(WIDTHS, (code, 9)) - 1][1]
            if width == 1:
                return
            self.ss = 0
            if width == 2:
                if self.x == self.last_col and self.awm:
                    self.wrap = True
                self.put(ERROR)
                self.put(32)
            else:
                self.put(GLYPHS.get(chr(code), ERROR))

    def printable(self, b):
        """the glyph of a byte in the character set that applies to it"""
        if self.fixed or b >= 0x80 and not self.vt:
            self.ss = 0
            return b
        s = self.g[self.ss or (self.gr if b >= 0x80 else self.gl)]
        self.ss = 0
        b &= 0x7F
        if s == '0':
            return GRAPHICS[b]
        if s == '<':
            return SUPPLEMENTAL[b]
        if b == 0x7F:
            return ERROR
        return GLYPHS['£'] if s == 'A' and b == 0x23 else b

    def item(self, b, c1):
        self.obey(b, c1)
        self.settle()

    def title(self, string):
        """an OSC string that has ended (16.2): bytes, and glyphs of decoded characters"""
        number = ''
        while string and isinstance(string[0], bytes) and string[0].isdigit():
            number += string.pop(0).decode()
        if not string or string.pop(0) != b';':
            return
        which = {0: 0, 2: 0, 1976: 1}.get(int(number or 0))
        if which is None or which and self.fixed:
            return
        text = []
        for c in string:
            if isinstance(c, bytes):
                c = c[0]
                if c < 32 or c == 127:
                    continue
                if c > 127 and self.vt and not self.fixed:
                    c = SUPPLEMENTAL[c & 127]
            text.append(c)
        self.titles[which] = text[:60] or None

    def obey(self, b, c1):
        ended, self.ended = self.ended, None
        if self.state == 'string' and self.osc:
            if b == 0x1B:
                self.ended = self.string
            elif c1 and b == 0x9C:
                self.title(self.string)
        if ended is not None and self.state == 'esc' and self.inter == '' and b == 0x5C:
            self.title(ended)
        if b in (0x18, 0x1A):
            self.state = 'ground'
        elif b == 0x1B:
            self.state, self.inter = 'esc', ''
        elif c1:
            self.state = 'ground'
            self.esc_final('', chr(b - 0x40))
        elif self.state == 'string':
            self.length += 1
            if self.length == 4096 or self.osc and b == 7:
                self.state = 'ground'
                if self.osc and b == 7:
                    self.title(self.string)
            self.string.append(bytes([b]))
        elif b < 0x20:
            self.control(b)
        elif self.state == 'ground':
            if b != 0x7F:
                self.put(self.printable(b))
            elif not self.vt and self.x:
                self.at(self.x - 1)
                self.scr[self.y][self.x] = self.blank()
        elif b >= 0x7F:
            pass
        elif self.state == 'esc':
            if b < 0x30:
                self.inter += chr(b)
            else:
                self.state = 'ground'
                self.esc_final(self.inter, chr(b))
        elif self.state == 'csi':
            if b >= 0x40:
                self.state = 'ground'
                self.csi_final(self.text, chr(b))
            else:
                self.text += chr(b)

    def control(self, b):
        if b == 8:
            self.at(self.x - 1)
        elif b == 9:
            self.tab(1)
        elif b == 12 and not self.vt:
            self.home()
            self.erase_display(0, self.cols * self.rows - 1)
        elif b in (10, 11, 12):
            if self.lnm:
                self.x = 0
            self.index()
        elif b == 13:
            self.at(0)
        elif b in (14, 15) and not self.fixed:
            self.gl = 15 - b

    def esc_final(self, inter, c):
        if inter == '':
            if c == '[':
                self.state, self.text = 'csi', ''
            elif c in ']PX^_':
                self.state, self.osc, self.length = 'string', c == ']', 0
                self.string = []
            elif c == 'D':
                self.index()
            elif c == 'E':
                self.x = 0
                self.index()
            elif c == 'M':
                self.rindex()
            elif c == 'H':
                self.tabs.add(self.x)
            elif c == '7':
                self.save()
            elif c == '8':
                self.restore()
            elif c == '=':
                self.pad = True
            elif c == '>':
                self.pad = False
            elif c == 'Z':
                self.csi('?62;1;6;22c')
            elif c == 'c':
                self.ris()
            elif self.fixed:
                pass
            elif c in 'NO':
                self.ss = 'NO'.index(c) + 2
            elif c in 'no':
                self.gl = 'no'.index(c) + 2
            elif c in '~}|':
                self.gr = '~}|'.index(c) + 1
        elif inter and inter in '()*+' and not self.fixed:
            self.g['()*+'.index(inter)] = c if c in '0<A' else 'B'
        elif inter == '%' and c in 'G@' and not self.fixed:
            self.utf8, self.need, self.skip = c == 'G', 0, False
        elif inter == '#' and c == '8':
            self.attr = DEFAULT
            self.top, self.bot = 0, self.rows - 1
            self.at(0, 0)
            self.erase_display(0, self.cols * self.rows - 1, glyph=ord('E'))
        elif inter == '#' and c in '3456':
            self.line_size({'3': 2, '4': 3, '5': 0, '6': 1}[c])
        elif inter == ' ' and c == 'F':
            self.eight = False
        elif inter == ' ' and c == 'G':
            self.eight = not self.strip

    def csi_final(self, text, c):
        priv = ''
        if text and text[0] in '<=>?':
            priv, text = text[0], text[1:]
        body = text.rstrip(''.join(map(chr, range(0x20, 0x30))))
        inter = text[len(body):]
        if any(ch not in '0123456789:;' for ch in body):
            return
        # (value, follows a colon) for up to 16 parameters
        ps, colon, digits = [], False, ''
        for ch in body + ';':
            if ch.isdigit():
                digits += ch
            else:
                ps.append((min(int(digits or 0), 16383), colon))
                digits, colon = '', ch == ':'
        ps = ps[:16]
        if priv == inter == '' and c == 'm':
            return self.sgr(ps)
        if self.colon_early(body):
            return
        ps = [v for v, _ in ps]
        p = ps + [0] * (4 - len(ps))
        n = max(p[0], 1)
        size = self.cols * self.rows
        here = self.y * self.cols + self.x
        line = self.y * self.cols
        if priv == '?' and inter == '':
            if c in 'hl':
                for m in ps:
                    self.private_mode(m, c == 'h')
                    self.settle()
            elif c == 'J' and p[0] < 3:
                a, b = [(here, size - 1), (0, here), (0, size - 1)][p[0]]
                self.erase(a, b, True)
            elif c == 'K' and p[0] < 3:
                a, b = [(here, line + self.cols - 1), (line, here),
                        (line, line + self.cols - 1)][p[0]]
                self.erase(a, b, True)
            elif c == 'n':
                if p[0] == 6:
                    self.csi('?' + self.position() + 'R')
                elif p[0] == 15:
                    self.csi('?13n')
                elif p[0] == 25:
                    self.csi('?21n')
        elif priv == '>' and inter == '':
            if c == 'c' and p[0] == 0:
                self.csi('>1;10;0c')
        elif priv:
            pass
        elif inter == '!' and c == 'p':
            self.soft()
        elif inter == '"' and c == 'q':
            if p[0] < 3:
                self.attr = self.attr & ~PROT | (PROT if p[0] == 1 else 0)
        elif inter == '"' and c == 'p' and p[0] in (61, 62):
            self.soft()
            self.vt = 1
            self.utf8 = False
            self.strip = p[0] == 61
            self.eight = p[0] == 62 and p[1] != 1
        elif inter == ' ' and c == 'q' and p[0] <= 6:
            self.shape = (0, 1, 1, 0, 0, 2, 2)[p[0]]
            self.blink = p[0] == 0 or p[0] % 2 == 1
        elif inter:
            pass
        elif c == 'A':
            self.up(n)
        elif c == 'B':
            self.down(n)
        elif c in 'Ca':
            self.at(self.x + n)
        elif c == 'D':
            self.at(self.x - n)
        elif c == 'E':
            self.down(n)
            self.x = 0
        elif c == 'F':
            self.up(n)
            self.x = 0
        elif c in 'G`':
            self.at(n - 1)
        elif c == 'd':
            self.row_abs(p[0])
        elif c == 'e':
            self.at(y=min(self.y + n, self.bot) if self.org else self.y + n)
        elif c in 'Hf':
            self.row_abs(p[0])
            self.at(max(p[1], 1) - 1)
        elif c == 'I':
            self.tab(n)
        elif c == 'Z':
            self.backtab(n)
        elif c == 'g':
            if p[0] == 0:
                self.tabs.discard(self.x)
            elif p[0] == 3:
                self.tabs = set()
        elif c == 'r':
            top, bot = n, min(p[1] or self.rows, self.rows)
            if top < bot:
                self.top, self.bot = top - 1, bot - 1
                self.home()
        elif c == 'S':
            self.scroll(self.top, self.bot, n, True)
        elif c == 'T':
            self.scroll(self.top, self.bot, -n)
        elif c in 'LM':
            if self.top <= self.y <= self.bot:
                self.scroll(self.y, self.bot, -n if c == 'L' else n)
                self.at(0)
        elif c == 'J' and p[0] == 3:
            self.hist, self.view = [], 0
        elif c == 'J' and p[0] < 3:
            if p[0] == 2 and not self.vt:
                self.home()
            a, b = [(here, size - 1), (0, here), (0, size - 1)][p[0]]
            self.erase_display(a, b)
        elif c == 'K' and p[0] < 3:
            a, b = [(here, line + self.cols - 1), (line, here), (line, line + self.cols - 1)][p[0]]
            self.erase(a, b)
        elif c == 'X':
            self.erase(here, min(here + n, line + self.cols) - 1)
        elif c in '@P':
            self.wrap = False
            row = self.scr[self.y]
            end = self.last_col + 1
            k = min(n, end - self.x)
            if c == '@':
                row[self.x:end] = [self.blank()] * k + row[self.x:end - k]
            else:
                row[self.x:end] = row[self.x + k:end] + [self.blank()] * k
        elif c == 'b':
            for _ in range(min(n, size)):
                self.put(self.last)
        elif c in 'hl':
            for m in ps:
                if m == 4:
                    self.irm = c == 'h'
                elif m == 20:
                    self.lnm = c == 'h'
        elif c == 'n':
            if p[0] == 5:
                self.csi('0n')
            elif p[0] == 6:
                self.csi(self.position() + 'R')
        elif c == 'c':
            if p[0] == 0:
                self.csi('?62;1;6;22c')
        elif c == 's':
            self.save()
        elif c == 'u':
            self.restore()
        elif c == 't':
            self.window(p)

    @staticmethod
    def colon_early(body):
        """a ':' among the separators of the first 16 parameters"""
        return ':' in [ch for ch in body if ch in ':;'][:16]

    def position(self):
        return '%d;%d' % (self.y + 1 - (self.top if self.org else 0), self.x + 1)

    def window(self, p):
        if p[0] == 18:
            self.csi('8;%d;%dt' % (self.rows, self.cols))
        elif self.fixed:
            pass
        elif p[0] in (24, 25, 27) or p[0] == 26 and self.titled:
            self.resize(self.cols, p[0])
        elif p[0] == 8 and p[1] in (0, 24, 25, 27) + (26,) * self.titled and p[2] in (0, 80, 132):
            cols = p[2] or self.cols
            if self.allow or cols == self.cols:
                self.resize(cols, p[1] or self.rows)

    def private_mode(self, m, on):
        if m == 1:
            self.ckm = on
        elif m == 3:
            if self.allow and not self.fixed:
                self.resize(132 if on else 80, self.rows)
        elif m == 5:
            self.rev = on
        elif m == 6:
            self.org = on
            self.home()
        elif m == 7:
            self.awm = on
            self.wrap = self.wrap and on
        elif m == 8:
            self.arm = on
        elif m == 12:
            self.blink = on
        elif m == 25:
            self.show = on
        elif m == 40:
            self.allow = on
        elif m == 66:
            self.pad = on
        elif m == 67:
            self.bs = not on
        elif m == 1048:
            if on:
                self.save()
            else:
                self.restore()
        elif self.npages == 2 and m in (47, 1047, 1049):
            if m == 1049 and on:
                self.save()
            if m == 1047 and not on and self.page:
                self.erase_display(0, self.cols * self.rows - 1)
            self.page = int(on)
            if on:
                self.view = 0
            if m == 1049 and on:
                self.erase_display(0, self.cols * self.rows - 1)
            if m == 1049 and not on:
                self.restore()

    def colour(self, base, value, default=False):
        """base 10 = foreground, 18 = background"""
        flag = 1 << (26 if base == 10 else 27)
        self.attr &= ~(0xFF << base | flag)
        self.attr |= flag if default else value << base

    def sgr(self, ps):
        i = 0
        while i < len(ps):
            v, sub = ps[i]
            i += 1
            if sub:
                continue
            subs = []
            while i < len(ps) and ps[i][1]:
                subs.append(ps[i][0])
                i += 1
            if v in (38, 48, 58):
                if subs:
                    args = subs
                    if args[0] == 2 and len(args) >= 5:
                        args = [2] + args[2:5]
                else:
                    kind = ps[i][0] if i < len(ps) else 0
                    k = {5: 2, 2: 4}.get(kind, 1)
                    args = [a for a, _ in ps[i:i + k]]
                    i += k
                value = None
                if args[:1] == [5] and len(args) >= 2 and args[1] < 256:
                    value = args[1]
                elif args[:1] == [2] and len(args) >= 4:
                    value = cube(*args[1:4])
                if value is not None and v != 58:
                    self.colour(10 if v == 38 else 18, value)
            elif v == 0:
                self.attr = DEFAULT | self.attr & PROT
            elif v == 4:
                self.attr &= ~(3 << 31)
                kind = subs[0] if subs else 1
                self.attr |= {0: 0, 2: 1 << 32}.get(kind, 1 << 31)
            elif v == 21:
                self.attr = self.attr & ~(3 << 31) | 1 << 32
            elif v in FLAGS:
                self.attr |= 1 << FLAGS[v]
            elif v in OFF:
                for bit in OFF[v]:
                    self.attr &= ~(1 << bit)
            elif 30 <= v < 38 or 90 <= v < 98:
                self.colour(10, v - 30 if v < 38 else v - 82)
            elif 40 <= v < 48 or 100 <= v < 108:
                self.colour(18, v - 40 if v < 48 else v - 92)
            elif v == 39:
                self.colour(10, 0, True)
            elif v == 49:
                self.colour(18, 0, True)
