#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate the video terminal's fonts, Components/VT220/vt_font_pkg.vhd, and those of
its Tektronix 4014 mode, Components/TEK4014/tek_font_pkg.vhd.

  vt_font.py            write the packages
  vt_font.py --check    fail if a committed package is out of date
  vt_font.py --show STR [--narrow]   print glyphs as text
  vt_font.py --widths   write fonts/widths.txt from Python's Unicode data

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
TEK_PKG = os.path.join(ROOT, 'Components', 'TEK4014', 'tek_font_pkg.vhd')
H = 20
SLOTS = 512
WIDTHS = os.path.join(DIR, 'fonts', 'widths.txt')
LOOKUP = 1024

CP437 = (' ☺☻♥♦♣♠•◘○◙♂♀♪♫☼►◄↕‼¶§▬↨↑↓→←∟↔▲▼' + bytes(range(32, 127)).decode()
         + '⌂' + bytes(range(128, 256)).decode('cp437'))
DEC_SUPPLEMENTAL = 'ŒœŸ'
DEC_GRAPHICS = '◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·'
TYPOGRAPHIC = '‐‑–—‘’‚“”„†‡…‹›€™−'


def width_class(c):
    """0 = one cell, 1 = none, 2 = two cells, None = unassigned: as its neighbours"""
    cat = unicodedata.category(chr(c))
    if cat == 'Cn':
        return 2 if 0x20000 <= c <= 0x3FFFD else None
    if (cat in ('Mn', 'Me', 'Cf', 'Zl', 'Zp') or 0x1160 <= c <= 0x11FF) and c != 0xAD:
        # combining marks of the scripts above U+FFFF are left out, for space
        return 1 if c < 0x10000 or c >= 0xE0000 else 0
    return 2 if unicodedata.east_asian_width(chr(c)) in 'WF' and cat not in ('Cs', 'Co') else 0


def write_widths():
    out = [(0, 0)]
    for c in range(0x80, 0x110000):
        k = width_class(c)
        if k is not None and k != out[-1][1]:
            out.append((c, k))
    with open(WIDTHS, 'w') as f:
        f.write('# Cells a character takes: 0 = one, 1 = none (combining, zero width), 2 = two.\n'
                '# Each line holds from its code point to the next one.\n'
                '# Written by tools/vt_font.py --widths from Unicode %s.\n' % unicodedata.unidata_version)
        f.writelines('%05X %d\n' % e for e in out)


def read_widths():
    lines = [x.split() for x in open(WIDTHS) if x[0] != '#']
    return [(int(c, 16), int(k)) for c, k in lines]


def charsets(glyphs):
    """Glyphs of the codes 00-7F in DEC Special Graphics and DEC Supplemental"""
    graphics = list(range(128))
    graphics[0x5F] = 32
    for i, ch in enumerate(DEC_GRAPHICS):
        graphics[0x60 + i] = glyphs.index(ch)
    sup = [glyphs.index('\ufffd')] * 128
    for c in range(0xA1, 0x100):
        if c not in (0xA4, 0xA6, 0xAC, 0xAD, 0xAE, 0xAF, 0xB4, 0xB8, 0xBE, 0xD0, 0xDE, 0xF0, 0xFE, 0xFF):
            sup[c - 0x80] = glyphs.index(chr(c))
    for c, ch in ((0xA8, '¤'), (0xD7, 'Œ'), (0xDD, 'Ÿ'), (0xF7, 'œ'), (0xFD, 'ÿ')):
        sup[c - 0x80] = glyphs.index(ch)
    graphics[0x7F] = glyphs.index('\ufffd')
    graphics[0x20] = sup[0x20] = 32
    return graphics, sup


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
    widths = read_widths()
    table = sorted((ord(ch), i) for i, ch in enumerate(glyphs) if ord(ch) >= 0x80)
    p('    -- Two tables in code point order, for a binary search.  Each entry: code')
    p('    -- point (21 bits) & value (9 bits).  From 0: the cells characters take, up')
    p('    -- to the next entry; 0 = one, 1 = none, 2 = two.  From VT_WIDTHS: glyphs of')
    p('    -- the characters from U+0080.')
    p('    constant VT_WIDTHS      : natural := %d;' % len(widths))
    p('    constant VT_CODES       : natural := %d;' % len(table))
    p('    type vt_unicode_t is array (0 to %d) of std_logic_vector(29 downto 0);' % (LOOKUP - 1))
    p('')
    p('    -- DEC Special Graphics (0-127) and DEC Supplemental (128-255) to glyph')
    p('    type vt_charsets_t is array (0 to 255) of natural range 0 to %d;' % (SLOTS - 1))
    graphics, sup = charsets(glyphs)
    p('    constant VT_CHARSETS : vt_charsets_t := (')
    both = graphics + sup
    for i in range(0, 256, 16):
        p('        ' + ', '.join(map(str, both[i:i + 16])) + (',' if i < 240 else ''))
    p('    );')
    p('')
    table = widths + table
    assert len(table) <= LOOKUP, len(table)
    table += [(0x1FFFFF, 0)] * (LOOKUP - len(table))
    p('    constant VT_UNICODE : vt_unicode_t := (')
    for i in range(0, LOOKUP, 3):
        p('        ' + ', '.join('"%s"' % format(u << 9 | g, '030b') for u, g in table[i:i + 3])
          + (',' if i + 3 < LOOKUP else ''))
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


