#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests of vt_core: scripted streams through tb_vt_core (GHDL), checked cell by
cell against vtmodel.py and, for the named cases, against expectations written
here from doc/TERMINAL_DESIGN.md.

  test_core.py WORKDIR [--seeds N] [--only JOB]     (the bench is already compiled there)
"""
import concurrent.futures
import os
import random
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vtmodel import Model, PROT, vt_font                                     # noqa: E402

SHOWN = vt_font.glyph_list()
CHAR, ENTER, TAB, BS, CURSOR, TILDE, PF, PAD = range(8)
PC, VT = (0, 0, 0, 0), (0, 0, 1, 0)


def attr(cell):
    """(foreground, background, flags) of a cell; None = default colour"""
    names = {28: 'bold', 29: 'dim', 30: 'italic', 31: 'ul', 32: 'dul', 33: 'blink',
             34: 'rev', 35: 'conceal', 36: 'strike', 37: 'prot'}
    return (None if cell >> 26 & 1 else cell >> 10 & 255,
            None if cell >> 27 & 1 else cell >> 18 & 255,
            ' '.join(n for b, n in names.items() if cell >> b & 1))


PLAIN = (None, None, '')
FULL = ''.join('\x1b[%d;1H%d' % (r, r) for r in range(1, 26))      # row numbers

# name, stream, expectations: rows {n: text} (glyphs shown as Unicode), cur (row, col), out bytes,
# attr {(row, col): ...}, size (cols, rows), cfg, keys [(kind, code, mods...)],
# then (new cfg, more stream): the OSD is changed after the first stream and keys, ...,
# steps [bytes or key or None, ...]: what follows after that (None: clocks are counted from here);
# view: lines scrolled back; limit: clocks for the slowest byte, or (on the chip, in DDR3).
# On tb_text: reset (stream, byte, n, f): instead of the reset before the case, one n clocks after this
# byte, f = 1 with the framework's RESET; dead: the memory stops answering in the middle of the
# stream; late: first a frame with a memory that is too slow
CASES = [
    # ---- what the old terminal got wrong (section 13)
    ('hide cursor', 'a\x1b[?25lb', dict(rows={1: 'ab'}, show=0)),
    ('save and restore', 'ab\x1b7\x1b[5;5Hx\x1b8c', dict(rows={1: 'abc', 5: '    x'}, cur=(1, 4))),
    ('EL 2', 'hello\x1b[2Kx', dict(rows={1: '     x'})),
    ('CUP, row only', '\x1b[5Hx', dict(rows={5: 'x'})),
    ('tabs', 'a\tb\tc', dict(rows={1: 'a       b       c'})),
    ('256 colours', '\x1b[38;5;123mx\x1b[48;5;200my', dict(
        attr={(1, 1): (123, None, ''), (1, 2): (123, 200, '')})),
    ('more than four parameters', '\x1b[1;3;4;31;42;9mx', dict(
        attr={(1, 1): (1, 2, 'bold italic ul strike')})),
    ('IL 3', FULL + '\x1b[5;4H\x1b[3Lx', dict(rows={4: '4', 5: 'x', 7: '', 8: '5', 25: '22'})),
    ('colour survives IL and DL', '\x1b[31m\x1b[2;1Hx\x1b[L\x1b[M\x1b[3;1Hy', dict(
        attr={(2, 1): (1, None, ''), (3, 1): (1, None, '')})),
    ('IL and DL on the bottom row', FULL + '\x1b[25;1H\x1b[L', dict(rows={24: '24', 25: ''})),
    ('DL on the bottom row', FULL + '\x1b[25;1H\x1b[M', dict(rows={24: '24', 25: ''})),
    ('bottom right cell', 'top\x1b[25;80Hx', dict(rows={1: 'top', 25: ' ' * 79 + 'x'}, cur=(25, 80))),
    ('bottom right cell, one more', 'top\x1b[25;80Hxy', dict(rows={1: '', 24: ' ' * 79 + 'x', 25: 'y'})),
    ('HVP', '\x1b[3;4fx', dict(rows={3: '   x'})),
    # ---- control characters
    ('BS stops', 'ab\b\b\b\bx', dict(rows={1: 'xb'})),
    ('LF keeps the column', 'ab\ncd', dict(rows={1: 'ab', 2: '  cd'})),
    ('LNM', '\x1b[20hab\ncd', dict(rows={2: 'cd'})),
    ('VT', 'ab\x0bc', dict(rows={2: '  c'})),
    ('FF, PC', 'ab\x0cc', dict(rows={1: 'c'})),
    ('FF, VT220', 'ab\x0cc', dict(cfg=VT, rows={1: 'ab', 2: '  c'})),
    ('DEL, PC', 'abc\x7f', dict(rows={1: 'ab'}, cur=(1, 3))),
    ('DEL, VT220', 'abc\x7f', dict(cfg=VT, rows={1: 'abc'}, cur=(1, 4))),
    ('ignored controls', 'a\x00\x01\x05\x0e\x0f\x11\x13\x1c\x1fb', dict(rows={1: 'ab'})),
    ('bell', '\x07\x07', dict(bells=2)),
    ('scroll by LF', FULL + '\n', dict(rows={1: '2', 24: '25', 25: ''})),
    ('tab at the end', '\x1b[78G\t\tx', dict(rows={1: ' ' * 79 + 'x'}, cur=(1, 80))),
    # ---- parser
    ('CAN', '\x1b[3\x18Ax', dict(rows={1: 'Ax'})),
    ('SUB', '\x1b]0;t\x1aAx', dict(rows={1: 'Ax'})),
    ('control inside a sequence', '\x1b[3\r\n;5Hx', dict(rows={3: '    x'})),
    ('ESC aborts', '\x1b[3\x1b[2;2Hx', dict(rows={2: ' x'})),
    ('title', '\x1b]0;a title\x07x\x1b]2;other\x1b\\y', dict(rows={1: 'xy'})),
    ('DCS APC PM SOS', '\x1bPq#0\x07\x1b\\a\x1b_x\x1b\\b\x1b^x\x1b\\c\x1bXx\x1b\\d', dict(rows={1: 'abcd'})),
    ('endless string', '\x1bP' + 'z' * 4096 + 'ok', dict(rows={1: 'ok'})),
    ('unsupported', '\x1b[?2004h\x1b[>4;1m\x1b[<u\x1b[=1c\x1b[5$x\x1b%/G\x1b-A\x1b[1?hab', dict(
        rows={1: 'ab'}, attr={(1, 1): PLAIN})),
    ('17 parameters', '\x1b[' + ';' * 15 + '1;31mx', dict(attr={(1, 1): (None, None, 'bold')})),
    ('huge parameter', '\x1b[99999999999;99999999Hx', dict(cur=(25, 80))),
    ('8-bit controls', 'a\x9b5;5Hb\x9d0;t\x9cc\x84d', dict(cfg=VT, rows={5: '    bc', 6: '      d'})),
    ('8-bit characters, PC', '\x80\x9b\xff', dict(glyphs={(1, 1): 0x80, (1, 2): 0x9B, (1, 3): 0xFF})),
    # ---- character sets (streams are bytes, one per character)
    ('graphics in G0', '\x1b(0lqqk\x1b(Bq', dict(rows={1: '┌──┐q'})),
    ('all graphics', '\x1b(0' + ''.join(map(chr, range(0x5F, 0x7F))), dict(
        rows={1: ' ◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·'})),
    ('graphics, letters below 5F', '\x1b(0AZ[^', dict(rows={1: 'AZ[^'})),
    ('SO SI', '\x1b)0q\x0eq\x0fq', dict(rows={1: 'q─q'})),
    ('LS2 LS3', '\x1b*0\x1b+Aa\x1bnx\x1bo#\x0f#', dict(rows={1: 'a│£#'})),
    ('SS2 SS3', '\x1b*0\x1b+A\x1bNxx\x1bO##', dict(rows={1: '│x£#'})),
    ('SS2 waits for a character', '\x1b*0\x1bN\x1b[1m\r\nxx', dict(rows={2: '│x'})),
    ('UK', '\x1b(A#$', dict(rows={1: '£$'})),
    ('other sets are ASCII', '\x1b(0\x1b(Kq', dict(rows={1: 'q'})),
    ('supplemental in GL', '\x1b(<i\x1b(Bi', dict(rows={1: 'éi'})),
    ('CP437 keeps 80-FF', '\x1b(0\x1b~\xc4q', dict(rows={1: '──'})),
    ('DEC 8-bit', '\xe9\xc4\xa8\xd7\xf7\xdd\xfd\xa0\xa4', dict(cfg=VT, rows={1: 'éÄ¤ŒœŸÿ �'})),
    ('LS1R', '\x1b)0\x1b~\xf1\x1b}\xf1\x1b|\xe9', dict(cfg=VT, rows={1: '─ñé'})),
    ('8-bit SS2', '\x1b*0\x8exx', dict(cfg=VT, rows={1: '│x'})),
    ('save covers character sets', '\x1b)0\x0e\x1b7\x1b)B\x0fq\x1b8q', dict(rows={1: '─'})),
    ('restore, sets not saved', '\x1b(0\x1b8q', dict(rows={1: 'q'})),
    ('DECSTR resets the sets', '\x1b(0\x1b[!pq', dict(rows={1: 'q'})),
    ('REP of a graphic', '\x1b(0q\x1b(B\x1b[4b', dict(rows={1: '─────'})),
    # ---- UTF-8
] + [(name, '\x1b%G' + text.encode().decode('latin-1'), want) for name, text, want in [
    ('UTF-8', 'é—“€” ┌─┐ ≥ ☺', dict(rows={1: 'é—“€” ┌─┐ ≥ ☺'})),
    ('UTF-8, first and last code points', '\u00a0\u00ff\u25a0\uffff\U0010ffff', dict(rows={1: '\u00a0ÿ■��'})),
    ('UTF-8, no glyph', 'aЖb', dict(rows={1: 'a�b'})),
    ('UTF-8, wide', 'a漢b\U0001F600c한d', dict(rows={1: 'a� b� c� d'})),
    ('UTF-8, combining', 'e\u0301a\u200bb\ufeffc\u20e3d\u0e31', dict(rows={1: 'eabcd'})),
    ('UTF-8, wide at the edge', '\x1b[80G漢x', dict(rows={1: '', 2: '� x'})),
    ('UTF-8, wide in the last two', '\x1b[79G漢x', dict(rows={1: ' ' * 78 + '�', 2: 'x'})),
    ('UTF-8, C1', 'a\u009b5;5Hb\u0084c', dict(rows={5: '    b', 6: '     c'})),
    ('UTF-8 in a title', '\x1b]0;“…” \u200b 漢\x07x\x1b]2;…\u009cy', dict(rows={1: 'xy'})),
    ('UTF-8 in a sequence', '\x1b[3é;5Hx', dict(rows={3: '    x'})),
    ('UTF-8 and graphics', '\x1b(0qé\x1b(Bq', dict(rows={1: '─éq'})),
    ('UTF-8, soft reset keeps it', '\x1b[!pé', dict(rows={1: 'é'})),
    ('UTF-8, 7-bit replies', '\x1b G\x1b[5n', dict(out=b'\x1b[0n')),
    ('UTF-8, RIS ends it', 'é\x1bcé', dict(rows={1: '├⌐'})),
    ('UTF-8, ESC % @', 'é\x1b%@é', dict(rows={1: 'é├⌐'})),
    ('UTF-8, DECSCL ends it', '\x1b[62"pé', dict(rows={1: 'Ã©'})),
    ('UTF-8, speed', 'é漢\u0301Ж' * 30, dict(limit=100)),
]] + [
    ('UTF-8, broken', '\x1b%Ga\xe2\x82b\xc3\xc3\xa9c\xf0\x9f\x98\x1b[1md\xc3\r\ne', dict(
        rows={1: 'a�b�éc�d�', 2: 'e'})),
    ('UTF-8, invalid', '\x1b%Ga\xc0\x80b\xed\xa0\x80c\xf5\x80d\x80\x80e\xe0\x9f\xbff\xf4\x90\x80\x80g\xff\xfeh', dict(
        rows={1: 'a�b�c�d�e�f�g��h'})),
    ('UTF-8 on the alternate page', '\x1b%Gm\x1b[?1049h\x1b[H\xc3\xa9', dict(rows={1: 'é'})),
    ('UTF-8, OSD type ends it', '\x1b%G\xc3', dict(then=((0, 0, 1, 0), '\xe9'), rows={1: 'é'})),
    # ---- double-size lines
    ('double width', '\x1b#6' + 'x' * 41, dict(rows={1: 'x' * 40, 2: 'x'}, sizes={1: 1, 2: 0}, cur=(2, 2))),
    ('double height', '\x1b#3top\r\n\x1b#4top', dict(rows={1: 'top', 2: 'top'}, sizes={1: 2, 2: 3, 3: 0})),
    ('double width, 132 columns', '\x1b[?3h\x1b#6' + 'x' * 67, dict(rows={1: 'x' * 66, 2: 'x'}, limit=10**6)),
    ('double, right half is lost', 'a' * 80 + '\x1b#6\x1b#5', dict(rows={1: 'a' * 40}, cur=(1, 40), sizes={1: 0})),
    ('double, cursor stops at 40', '\x1b#6\x1b[70GX\x1b[99C\x1b[6n', dict(out=b'\x1b[1;40R')),
    ('double, cursor arrives from below', '\x1b#6\x1b[2;70H\x1b[A\x1b[B*', dict(rows={2: ' ' * 39 + '*'})),
    ('double, tab', '\x1b#6\x1b[5I*\t', dict(cur=(1, 40), rows={1: ' ' * 39 + '*'})),
    ('double, insert and delete', '\x1b#6' + 'abcdefghij' * 4 + '\x1b[1;1H\x1b[2@\x1b#5', dict(
        rows={1: '  ' + ('abcdefghij' * 4)[:38]})),
    ('double, insert mode', '\x1b#6' + 'abcdefghij' * 4 + '\x1b[H\x1b[4hXY\x1b#5', dict(
        rows={1: 'XY' + ('abcdefghij' * 4)[:38]})),
    ('double, scrolls along', '\x1b[3H\x1b#6x\x1b[S', dict(sizes={2: 1, 3: 0}, rows={2: 'x'})),
    ('double, IL and DL', '\x1b[3H\x1b#6x\x1b[2H\x1b[L\x1b[5H\x1b#3\x1b[M', dict(sizes={2: 0, 3: 0, 4: 1, 5: 0})),
    ('double, line passing the cursor', '\x1b[4H\x1b#6\x1b[3;60H\x1b[2S*', dict(rows={3: ' ' * 59 + '*'}, sizes={2: 1})),
    ('double, LF at the bottom', '\x1b[25H\x1b#6x\n', dict(sizes={24: 1, 25: 0})),
    ('ED makes lines single', '\x1b#6\r\n\x1b#6\r\n\x1b#6\x1b[2;2H\x1b[J', dict(sizes={1: 1, 2: 1, 3: 0})),
    ('ED from column 1', '\x1b#6\r\n\x1b#6\r\x1b[J', dict(sizes={1: 1, 2: 0})),
    ('ED 1', '\x1b#6\r\n\x1b#6\x1b[70G\x1b[1J', dict(sizes={1: 0, 2: 1})),
    ('ED 2', '\x1b#6\r\n\x1b#3\x1b[2J', dict(sizes={1: 0, 2: 0})),
    ('EL keeps the size', '\x1b#6abc\x1b[2K', dict(sizes={1: 1}, rows={1: ''})),
    ('DECSED keeps the size', '\x1b#6\x1b[?2J', dict(sizes={1: 1})),
    ('DECALN makes lines single', '\x1b#6\x1b#8', dict(sizes={1: 0}, rows={1: 'E' * 80})),
    ('line sizes, each page its own', '\x1b#6\x1b[?47h\x1b#3\x1b[?47l', dict(sizes={1: 1})),
    ('double, saved cursor', '\x1b[70G\x1b7\x1b[2H\x1b#6\x1b[H\x1b#6\x1b8\x1b#5*', dict(cur=(1, 41))),
    ('double, UTF-8 wide at the edge', '\x1b%G\x1b#6\x1b[40G\xe6\xbc\xa2', dict(rows={1: '', 2: '\ufffd'})),
    # ---- cursor
    ('CUU CUD CUF CUB', '\x1b[10;10H\x1b[3A\x1b[2C\x1b[B\x1b[4Dx', dict(rows={8: '       x'})),
    ('CUU stops at the margin', '\x1b[5;10r\x1b[7;1H\x1b[20Ax\x1b[20By', dict(rows={5: 'x', 10: ' y'})),
    ('CUU above the margin', '\x1b[5;10r\x1b[3;1H\x1b[20Ax', dict(rows={1: 'x'})),
    ('CNL CPL', '\x1b[5;5H\x1b[2Ex\x1b[3Fy', dict(rows={7: 'x', 4: 'y'})),
    ('CHA HPA VPA HPR VPR', '\x1b[5Ga\x1b[9`b\x1b[3dc\x1b[2ad\x1b[2ee', dict(
        rows={1: '    a   b', 3: '         c  d', 5: ' ' * 13 + 'e'})),
    ('IND NEL RI', '\x1b[3;3Ha\x1bDb\x1bEc\x1bMd', dict(rows={3: '  a', 4: ' d b', 5: 'c'})),
    ('RI scrolls', FULL + '\x1b[H\x1bMx', dict(rows={1: 'x', 2: '1', 25: '24'})),
    ('region', FULL + '\x1b[3;5r\x1b[5;1H\n\x1b[3;9H\x1bM', dict(rows={2: '2', 3: '', 4: '4', 5: '5', 6: '6'})),
    ('LF below the region', FULL + '\x1b[3;5r\x1b[25;1H\n', dict(rows={1: '1', 3: '3', 25: '25'}, cur=(25, 1))),
    ('bad region', '\x1b[5;5H\x1b[9;3r', dict(cur=(5, 5))),
    ('SU SD', FULL + '\x1b[2S\x1b[T', dict(rows={1: '', 2: '3', 24: '25', 25: ''})),
    ('SU 99', FULL + '\x1b[99S', dict(rows={1: '', 25: ''})),
    ('origin', '\x1b[5;10r\x1b[?6h\x1b[2;3Hx\x1b[99;1Hy\x1b[6n', dict(
        rows={6: '  x', 10: 'y'}, out=b'\x1b[6;2R')),
    ('HTS TBC', '\x1b[3g\x1b[5G\x1bH\r\tx\r\x1b[5G\x1b[g\r\ty', dict(rows={1: '    x' + ' ' * 74 + 'y'})),
    ('CHT CBT', '\x1b[3Ix\x1b[2Zy', dict(rows={1: ' ' * 16 + 'y' + ' ' * 7 + 'x'})),
    ('wrap', 'x' * 80 + 'y', dict(rows={1: 'x' * 80, 2: 'y'})),
    ('wrap is cancelled', 'x' * 80 + '\x1b[Dy', dict(rows={1: 'x' * 78 + 'yx', 2: ''})),
    ('no autowrap', '\x1b[?7l' + 'x' * 80 + 'yz', dict(rows={1: 'x' * 79 + 'z', 2: ''})),
    ('restore, nothing saved', '\x1b[4;4H\x1b[31m\x1b8x', dict(rows={1: 'x'}, attr={(1, 1): PLAIN})),
    ('save covers origin mode', '\x1b[5;9r\x1b[?6h\x1b7\x1b[?6l\x1b8\x1b[2;2Hx', dict(rows={6: ' x'})),
    ('save covers attributes and wrap', '\x1b[31m' + 'x' * 80 + '\x1b7\x1b[m\x1b[9;9H\x1b8y', dict(
        rows={2: 'y'}, attr={(2, 1): (1, None, '')})),
    ('CSI s u', '\x1b[3;3H\x1b[s\x1b[H\x1b[ux', dict(rows={3: '  x'})),
    ('cursor shapes', '\x1b[4 q', dict(shape=0, blink=0)),
    ('cursor block', '\x1b[1 q', dict(shape=1, blink=1)),
    ('cursor bar', '\x1b[6 q', dict(shape=2, blink=0)),
    # ---- editing
    ('ED 0', FULL + '\x1b[3;2H\x1b[J', dict(rows={2: '2', 3: '3', 4: ''})),
    ('ED 1', FULL + '\x1b[13;1H\x1b[1J', dict(rows={12: '', 13: ' 3', 14: '14'})),
    ('ED 2, PC', 'abc\x1b[2J', dict(rows={1: ''}, cur=(1, 1))),
    ('ED 2, VT220', 'abc\x1b[2J', dict(cfg=VT, rows={1: ''}, cur=(1, 4))),
    ('ED 3', 'abc\x1b[3J', dict(rows={1: 'abc'})),
    ('EL', 'abcdef\x1b[3G\x1b[K\nabcdef\x1b[5G\x1b[1K', dict(rows={1: 'ab', 2: '     def'[:0] + ' ' * 5 + 'def'[0:3]})),
    ('erase colour', '\x1b[1;4;31;44m\x1b[K', dict(attr={(1, 1): (None, 4, ''), (1, 80): (None, 4, '')})),
    ('ECH', 'abcdef\x1b[2G\x1b[3X', dict(rows={1: 'a   ef'}, cur=(1, 2))),
    ('ICH DCH', 'abcdef\x1b[2G\x1b[2@xy\x1b[5G\x1b[2P', dict(rows={1: 'axybef'[:4] + 'ef'})),
    ('ICH 99', 'abcdef\x1b[3G\x1b[99@', dict(rows={1: 'ab'})),
    ('DCH 99', 'abcdef\x1b[3G\x1b[99P', dict(rows={1: 'ab'})),
    ('insert mode', 'abc\x1b[2G\x1b[4hxy\x1b[4lz', dict(rows={1: 'axyzc'})),
    ('REP', 'ab\x1b[5bc', dict(rows={1: 'abbbbbbc'})),
    ('REP wraps', '-\x1b[99b', dict(rows={1: '-' * 80, 2: '-' * 20})),
    ('protected', 'a\x1b[1"qb\x1b[0"qc\x1b[?2K', dict(rows={1: ' b'}, attr={(1, 2): (None, None, 'prot')})),
    ('protected, EL', 'a\x1b[1"qb\x1b[2K', dict(rows={1: ''})),
    ('DECSED', '\x1b[1"qa\x1b[2"q\n\x1b[?2J', dict(rows={1: 'a'})),
    ('DECALN', '\x1b[3;5r\x1b#8', dict(rows={1: 'E' * 80, 25: 'E' * 80}, cur=(1, 1))),
    # ---- attributes
    ('SGR flags', '\x1b[1;2;3;4;5;7;8;9mx\x1b[22;23;24;25;27;28;29my\x1b[21mz\x1b[mw', dict(attr={
        (1, 1): (None, None, 'bold dim italic ul blink rev conceal strike'),
        (1, 2): PLAIN, (1, 3): (None, None, 'dul'), (1, 4): PLAIN})),
    ('SGR colours', '\x1b[97;107mx\x1b[39;49my', dict(attr={(1, 1): (15, 15, ''), (1, 2): PLAIN})),
    ('SGR rgb', '\x1b[38;2;255;0;0;48;2;0;0;95;1mx', dict(attr={(1, 1): (196, 17, 'bold')})),
    ('SGR rgb, nearest levels', ''.join('\x1b[38;2;%d;0;0mx' % v for v in
                                        (47, 48, 114, 115, 154, 155, 194, 195, 234, 235)), dict(
        attr={(1, i + 1): (16 + 36 * n, None, '') for i, n in enumerate((0, 1, 1, 2, 2, 3, 3, 4, 4, 5))})),
    ('SGR colons', '\x1b[38:5:9mx\x1b[38:2:255:0:0my\x1b[38:2::0:255:0;4mz', dict(attr={
        (1, 1): (9, None, ''), (1, 2): (196, None, ''), (1, 3): (46, None, 'ul')})),
    ('SGR underline styles', '\x1b[4:3mx\x1b[4:2my\x1b[4:0mz', dict(attr={
        (1, 1): (None, None, 'ul'), (1, 2): (None, None, 'dul'), (1, 3): PLAIN})),
    ('SGR 58', '\x1b[58;5;1;58:2::1:2:3;59;3mx', dict(attr={(1, 1): (None, None, 'italic')})),
    ('colon elsewhere', '\x1b[5:5Hx', dict(rows={1: 'x'})),
    # ---- modes and sizes
    ('alternate page', 'main\x1b[?1049h\x1b[Halt\x1b[?1049l!', dict(rows={1: 'main!'})),
    ('alternate page, shown', 'main\x1b[?1049h\x1b[Halt', dict(rows={1: 'alt'})),
    ('1047 clears on leaving', 'm\x1b[?1047ha\x1b[?1047l\x1b[?47h', dict(rows={1: ''})),
    ('47 keeps', 'm\x1b[?47ha\x1b[?47l\x1b[?47h', dict(rows={1: ' a'})),
    ('several modes', '\x1b[?25;5;12h\x1b[?25;12l', dict(show=0, blink=0, rev=1)),
    ('DECCOLM', 'ab\x1b[5;9r\x1b[?3hx', dict(size=(132, 25), rows={1: 'x'})),
    ('DECCOLM locked', 'ab\x1b[?40l\x1b[?3hx', dict(size=(80, 25), rows={1: 'abx'})),
    ('132 columns wrap', '\x1b[?3h' + 'x' * 133, dict(rows={1: 'x' * 132, 2: 'x'})),
    ('tabs after DECCOLM', '\x1b[?3h' + '\t' * 15 + 'x', dict(rows={1: ' ' * 120 + 'x'})),
    ('24 rows', '\x1b[24t\x1b[99;1Hx\x1b[18t', dict(size=(80, 24), rows={24: 'x'}, out=b'\x1b[8;24;80t')),
    ('27 x 132', '\x1b[8;27;132t\x1b[99;999Hx', dict(size=(132, 27), cur=(27, 132))),
    ('size, zero keeps', '\x1b[27t\x1b[8;0;132t', dict(size=(132, 27))),
    ('unsupported size', 'ab\x1b[8;50;80t\x1b[26t', dict(size=(80, 25), rows={1: 'ab'})),
    ('speed: 27 x 132, scroll', '\n' * 40, dict(cfg=(1, 2, 0, 0), limit=300)),
    ('speed: 27 x 132, insert', '\n' * 40 + '\x1b[H\x1b[4h' + 'x' * 140, dict(cfg=(1, 2, 0, 0), limit=600)),
    ('speed: 27 x 132, insert in the same row', '\x1b[H\x1b[4hx', dict(
        cfg=(1, 2, 0, 0), steps=[None, 'x' * 131, '\x1b[H\x1b[2@\x1b[3P'], limit=300)),
    ('speed: 27 x 132, all', '\x1b[?2J\x1b[2J\x1b[99S\x1b[99T', dict(cfg=(1, 2, 0, 0), limit=16000)),
    ('OSD size', '', dict(cfg=(1, 2, 0, 0), size=(132, 27))),
    # ---- the OSD changes while the machine runs
    ('OSD, wider', 'ab\x1b[31m\x1b[5;9r', dict(then=((1, 0, 0, 0), 'x\x1b[18t'), size=(132, 25),
        rows={1: 'x'}, attr={(1, 1): (1, None, '')}, out=b'\x1b[8;25;132t')),
    ('OSD, 24 rows', FULL, dict(then=((0, 1, 0, 0), '\x1b[99;99Hx'), size=(80, 24), cur=(24, 80), rows={1: ''})),
    ('OSD, 27 rows', FULL, dict(then=((0, 2, 0, 0), '\x1b[99Hx'), size=(80, 27), rows={25: '', 27: 'x'})),
    ('OSD, back to 80', 'ab', dict(cfg=(1, 2, 0, 0), then=(PC, 'c'), size=(80, 25), rows={1: 'c'})),
    ('OSD, size locked for the host', 'ab\x1b[?40l', dict(then=((1, 0, 0, 0), 'c\x1b[?3l'), size=(132, 25),
        rows={1: 'c'})),
    ('OSD, over the host', '\x1b[?3h\x1b[27tab', dict(then=((0, 1, 0, 0), 'c'), size=(80, 24), rows={1: 'c'})),
    ('OSD, type keeps the screen', 'ab', dict(then=((0, 0, 1, 0), '\x0cc'), rows={1: 'ab', 2: '  c'})),
    ('OSD, type back', 'ab', dict(cfg=VT, then=(PC, '\x0cc'), rows={1: 'c'})),
    ('OSD, Backspace Key keeps the screen', 'ab', dict(then=((0, 0, 0, 1), 'c'), rows={1: 'abc'})),
    ('OSD, then RIS', '\x1b[27tab', dict(then=((1, 1, 0, 0), 'c\x1b[8;25;80td\x1bce'), size=(132, 24),
        rows={1: 'e'})),
    # ---- titles (16.2)
    ('title, BEL', 'a\x1b]2;Hello, world\x07b', dict(rows={1: 'ab'}, title='Hello, world')),
    ('title, ST', '\x1b]0;Hello\x1b\\b', dict(rows={1: 'b'}, title='Hello')),
    ('title, no number', '\x1b];Hello\x07', dict(title='Hello')),
    ('title of the Dazzler', '\x1b]2;own\x07\x1b]1976;Life\x07', dict(title='own', dazzler='Life')),
    ('names', '', dict(title='Z-80 Terminal', dazzler='Dazzler')),
    ('titles replaced', '\x1b]2;a long one\x07\x1b]1976;x\x07\x1b]2;b\x07\x1b]1976;yy\x07\x1b]2;cc\x07', dict(
        title='cc', dazzler='yy')),
    ('empty title', '\x1b]2;x\x07\x1b]1976;x\x07\x1b]2;\x07\x1b]1976;\x1b\\', dict(
        title='Z-80 Terminal', dazzler='Dazzler')),
    ('title too long', '\x1b]2;' + 'abcdefghij' * 7 + '\x07x', dict(title='abcdefghij' * 6, rows={1: 'x'})),
    ('other OSC numbers', '\x1b]2;t\x07\x1b]1;a\x07\x1b]4;1;b\x07\x1b]22;c\x07\x1b]19760;d\x07\x1b]2x;e\x07'
     '\x1b]99999999999;f\x07\x1bP2;g\x1b\\\x1b]2\x07', dict(title='t', dazzler='Dazzler')),
    ('title abandoned', '\x1b]2;t\x07\x1b]2;no\x18\x1b]2;no\x1a\x1b]2;no\x1b[m\x1b]2;no\x1b\r\\x\x1b]2;' + 'z' * 4200 + '\x07', dict(
        title='t')),
    ('controls in a title', '\x1b]2;a\r\n\tb\x7fc\x07x', dict(title='abc', rows={1: 'x'})),
    ('title, PC characters', '\x1b(0\x1b]2;q\x9c\xc4\x07', dict(title='q£─')),
    ('title, VT220 characters', '\x1b(0\x1b]2;q\xe9\x9cq', dict(cfg=VT, title='qé', rows={1: '─'})),
    ('title, UTF-8', '\x1b%G\x1b]2;' + '“é” 漢e\u0301Ж'.encode().decode('latin-1') + '\xff!\x07x', dict(
        title='“é” � e��!', rows={1: 'x'})),
    ('title, UTF-8 ST', '\x1b%G\x1b]2;abc\xc2\x9cx', dict(title='abc', rows={1: 'x'})),
    ('RIS resets titles', '\x1b]2;x\x07\x1b]1976;y\x07\x1bc', dict(title='Z-80 Terminal', dazzler='Dazzler')),
    ('DECSTR keeps titles', '\x1b]2;x\x07\x1b[!p\x1b[2J', dict(title='x')),
    # ---- the title line takes a row from 27 (16.1)
    ('title line, 27 rows', '\x1b[99Hx\x1b[18t', dict(cfg=(0, 2, 0, 0, 1), size=(80, 26), rows={26: 'x'},
        out=b'\x1b[8;26;80t')),
    ('title line, host sizes', 'a\x1b[27t\x1b[18t\x1b[24t\x1b[18t\x1b[26t\x1b[18t\x1b[8;27;132t\x1b[18t', dict(
        cfg=(0, 0, 0, 0, 1), size=(132, 26), out=b'\x1b[8;26;80t\x1b[8;24;80t\x1b[8;26;80t\x1b[8;26;132t')),
    ('title line on, 25 rows', FULL, dict(then=((0, 0, 0, 0, 1), ''), size=(80, 25), rows={1: '1', 25: '25'})),
    ('title line off, 24 rows', '\x1b[24tab', dict(cfg=(0, 0, 0, 0, 1), then=(PC, 'c'), size=(80, 24), rows={1: 'abc'})),
    ('title line on, 27 rows', '\x1b[8;27;132tab', dict(then=((0, 0, 0, 0, 1), 'c'), size=(132, 26), rows={1: 'c'})),
    ('title line off, 26 rows', 'ab', dict(cfg=(0, 2, 0, 0, 1), then=((0, 2, 0, 0), 'c'), size=(80, 27), rows={1: 'c'})),
    # ---- resets
    ('DECSTR', '\x1b[?3h\x1b[3;3Hx\x1b[1m\x1b[?7;25l\x1b[4h\x1b[!py', dict(
        size=(132, 25), rows={3: '  xy'}, show=1, attr={(3, 4): PLAIN})),
    ('RIS', '\x1b[?3h\x1b[62"pabc\x1bcab\x0cx', dict(size=(80, 25), rows={1: 'x'})),
    ('DECSCL', 'a\x1b[62;1"pb\x0cc', dict(rows={1: 'ab', 2: '  c'})),
    ('VT100 level', '\x1b[61"p\xe1\x9bx', dict(rows={2: '', 1: 'a'})),
    # ---- replies
    ('DA', '\x1b[c\x1bZ\x1b[0c', dict(out=b'\x1b[?62;1;6;22c' * 3)),
    ('DA 2', '\x1b[>c', dict(out=b'\x1b[>1;10;0c')),
    ('DSR', '\x1b[5n\x1b[?15n\x1b[?25n', dict(out=b'\x1b[0n\x1b[?13n\x1b[?21n')),
    ('CPR', '\x1b[?3h\x1b[999;999H\x1b[6n\x1b[?6n', dict(out=b'\x1b[25;132R\x1b[?25;132R')),
    ('8-bit replies', '\x1b G\x1b[5n\x1b F\x1b[5n', dict(out=b'\x9b0n\x1b[0n')),
    # ---- speed (section 4), in clocks of 20 ns
    ('speed: characters', 'x' * 79 + '\r' + 'y' * 79, dict(limit=8)),
    ('speed: scroll', '\x1b[8;27;132t\x1b[27H', dict()),
    ('speed: scroll 80', '\n' * 40, dict(limit=(200, 200))),
    ('speed: insert mode', '\x1b[4h' + 'x' * 100, dict(limit=(200, 480))),
    ('speed: clear', '\x1b[2J', dict(limit=(5000, 5000))),
    ('speed: DECSED', '\x1b[?2J', dict(limit=(5000, 11000))),
    ('buffer full', '\x1b[c' * 5, dict(out=b'\x1b[?62;1;6;22c' * 4)),
]

K = [
    ('letters', '', [(CHAR, 'a'), (CHAR, 3)], b'a\x03'),
    ('Alt', '', [(CHAR, 'x', 'a'), (ENTER, 0, 'a'), (BS, 0, 'a')], b'\x1bx\x1b\r\x1b\x08'),
    ('Enter, Tab', '', [(ENTER, 0), (TAB, 0), (TAB, 0, 's')], b'\r\t\x1b[Z'),
    ('Enter with LNM', '\x1b[20h', [(ENTER, 0)], b'\r\n'),
    ('Backspace', '', [(BS, 0)], b'\x08'),
    ('Backspace, DECBKM', '\x1b[?67l', [(BS, 0)], b'\x7f'),
    ('Backspace, set again', '\x1b[?67l\x1b[?67h', [(BS, 0)], b'\x08'),
    ('cursor', '', [(CURSOR, 'A'), (CURSOR, 'H')], b'\x1b[A\x1b[H'),
    ('cursor, DECCKM', '\x1b[?1h', [(CURSOR, 'A'), (CURSOR, 'F')], b'\x1bOA\x1bOF'),
    ('cursor, modified', '\x1b[?1h', [(CURSOR, 'C', 'c'), (CURSOR, 'D', 'sac')], b'\x1b[1;5C\x1b[1;8D'),
    ('editing keys', '', [(TILDE, 2), (TILDE, 5), (TILDE, 24), (TILDE, 5, 'c'), (TILDE, 3, 's')],
     b'\x1b[2~\x1b[5~\x1b[24~\x1b[5;5~\x1b[3;2~'),
    ('scrollback keys are not sent', '', [(TILDE, 5, 's'), (TILDE, 6, 's'), (CURSOR, 'A', 's'), (CURSOR, 'B', 's'),
                                          (PAD, '9', 's'), (PAD, '2', 's'), (CURSOR, 'C', 's')], b'\x1b[1;2C'),
    ('other modifiers are', '', [(TILDE, 5, 'sa'), (CURSOR, 'A', 'sc')], b'\x1b[5;4~\x1b[1;6A'),
    ('F1-F4', '', [(PF, 'P'), (PF, 'S', 'a')], b'\x1bOP\x1b[1;3S'),
    ('keypad, Num Lock', '', [(PAD, '7', 'n'), (PAD, '.', 'n'), (PAD, 13, 'n')], b'7.\r'),
    ('keypad, no Num Lock', '', [(PAD, c) for c in '0123456789.+'],
     b'\x1b[2~\x1b[F\x1b[B\x1b[6~\x1b[D\x1b[C\x1b[H\x1b[A\x1b[5~\x7f+'),
    ('keypad, application', '\x1b=', [(PAD, c, 'n') for c in '09.+-*/\r'],
     b'\x1bOp\x1bOy\x1bOn\x1bOk\x1bOm\x1bOj\x1bOo\x1bOM'),
    ('keypad, back to numbers', '\x1b=\x1b>', [(PAD, '0', 'n')], b'0'),
    ('8-bit keys', '\x1b[?1h\x1b G', [(CURSOR, 'A'), (TILDE, 5)], b'\x8fA\x9b5~'),
    ('repeat', '', [(CHAR, 'a'), (CHAR, 'a', 'r')], b'aa'),
    ('no repeat', '\x1b[?8l', [(CHAR, 'a'), (CHAR, 'a', 'r')], b'a'),
]
for name, stream, keys, out in K:
    CASES.append(('key: ' + name, stream, dict(keys=keys, out=out, model=False)))
CASES.append(('key: Backspace from the OSD', '', dict(
    cfg=(0, 0, 0, 1), keys=[(BS, 0), (CHAR, 127)], out=b'\x7f\x7f', model=False)))

# ---- scrollback (17)
PGUP, PGDN, UP, DOWN = (TILDE, 5, 's'), (TILDE, 6, 's'), (CURSOR, 'A', 's'), (CURSOR, 'B', 's')
OLDEST, LIVE = (TILDE, 5, 'cs'), (TILDE, 6, 'cs')
LINES = lambda a, b: ''.join('\r\n%d' % i for i in range(a, b))
SB = [
    ('nothing there', 'ab', dict(steps=[PGUP, UP], view=0, show=1, rows={1: 'ab'})),
    ('a line', '1' + LINES(2, 31), dict(steps=[UP], view=1, show=0, rows={1: '5', 2: '6', 25: '29'})),
    ('half screens', '1' + LINES(2, 101), dict(steps=[PGUP, PGUP, DOWN], view=23, rows={1: '53', 25: '77'})),
    ('to the oldest line', '1' + LINES(2, 31), dict(steps=[PGUP], view=5, rows={1: '1', 25: '25'})),
    ('to the oldest at once', '1' + LINES(2, 40), dict(steps=[UP, OLDEST, OLDEST, DOWN], view=13, out=b'', rows={1: '2'})),
    ('to the live screen at once', '1' + LINES(2, 40), dict(steps=[OLDEST, LIVE, LIVE], view=0, out=b'', show=1, rows={25: '39'})),
    ('and back', '1' + LINES(2, 201), dict(steps=[PGUP] * 6 + [PGDN] * 6, view=0, show=1, rows={1: '176', 25: '200'})),
    ('output does not move the view', '1' + LINES(2, 61), dict(
        steps=[PGUP, LINES(61, 81)], view=32, rows={1: '24', 25: '48'})),
    ('a key ends it', '1' + LINES(2, 61), dict(steps=[PGUP, (CHAR, 'q')], view=0, show=1, out=b'q', rows={1: '36'})),
    ('output on the live screen', '1' + LINES(2, 41), dict(steps=[UP, '\x1b[1;1HXYZ'], view=1, rows={1: '15', 2: 'XYZ'})),
    ('CSI 3 J', '1' + LINES(2, 61), dict(steps=[PGUP, '\x1b[3J', PGUP, LINES(61, 64), PGUP], view=3, rows={1: '36'})),
    ('CSI 2 J and FF keep it', '1' + LINES(2, 31), dict(steps=['\x1b[2J\x0c', PGUP], view=5, rows={1: '1', 6: ''})),
    ('RIS', '1' + LINES(2, 61), dict(steps=['\x1bc', PGUP], view=0, rows={1: ''})),
    ('SU', FULL, dict(steps=['\x1b[3S', PGUP], view=3, rows={1: '1', 4: '4', 25: '25'})),
    ('DL and SD do not count', FULL, dict(steps=['\x1b[H\x1b[3M\x1b[2T\x1b[L', PGUP], view=0)),
    ('region from the top', FULL + '\x1b[1;20r\x1b[20H', dict(steps=['\n\n', PGUP], view=2, rows={1: '1', 2: '2', 3: '3'})),
    ('region further down', FULL + '\x1b[2;20r\x1b[20H', dict(steps=['\n\n', PGUP], view=0)),
    ('colours and sizes', '\x1b[1;31;44mred\x1b[m\r\n\x1b#6wide\r\n\x1b#3top\r\n\x1b#4top' + LINES(5, 40), dict(
        steps=[PGUP, UP, UP, UP], view=14, rows={1: '\x72ed', 2: 'wide'}, sizes={1: 0, 2: 1, 3: 2, 4: 3, 5: 0},
        attr={(1, 1): (1, 4, 'bold')})),
    ('a row used again is single-size', '\x1b#6wide' + LINES(2, 200), dict(sizes={r: 0 for r in range(1, 26)})),
]
SB_CHIP = [                                                 # the monitor's 48 lines
    ('48 lines', '1' + LINES(2, 201), dict(steps=[PGUP] * 6, view=48, rows={1: '128', 25: '152'})),
    ('oldest of 48', '1' + LINES(2, 201), dict(steps=[OLDEST], view=48, rows={1: '128', 25: '152'})),
    ('until the line is the oldest', '1' + LINES(2, 61), dict(steps=[PGUP, LINES(61, 121)], view=48, rows={1: '48'})),
] + [('title, %d lines back' % n, '1' + LINES(2, 101), dict(steps=[PGUP] * (n // 12) + [UP] * (n % 12), view=n)) for n in (9, 10, 48)]
WIDE = '\x1b[?3h'
SB_WIDE = [
    ('458 lines', '1' + LINES(2, 601), dict(steps=[OLDEST], view=458, rows={1: '118', 25: '142'})),
    ('458 lines of 132', WIDE + '1' + LINES(2, 601), dict(steps=[OLDEST], view=458, rows={1: '118', 25: '142'})),
    ('458 lines, twice round', '1' + LINES(2, 1601), dict(steps=[OLDEST, DOWN], view=457, rows={1: '1119', 25: '1143'})),
    ('458 lines of 132, twice round', WIDE + '1' + LINES(2, 1601), dict(steps=[PGUP] * 40, view=458, rows={1: '1118'})),
    ('458 lines, until it is the oldest', '1' + LINES(2, 61), dict(steps=[PGUP, LINES(61, 561)], view=458, rows={1: '78'})),
    ('458 lines, the oldest goes', '1' + LINES(2, 601), dict(
        steps=[OLDEST, LINES(601, 604)], view=458, rows={1: '121', 25: '145'})),
    ('458 lines, from page to page', '1' + LINES(2, 601), dict(steps=[PGUP] * 20, view=240, rows={1: '336', 25: '360'})),
    ('458 lines, CSI 3 J', WIDE + '1' + LINES(2, 601), dict(steps=['\x1b[3J', OLDEST], view=0, rows={1: '576'})),
    ('458 lines, CSI 3 J while looking', '1' + LINES(2, 601), dict(
        steps=[OLDEST, '\x1b[3J', LINES(601, 604), OLDEST], view=3, rows={1: '576'})),
    ('458 lines of colors', ''.join('\x1b[%d;%dm%d\x1b[m%s\r\n' % (30 + i % 8, 40 + i % 7, i, '\x1b#6' if i % 9 == 0 else '')
                                    for i in range(520)), dict(steps=[OLDEST, DOWN], view=457)),
    ('the oldest, alternate page', '1' + LINES(2, 61) + '\x1b[?1049h', dict(steps=[OLDEST], view=0, out=b'')),
] + [('title, %d lines back' % n, '1' + LINES(2, 600), dict(
    steps=[PGUP] * (n // 12) + [UP] * (n % 12), view=n)) for n in (9, 10, 99, 100, 109, 110, 200)] + [
    ('alternate page', '1' + LINES(2, 61) + '\x1b[?1049h', dict(steps=[LINES(1, 40), PGUP], view=0)),
    ('alternate page leaves it alone', '1' + LINES(2, 61), dict(
        steps=[PGUP, '\x1b[?1049h' + LINES(1, 40) + '\x1b[?1049l', PGUP], view=12, rows={1: '24'})),
    ('a new size clears it', '1' + LINES(2, 61), dict(then=((0, 1, 0, 0), ''), steps=[PGUP], view=0)),
    ('a new size clears it, oldest', '1' + LINES(2, 601), dict(
        then=((1, 0, 0, 0), '1' + LINES(2, 31)), steps=[OLDEST], view=5, rows={1: '1', 25: '25'})),
    ('a new width clears it, while looking', '1' + LINES(2, 601), dict(
        steps=[OLDEST, WIDE + '1' + LINES(2, 31), OLDEST], view=5, rows={1: '1', 25: '25'})),
    ('27 rows', '1' + LINES(2, 601), dict(cfg=(0, 2, 0, 0), steps=[PGUP] * 40, view=458, rows={1: '116', 27: '142'})),
    ('24 rows of 132', '1' + LINES(2, 601), dict(cfg=(1, 1, 0, 0), steps=[OLDEST], view=458, rows={1: '119', 24: '142'})),
]
SCROLLBACK, LONG = ([('scrollback: ' + n, s, w) for n, s, w in x] for x in (SB, SB_WIDE))
CASES += SCROLLBACK + LONG

SSP_CASES = [c for c in CASES if c not in LONG and not {'size', 'cfg', 'then', 'title', 'dazzler'} & set(c[2])
             and '\x1b[?3h' not in c[1] and not set('\x0e\x0f') & set(c[1])
             and not any('\x1b' + e in c[1] for e in '()*+NO%n') and 'page' not in c[0] and '47' not in c[0]
             or c in SCROLLBACK] + [('scrollback: ' + n, s, w) for n, s, w in SB_CHIP]
SSP_CASES += [
    ('fixed size', 'ab\x1b[?3h\x1b[27t\x1b[8;24;132tc', dict(size=(80, 25), rows={1: 'abc'})),
    ('one page', 'ab\x1b[?1049hc\x1b[?1049ld', dict(rows={1: 'abcd'})),
    ('double width', '\x1b#6' + 'x' * 41, dict(rows={1: 'x' * 40, 2: 'x'}, sizes={1: 1})),
    ('no character sets', '\x1b)0\x0eq\x1b(0q\x1b%G\xc4\x1bNq', dict(rows={1: 'qq─q'})),
    ('title', '\x1b]2;Monitor \xc4\x07', dict(title='Monitor ─')),
    ('title, own only', '\x1b]1976;x\x07', dict(title='SSP Monitor')),
    ('title line, 25 rows', 'ab', dict(cfg=(0, 2, 0, 0, 1), size=(80, 25), rows={1: 'ab'})),
    ('OSD size ignored', 'ab', dict(cfg=(1, 2, 0, 0), size=(80, 25), rows={1: 'ab'})),
]


# ---- random streams --------------------------------------------------------------

def random_stream(rng, n):
    out = []
    finals = '@ABCDEFGHIJKLMPSTXZ`abdefghlmnrsu'
    for _ in range(n):
        k = rng.random()
        num = lambda: rng.choice(['', '0', '1', '2', '3', '5', '9', str(rng.randrange(30)),
                                  str(rng.randrange(140)), str(rng.randrange(300)), '99999'])
        if k < .12:
            pool = 'aé€—漢\u0301한\U0001F600Ж\u200b┼\xa0\x85\u25a0☺\u0378\uffff\U000E0100\U00012345'
            text = bytearray(''.join(rng.choice(pool) for _ in range(rng.randrange(1, 30))).encode())
            if rng.random() < .4:
                text[rng.randrange(len(text))] = rng.randrange(128, 256)
            out.append(bytes(text))
        elif k < .35:
            out.append(bytes(rng.randrange(32, 256) for _ in range(rng.randrange(1, 90))))
        elif k < .5:
            out.append(bytes([rng.choice([14, 15, rng.randrange(0, 32)])]))
        elif k < .72:
            out.append(('\x1b[' + ';'.join(num() for _ in range(rng.randrange(4)))
                        + rng.choice(finals)).encode())
        elif k < .80:
            ps = [rng.choice(['0', '1', '2', '3', '4', '5', '7', '8', '9', '21', '22', '24', '27', '31',
                              '42', '95', '103', '39', '49', '38;5;%d' % rng.randrange(260),
                              '48;2;%d;%d;%d' % tuple(rng.randrange(256) for _ in range(3)),
                              '38:5:%d' % rng.randrange(256), '48:2::%d:0:%d' % (rng.randrange(256), 99),
                              '4:%d' % rng.randrange(6), '58;5;3', '38', '48;5', '38;2;1'])
                  for _ in range(rng.randrange(8))]
            out.append(('\x1b[' + ';'.join(ps) + 'm').encode())
        elif k < .88:
            ms = [rng.choice(['1', '5', '6', '7', '12', '25', '40', '47', '66', '1047', '1048', '1049', '3', '99'])
                  for _ in range(rng.randrange(1, 3))]
            out.append(('\x1b[?' + ';'.join(ms) + rng.choice('hl')).encode())
        elif k < .91:
            out.append(('\x1b[' + rng.choice(['1"q', '0"q', '!p', '62;1"p', '62"p', '61"p', '3 q', '?J', '?1K',
                                             '?2J', '24t', '25t', '26t', '27t', '8;24;132t', '8;;80t', '18t', '>c'])).encode())
        elif k < .96:
            out.append(b'\x1b' + rng.choice([b'D', b'E', b'M', b'H', b'7', b'8', b'c', b'Z', b'#8', b'#3', b'#4', b'#5', b'#6', b'#6', b' F', b' G',
                                             b'=', b'>', b'(0', b')0', b'*0', b'+A', b'(<', b'(B', b'N', b'O', b'n', b'o', b'~', b'}', b'|',
                                             b'%G', b'%G', b'%G', b'%@', b']0;abc\x07', b'P1$q\x1b\\', b']2;', b']1976;', b']1976;Dz', b'\\', b']0;\x07']))
        else:       # truncated and mangled sequences
            s = bytearray(('\x1b[' + num() + ';' + num() + rng.choice(finals)).encode())
            s[rng.randrange(len(s))] = rng.randrange(256)
            out.append(bytes(s[:rng.randrange(1, len(s) + 1)]))
    return b''.join(out)


def random_steps(rng):
    """lines, keys that move the view, a few control sequences"""
    out = []
    for _ in range(rng.randrange(8, 40)):
        k = rng.random()
        if k < .45:
            out.append(b''.join(b'\x1b[%dm%d %s\r\n' % (rng.randrange(30, 48), rng.randrange(10**6), b'x' * rng.randrange(90))
                                for _ in range(rng.choice([30, 30, 30, 200]) * rng.randrange(1, 100) // 100 + 1)))
        elif k < .85:
            out.append(rng.choice([PGUP, PGUP, PGUP, UP, PGDN, DOWN, DOWN, OLDEST, OLDEST, LIVE]))
        elif k < .95:
            out.append(rng.choice([b'\x1b[5S', b'\x1b[2;9r', b'\x1b[1;20r\x1b[20H', b'\x1b[r\x1b[25H', b'\x1b#6wide\r\n', b'\x1b[2J',
                                   b'\x1b[H\x1b[2M', b'\x1b[4T', b'\x1bM', b'\x1b[?47h', b'\x1b[?47l', b'\x1b[?47l', b'\x1b[99S',
                                   b'\x1b[3J']))
        else:
            out.append((CHAR, rng.randrange(97, 123)))
    return out


def edit_stream(rng, n):
    """operations that read cells, and others in between that change what they will read"""
    out = []
    for _ in range(n):
        k = rng.randrange(16)
        if k < 4:
            out.append(b'\x1b[%d;%dH' % (rng.randrange(1, 28), rng.choice([1, 1, rng.randrange(1, 133)])))
        elif k < 7:
            out.append(bytes(rng.randrange(33, 127) for _ in range(rng.choice([1, 2, 5, 30, 150]))))
        else:
            a = rng.choice([b'', b'1', b'2', b'3', b'7', b'50', b'200'])
            out.append(rng.choice([
                b'\x1b[4h', b'\x1b[4h', b'\x1b[4l', b'\x1b[' + a + b'@', b'\x1b[' + a + b'@', b'\x1b[' + a + b'P',
                b'\x1b[' + a + b'P', b'\x1b[' + a + b'X', b'\x1b[1"q', b'\x1b["q', b'\x1b[?%dK' % rng.randrange(3),
                b'\x1b[?%dK' % rng.randrange(3), b'\x1b[?%dJ' % rng.randrange(3), b'\x1b[%dK' % rng.randrange(3),
                b'\x1b[%dL' % rng.randrange(1, 4), b'\x1b[%dM' % rng.randrange(1, 4), b'\n\n\n', b'\x1bM\x1bM', b'\x1b[5;15r',
                b'\x1b[r', b'\x1b#6', b'\x1b#5', b'\x1b[?1049h', b'\x1b[?1049l', b'\x1b[%dm' % rng.randrange(30, 48),
                b'\x1b[%db' % rng.randrange(1, 90)]))
    return b''.join(out)


def reset_case(rng):
    """a reset while something is going on, then a stream that starts afresh"""
    before = edit_stream(rng, rng.randrange(1, 25))
    end = rng.choice([b'\x1b[2J', b'\x1b[?2J', b'\x1b[4hx', b'\x1b[H\x1b[4h\x1b[2@', b'\n', b'\x1b[?3h', b'\x1bc', b'x',
                      b'\x1b[99S', b'\x1b[3P', b'\x1b[?2K'])
    return dict(reset=(before + end[:-1], end[-1], rng.choice([0, 1, 2, 3, rng.randrange(40), rng.randrange(400), rng.randrange(8000)]),
                       rng.randrange(2)))


# ---- running ----------------------------------------------------------------------

def run(work, name, cases, ssp=False, mode=None):
    """cases: (name, bytes, expectations).  Returns a list of failures.  mode: on tb_text, which is
    faster and has the real DDR3 port, with a memory of this speed (tb_text.cpp); None: on tb_vt_core"""
    script = os.path.join(work, name + '.in')
    dump = os.path.join(work, name + '.out')
    last = PC
    with open(script, 'w') as f:
        for _, stream, want in cases:
            cfg = want.get('cfg', PC)
            if cfg != last:
                f.write('c %d %d %d %d %d\n' % (*cfg, 0)[:5])
            last = cfg
            if 'reset' in want:
                before, byte, n, framework = want['reset']
                f.writelines('b %d\n' % b for b in before)
                f.write('p %d %d %d\n' % (byte, n, framework))
            else:
                f.write('r\n')
            if 'dead' in want:
                f.writelines('b %d\n' % b for b in stream[:len(stream) // 2])
                f.write('x 1\n')
                f.writelines('b %d\n' % b for b in stream[len(stream) // 2:])
                f.write('n 45000\n')
            else:
                f.writelines('b %d\n' % b for b in stream)
            for kind, code, *mods in want.get('keys', []):
                m = mods[0] if mods else ''
                code = ord(code) if isinstance(code, str) else code
                f.write('k %d %d %d %d %d %d %d\n' % (kind, code, *(c in m for c in 'sacnr')))
            if 'then' in want:
                last = want['then'][0]
                f.write('c %d %d %d %d %d\n' % (*last, 0)[:5])
                f.writelines('b %d\n' % b for b in want['then'][1].encode('latin-1'))
            for step in want.get('steps', []):
                if step is None:
                    f.write('t\n')
                elif isinstance(step, tuple):
                    kind, code, mods = (*step, '')[:3]
                    f.write('k %d %d %d %d %d %d %d\n' % (kind, ord(code) if isinstance(code, str) else code,
                                                         *(c in mods for c in 'sacnr')))
                else:
                    f.writelines('b %d\n' % b for b in (step.encode('latin-1') if isinstance(step, str) else step))
            if 'late' in want:
                f.write('L\n')
            f.write('d\n')
            if 'dead' in want:              # the next reset finds it well again
                f.write('x 0\nn 3000\n')
    if mode is None:
        command = ['ghdl', '-r', '--std=08', '--workdir=' + work, 'tb_vt_core', '-gSCRIPT=' + script, '-gDUMP=' + dump,
                   '-gSSP=' + str(ssp).lower(), '--assert-level=failure', '--ieee-asserts=disable']
    else:
        command = [os.path.join(work, 'text', 'obj', 'Vtb_text'), script, dump, str(mode), str(len(cases))]
    r = subprocess.run(command, capture_output=True, text=True, cwd=work)
    if r.returncode:
        return ['%s: simulation failed: %s' % (name, (r.stdout + r.stderr)[-600:])], 0
    lines = iter(open(dump).read().split('\n'))
    bad, slowest = [], 0
    for title, stream, want in cases:
        cols, rows, x, y, show, blink, shape, rev, clocks, bells, view = map(int, next(lines).split()[1:])
        scr = [next(lines).split() for _ in range(rows)]
        sizes = [int(row[0]) for row in scr]
        scr = [[int(c, 16) for c in row[1:]] for row in scr]
        out = bytes(int(c, 16) for c in next(lines).split()[1:])
        titles = [list(map(int, next(lines).split())) for _ in range(2)]
        text = lambda r: ''.join(SHOWN[c & 1023] for c in scr[r - 1]).rstrip()
        errs = []

        def check(what, got, exp):
            if got != exp:
                errs.append('%s: got %r, expected %r' % (what, got, exp))
        for r_, t in want.get('rows', {}).items():
            check('row %d' % r_, text(r_), t.rstrip())
        for (r_, c_), a in want.get('attr', {}).items():
            check('attributes at %d;%d' % (r_, c_), attr(scr[r_ - 1][c_ - 1]), a)
        for (r_, c_), g in want.get('glyphs', {}).items():
            check('glyph at %d;%d' % (r_, c_), scr[r_ - 1][c_ - 1] & 1023, g)
        for r_, s in want.get('sizes', {}).items():
            check('size of row %d' % r_, sizes[r_ - 1], s)
        got = dict(cur=(y + 1, x + 1), out=out, size=(cols, rows), show=show, blink=blink,
                   shape=shape, rev=rev, bells=bells, view=view)
        for key in got:
            if key in want:
                check(key, got[key], want[key])
        for key, t in zip(('title', 'dazzler'), titles):
            if key in want:
                check(key, ''.join(SHOWN[g] for g in t[1:]).rstrip(), want[key])
        slowest = max(slowest, clocks)
        limit = want.get('limit', (10000, 16000))
        limit = limit if isinstance(limit, int) else limit[not ssp]
        if mode == 2 and limit > 100:
            limit *= 1.2
        if clocks > limit and mode not in (3, 4) and 'dead' not in want and b'b' not in stream:
            errs.append('slow: %d clocks' % clocks)

        if want.get('model', True):
            m = Model(ssp)
            m.cfg = want.get('cfg', PC)
            m.reset()
            m.feed(stream)
            if 'then' in want:
                m.configure(*want['then'][0])
                m.feed(want['then'][1].encode('latin-1'))
            for step in want.get('steps', []):
                if isinstance(step, tuple):
                    m.key(*step)
                elif step is not None:
                    m.feed(step.encode('latin-1') if isinstance(step, str) else step)
            # section 4: on the chip 100 us, or 200 us when both pages are cleared; REP takes a
            # character time per repeat
            if ssp and clocks > 5000 and not m.resized and b'b' not in stream:
                errs.append('slow: %d clocks' % clocks)
            check('size (model)', (cols, rows), (m.cols, m.rows))
            check('cursor (model)', (x, y), (m.x, m.y))
            check('modes (model)', (show, blink, shape, rev),
                  (int(m.show and not m.view), int(m.blink), m.shape, int(m.rev)))
            check('view (model)', view, m.view)
            check('replies (model)', out, bytes(m.out))
            for key, t, name, have in zip(('title', 'dazzler'), titles,
                                          ('SSP Monitor',) * 2 if ssp else ('Z-80 Terminal', 'Dazzler'),
                                          (m.titles[0],) * 2 if ssp else m.titles):
                if 'dead' in want and key == 'title':
                    have = list(b'DDR3 memory does not answer')
                elif view:
                    have = list(b'Scrolled back %3d line%s' % (view, b's' * (view > 1)))
                have = [32] + (have or list(name.encode()))
                check(key + ' (model)', t, have + [32] * (80 - len(have)))
            shown = m.shown
            if 'dead' in want:
                check('cells', {c for row in scr for c in row}, {0})
            else:
                check('line sizes (model)', sizes, [r_.size for r_ in shown])
            if (cols, rows) == (m.cols, m.rows) and 'dead' not in want:
                diff = [(r_ + 1, c_ + 1) for r_ in range(rows) for c_ in range(cols)
                        if scr[r_][c_] != shown[r_][c_]]
                if diff:
                    r_, c_ = diff[0]
                    errs.append('%d cells differ from the model, first %d;%d: %010x, expected %010x'
                                % (len(diff), r_, c_, scr[r_ - 1][c_ - 1], shown[r_ - 1][c_ - 1]))
        bad += ['%s / %s: %s' % (name, title, e) for e in errs]
        if errs and stream and title.startswith('random'):
            open(os.path.join(work, title.replace(' ', '_') + '.bin'), 'wb').write(stream)
    return bad, slowest


def timed(job):
    start = time.time()
    return run(os.path.abspath(sys.argv[1]), *job) + (time.time() - start,)


def main():
    seeds = int(sys.argv[sys.argv.index('--seeds') + 1]) if '--seeds' in sys.argv else 120
    raw = lambda cs: [(n, s.encode('latin-1'), w) for n, s, w in cs]
    rnd = []
    for seed in range(seeds):
        rng = random.Random(seed)
        rnd.append(('random %d' % seed, random_stream(rng, rng.randrange(1, 60)),
                    dict(cfg=(rng.randrange(2), rng.randrange(3), rng.randrange(2), 0, rng.randrange(2)))))
    back = []
    for seed in range(seeds):
        rng = random.Random(10000 + seed)
        back.append(('scrollback %d' % seed, random_stream(rng, rng.randrange(1, 10)) if seed % 3 == 0 else b'',
                     dict(cfg=(rng.randrange(2), rng.randrange(3), 0, 0, rng.randrange(2)), steps=random_steps(rng))))
    directed = raw(CASES)
    size = lambda rng: (rng.randrange(2), rng.randrange(3), 0, 0, rng.randrange(2))
    edits, resets = [], []
    for seed in range(2 * seeds):
        rng = random.Random(20000 + seed)
        edits.append(('edit %d' % seed, edit_stream(rng, rng.randrange(5, 90)), dict(cfg=size(rng))))
        resets.append(('reset %d' % seed, edit_stream(rng, 12), dict(reset_case(rng), cfg=resets[-1][2]['cfg'] if resets else PC)))
        if seed % 20 == 19:
            resets.append(('size %d' % seed, b'ab', dict(cfg=size(rng))))
    dead = []
    for seed in range(seeds // 2):
        rng = random.Random(30000 + seed)
        dead.append(('no answer %d' % seed, edit_stream(rng, 30) + b'x\x1b[6n', dict(dead=1, cfg=size(rng))))
        dead.append(('well again %d' % seed, edit_stream(rng, 10), dict(cfg=dead[-1][2]['cfg'])))
    late = [('late %d' % n, FULL.encode() + b'\x1b[3;3Hlate', dict(late=1, cfg=(n & 1, n >> 1, 0, 0))) for n in range(6)]
    # so many lines that the display and a scroll want the list of saved lines in the same clock now and
    # then: a mistake there gives a row of cells to two lines, for good
    rounds = [('20,000 lines, %d columns, %s' % (132 if wide else 80, what), ('1' + LINES(2, 20001)).encode(),
               dict(cfg=(wide, 0, 0, 0), steps=steps))
              for wide in (0, 1) for what, steps in (('live', []), ('oldest', [OLDEST]), ('back', [PGUP] * 17))]
    # a share for GHDL, which notices numbers out of range, and everything on tb_text
    chip = raw(SSP_CASES) + rnd[:seeds // 6] + back[:seeds // 3]
    jobs = [('ssp%d' % i, chip[i::3], True, None) for i in range(3)] + [
            ('ghdl0', directed[::6] + rnd[1::6], False, None), ('ghdl1', directed[1::6] + edits[::9], False, None),
            ('ghdl2', directed[2::6] + back[::6], False, None), ('ghdl3', directed[3::6] + rnd[4::6], False, None),
            ('directed', directed, False, 0), ('directed', directed, False, 1), ('directed', directed, False, 2),
            ('random', rnd, False, 4), ('random', rnd[::3], False, 2), ('random', rnd[1::3], False, 3),
            ('back', back, False, 4), ('back', back[::3], False, 2), ('back', back[1::3], False, 3),
            ('edit', edits, False, 4), ('edit', edits[::2], False, 2), ('edit', edits[1::3], False, 3),
            ('resets', resets, False, 4), ('resets', resets, False, 2), ('resets', resets[:seeds], False, 3),
            ('list', rounds, False, 4), ('no answer', dead, False, 1), ('late', late, False, 1)]
    jobs = [(name if mode is None else '%s %d' % (name, mode), cases, ssp, mode) for name, cases, ssp, mode in jobs]
    if '--only' in sys.argv:
        jobs = [j for j in jobs if j[0].startswith(sys.argv[sys.argv.index('--only') + 1])]
    failed = False
    at_once = int(sys.argv[sys.argv.index('--jobs') + 1]) if '--jobs' in sys.argv else 6
    with concurrent.futures.ProcessPoolExecutor(at_once) as pool:
        for (name, cases, *_), (bad, slowest, secs) in zip(jobs, pool.map(timed, jobs)):
            failed |= bool(bad)
            print('%-10s %3d cases, %3d errors, slowest byte %4d clocks, %3d s'
                  % (name, len(cases), len(bad), slowest, secs))
            for b in bad[:25]:
                print('   ', b)
    sys.exit(failed)


if __name__ == '__main__':
    main()
