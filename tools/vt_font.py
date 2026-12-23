#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate the video terminal's fonts, Components/VT220/vt_font_pkg.vhd.

  vt_font.py            write the package
  vt_font.py --check    fail if the committed package is out of date
  vt_font.py --show STR [--narrow]   print glyphs as text

Letters come from the public-domain X11 fonts in Components/VT220/fonts, padded
to the 12x20 and 7x20 cells.  Characters that must join up with their
neighbours (lines, blocks, shades, scan lines) are drawn here at cell size.

Glyphs 0-255 are code page 437; the others follow in code point order.
"""
import os
import re
import sys
import unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'Components', 'VT220')
PKG = os.path.join(DIR, 'vt_font_pkg.vhd')
H = 20
SLOTS = 512

CP437 = (' ☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼' + bytes(range(32, 127)).decode()
         + '⌂' + bytes(range(128, 256)).decode('cp437'))
DEC_SUPPLEMENTAL = 'ŒœŸ'
DEC_GRAPHICS = '◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·'
TYPOGRAPHIC = '‐‑–—‘’‚“”„†‡…‹›€™−'


def glyph_list():
    more = set(DEC_SUPPLEMENTAL + DEC_GRAPHICS + TYPOGRAPHIC + '\ufffd')
    more |= {chr(c) for c in range(0xA0, 0x100)}
    more |= {chr(c) for c in range(0x2500, 0x25A0)}
    return list(CP437) + sorted(more - set(CP437))


# ---- characters from the X11 fonts -------------------------------------------

def read_bdf(name):
    text = open(os.path.join(DIR, 'fonts', name), encoding='latin-1').read()
    glyphs = {}
    for m in re.finditer(r'ENCODING (\d+)\n.*?BBX (\d+) (\d+) \S+ \S+\nBITMAP\n(.*?)ENDCHAR',
                         text, re.S):
        w, bits = int(m[2]), m[4].split()
        assert len(bits) == int(m[3])
        glyphs[int(m[1])] = [int(b, 16) >> (4 * len(b) - w) for b in bits]
    return glyphs


def from_font(rows, w, cell_w, ch):
    side = (cell_w - w) // 2
    top = (H - len(rows)) // 2
    out = [0] * top + [r << side for r in rows]
    out += [0] * (H - len(out))
    # the halves of the integral sign meet at the edge between two rows
    if ch == '⌠':
        out[top + len(rows):] = [out[top + len(rows) - 1]] * (H - top - len(rows))
    if ch == '⌡':
        out[:top] = [out[top]] * top
    return out


# ---- drawn characters ----------------------------------------------------------

class Cell:
    def __init__(self, w):
        self.w = w
        self.px = [[0] * w for _ in range(H)]
        # (first, last) pixel of each line style, across a vertical and a
        # horizontal line; a double line is two strokes
        if w == 12:
            self.v = {'L': [(5, 6)], 'H': [(4, 7)], 'D': [(3, 4), (7, 8)]}
            self.h = {'L': [(9, 10)], 'H': [(8, 11)], 'D': [(7, 8), (11, 12)]}
        else:
            self.v = {'L': [(3, 3)], 'H': [(2, 4)], 'D': [(2, 2), (4, 4)]}
            self.h = {'L': [(9, 9)], 'H': [(8, 10)], 'D': [(8, 8), (10, 10)]}

    def fill(self, x0, x1, y0, y1, on=1):
        for y in range(max(y0, 0), min(y1, H - 1) + 1):
            for x in range(max(x0, 0), min(x1, self.w - 1) + 1):
                self.px[y][x] = on

    def rows(self):
        return [int(''.join(map(str, r)), 2) for r in self.px]


OPPOSITE = {'U': 'D', 'D': 'U', 'L': 'R', 'R': 'L'}


def draw_arms(c, arms):
    """arms: direction -> style.  Draw each arm from its edge of the cell to
    the point where it meets the arms at right angles to it."""
    for d, style in arms.items():
        vert = d in 'UD'
        size = H if vert else c.w
        mine, cross = (c.v, c.h) if vert else (c.h, c.v)
        before, after = ('L', 'R') if vert else ('U', 'D')
        from_low = d in 'UL'            # the arm starts at row or column 0
        strokes = mine[style]
        for i, (a, b) in enumerate(strokes):
            if len(strokes) == 2:
                same, other = (before, after) if i == 0 else (after, before)
            else:
                same = before if before in arms else after
                other = after if same == before else before

            def reach(p, near):
                s = cross[arms[p]]
                if len(s) == 1:
                    return s[0][1] if from_low else s[0][0]
                first, last = (s[0], s[1]) if from_low else (s[1], s[0])
                line = first if near else last
                return line[1] if from_low else line[0]

            through = OPPOSITE[d] in arms
            both = before in arms and after in arms
            if len(strokes) == 1:
                if through or not (before in arms or after in arms):
                    end = size // 2 if from_low else (size - 1) // 2
                else:
                    end = reach(same, both)
            elif same in arms:
                end = reach(same, True)
            elif other in arms and not through:
                end = reach(other, False)
            else:
                end = size // 2 if from_low else (size - 1) // 2
            lo, hi = (0, end) if from_low else (end, size - 1)
            if vert:
                c.fill(a, b, lo, hi)
            else:
                c.fill(lo, hi, a, b)


def box_arms(name):
    """'DOWN LIGHT AND RIGHT HEAVY' and the like -> {'D': 'L', 'R': 'H'}"""
    weight = {'LIGHT': 'L', 'SINGLE': 'L', 'HEAVY': 'H', 'DOUBLE': 'D'}
    way = {'UP': 'U', 'DOWN': 'D', 'LEFT': 'L', 'RIGHT': 'R',
           'VERTICAL': 'UD', 'HORIZONTAL': 'LR'}
    arms, last = {}, None
    for part in name.split(' AND '):
        words = part.split()
        w = [weight[x] for x in words if x in weight]
        last = w[0] if w else last
        for x in words:
            if x in way:
                for d in way[x]:
                    arms[d] = last
            else:
                assert x in weight, name
    return arms


def draw(ch, w):
    """The rows of a drawn character, or None if it comes from the font."""
    code, name = ord(ch), unicodedata.name(ch)
    c = Cell(w)
    if name.startswith('BOX DRAWINGS '):
        name = name[13:]
        m = re.match(r'(LIGHT|HEAVY) (DOUBLE|TRIPLE|QUADRUPLE) DASH (\w+)', name)
        if m:
            n = {'DOUBLE': 2, 'TRIPLE': 3, 'QUADRUPLE': 4}[m[2]]
            draw_arms(c, box_arms(m[1] + ' ' + m[3]))
            size = H if m[3] == 'VERTICAL' else w
            gap = 1 if size < 12 else 2 if size == H and n < 4 else 1
            for i in range(n):          # a gap at the end of each dash
                e = (i + 1) * size // n - 1
                if m[3] == 'VERTICAL':
                    c.fill(0, w - 1, e - gap + 1, e, 0)
                else:
                    c.fill(e - gap + 1, e, 0, H - 1, 0)
        elif name.startswith('LIGHT ARC '):
            arms = box_arms('LIGHT ' + name[10:])
            draw_arms(c, arms)
            (x0, x1), (y0, y1) = c.v['L'][0], c.h['L'][0]
            # cut the corner and fill its inside
            sx, sy = (1 if 'R' in arms else -1), (1 if 'D' in arms else -1)
            ox, oy = (x0 if sx > 0 else x1), (y0 if sy > 0 else y1)
            c.px[oy][ox] = 0
            if w == 12:
                c.px[oy][ox + sx] = c.px[oy + sy][ox] = 0
                c.px[oy + 2 * sy][ox + 2 * sx] = 1
            else:
                c.px[oy + sy][ox + sx] = 1
        elif 'DIAGONAL' in name:
            for y in range(H):
                x = y * w // H
                wide = 1 if w == 12 else 0
                if code in (0x2572, 0x2573):
                    c.fill(x, x + wide, y, y)
                if code in (0x2571, 0x2573):
                    c.fill(w - 1 - x - wide, w - 1 - x, y, y)
        else:
            draw_arms(c, box_arms(name))
        return c.rows()

    if 0x23BA <= code <= 0x23BD:        # DEC scan lines 1, 3, 7, 9
        y = {0x23BA: 0, 0x23BB: 5, 0x23BC: 14, 0x23BD: 18}[code]
        c.fill(0, w - 1, y, y + (1 if w == 12 else 0))
        return c.rows()

    if not 0x2580 <= code <= 0x259F:
        return None
    hx, hy = w // 2, H // 2

    def part(size, eighths):
        return (size * eighths + 4) // 8
    if code == 0x2580:
        c.fill(0, w - 1, 0, hy - 1)
    elif code <= 0x2588:                # lower eighths, full block
        c.fill(0, w - 1, H - part(H, code - 0x2580), H - 1)
    elif code <= 0x258F:                # left eighths
        # the left half ends where the right half begins
        n = hx if code == 0x258C else part(w, 0x2590 - code)
        c.fill(0, n - 1, 0, H - 1)
    elif code == 0x2590:
        c.fill(hx, w - 1, 0, H - 1)
    elif code <= 0x2593:                # 25, 50 and 75 % shades
        for y in range(H):
            for x in range(w):
                light = y % 2 == 0 and (x + y) % 4 == 0
                dark = not (y % 2 == 0 and (x + y) % 4 == 0)
                c.px[y][x] = int([light, (x + y) % 2 == 0, dark][code - 0x2591])
    elif code == 0x2594:
        c.fill(0, w - 1, 0, part(H, 1) - 1)
    elif code == 0x2595:
        c.fill(w - part(w, 1), w - 1, 0, H - 1)
    else:
        name = name.replace('QUADRANT ', '')
        for q in name.split(' AND '):
            up, left = 'UPPER' in q, 'LEFT' in q
            c.fill(0 if left else hx, hx - 1 if left else w - 1,
                   0 if up else hy, hy - 1 if up else H - 1)
    return c.rows()


def build():
    glyphs = glyph_list()
    # glyph 0 is a second blank
    assert len(glyphs) == 443 and len(set(glyphs)) == 442, len(glyphs)
    fonts = {}
    for name, w, cell in (('10x20.bdf', 10, 12), ('7x14.bdf', 7, 7)):
        bdf = read_bdf(name)
        fonts[cell] = [draw(ch, cell) or from_font(bdf[ord(ch)], w, cell, ch)
                       for ch in glyphs]
    return glyphs, fonts


def package(glyphs, fonts):
    o = []
    p = o.append
    p('-- SPDX-License-Identifier: GPL-3.0-or-later')
    p('-- Generated by tools/vt_font.py; do not edit.')
    p('--')
    p('-- Letters: X11 misc-fixed 10x20 and 7x14, "Public domain font.  Share and')
    p('-- enjoy."  Lines, blocks and shades are drawn by the script.')
    p('')
    p('library ieee;')
    p('use ieee.std_logic_1164.all;')
    p('')
    p('package vt_font_pkg is')
    p('    constant VT_GLYPHS      : natural := %d;' % len(glyphs))
    p('    constant VT_GLYPH_ERROR : natural := %d;  -- U+FFFD' % glyphs.index('\ufffd'))
    p('')
    p('    -- Address: glyph * 20 + line.  The leftmost pixel is the high bit.')
    p('    type vt_font12_t is array (0 to %d) of std_logic_vector(11 downto 0);' % (SLOTS * H - 1))
    p('    type vt_font7_t  is array (0 to %d) of std_logic_vector(6 downto 0);' % (SLOTS * H - 1))
    p('')
    p('    -- Unicode to glyph, in code point order, for a binary search; the')
    p('    -- unused entries at the end hold the highest code point.')
    p('    -- Each entry: code point (16 bits) & glyph (9 bits).')
    p('    type vt_unicode_t is array (0 to %d) of std_logic_vector(24 downto 0);' % (SLOTS - 1))
    p('')
    table = sorted((ord(ch), i) for ch, i in {c: n for n, c in enumerate(glyphs)}.items())
    table += [(0xFFFF, glyphs.index('\ufffd'))] * (SLOTS - len(table))
    p('    constant VT_UNICODE : vt_unicode_t := (')
    for i in range(0, SLOTS, 4):
        p('        ' + ', '.join('"%s"' % format(u << 9 | g, '025b') for u, g in table[i:i + 4])
          + (',' if i + 4 < SLOTS else ''))
    p('    );')
    for cell in (12, 7):
        p('')
        p('    constant VT_FONT%d : vt_font%d_t := (' % (cell, cell))
        for i, ch in enumerate(glyphs):
            p('        -- %d: U+%04X' % (i, ord(ch)))
            rows = ['"%s"' % format(r, '0%db' % cell) for r in fonts[cell][i]]
            for j in range(0, H, 5):
                p('        ' + ', '.join(rows[j:j + 5]) + ',')
        p("        others => (others => '0')")
        p('    );')
    p('end package vt_font_pkg;')
    return '\n'.join(o) + '\n'


def show(text, glyphs, font, w):
    """Characters side by side, as they appear on the screen."""
    for line in text.split('\\n'):
        rows = [font[glyphs.index(ch)] for ch in line]
        for y in range(H):
            print(''.join(format(r[y], '0%db' % w) for r in rows)
                  .replace('0', '·').replace('1', '█'))


def main():
    args = sys.argv[1:]
    glyphs, fonts = build()
    if args[:1] == ['--show']:
        w = 7 if '--narrow' in args else 12
        show(args[1], glyphs, fonts[w], w)
        return
    text = package(glyphs, fonts)
    if args == ['--check']:
        if not os.path.exists(PKG) or open(PKG).read() != text:
            sys.exit('vt_font: %s is out of date; run tools/vt_font.py' % PKG)
        print('vt_font: OK (%d glyphs)' % len(glyphs))
    elif args:
        sys.exit(__doc__)
    else:
        open(PKG, 'w').write(text)


if __name__ == '__main__':
    main()