# ---- the 4014's characters: the same letters, without the padding of a cell --------

# font file, columns and rows left out (they are blank in 21 to 7E), rows kept
TEK_FONTS = (('10x20.bdf', 10, 1, 3, 17), ('7x14.bdf', 7, 0, 1, 13))
TEK_WORDS = 3072


def tek_words():
    """9 dots each, the leftmost in the high bit: the large font, then the small one"""
    out = []
    for name, w, left, top, rows in TEK_FONTS:
        bdf = read_bdf(name)
        for c in range(0x21, 0x7F):
            g = [b << (9 + left - w) for b in bdf[c]]
            assert max(g) < 512 and not any(g[:top] + g[top + rows:]), chr(c)
            out += g[top:top + rows]
    return out


def tek_package():
    words = tek_words()
    big = 94 * TEK_FONTS[0][4]
    o = ['-- SPDX-License-Identifier: GPL-3.0-or-later',
         '-- Generated by tools/vt_font.py; do not edit.',
         '--',
         '-- The characters 21 to 7E of X11 misc-fixed 10x20 and 7x14, "Public domain font.',
         '-- Share and enjoy.", for the 4014 (tek_draw.vhd).  Blank rows and columns that all',
         '-- of them have are left out.',
         '',
         'library ieee;',
         'use ieee.std_logic_1164.all;',
         '',
         'package tek_font_pkg is',
         '    -- Rows of 9 dots, the leftmost in the high bit, from the top down.  From 0: 17 rows',
         '    -- of each large character.  From TEK_SMALL: 13 rows of each small one, 7 dots wide.',
         '    constant TEK_SMALL : natural := %d;' % big,
         '    type tek_font_t is array (0 to %d) of std_logic_vector(8 downto 0);' % (TEK_WORDS - 1),
         '    constant TEK_FONT : tek_font_t := (']
    at = 0
    for _, _, _, _, rows in TEK_FONTS:
        for c in range(0x21, 0x7F):
            o.append('        -- %02X' % c)
            g = ['"%s"' % format(x, '09b') for x in words[at:at + rows]]
            at += rows
            for j in range(0, rows, 7):
                o.append('        ' + ', '.join(g[j:j + 7]) + ',')
    assert at == len(words) <= TEK_WORDS
    o += ["        others => (others => '0')", '    );', 'end package tek_font_pkg;']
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
    if args == ['--widths']:
        return write_widths()
    glyphs, fonts = build()
    if args[:1] == ['--show']:
        w = 7 if '--narrow' in args else 12
        show(args[1], glyphs, fonts[w], w)
        return
    files = ((PKG, package(glyphs, fonts)), (TEK_PKG, tek_package()))
    if args == ['--check']:
        for name, text in files:
            if not os.path.exists(name) or open(name).read() != text:
                sys.exit('vt_font: %s is out of date; run tools/vt_font.py' % name)
        print('vt_font: OK (%d glyphs)' % len(glyphs))
    elif args:
        sys.exit(__doc__)
    else:
        for name, text in files:
            open(name, 'w').write(text)


if __name__ == '__main__':
    main()
