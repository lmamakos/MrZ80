#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests of the 4014 (Components/TEK4014) on tb_tek: bytes written to $81, checked against
tekmodel.py and against expectations written here from doc/TEK4014_DESIGN.md.

  test_tek.py WORKDIR [--seeds N] [--only NAME] [--jobs N]     (the bench is in WORKDIR/obj)
"""
import concurrent.futures
import copy
import os
import random
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tekmodel import (APART, BOOM_ERASED, COLORS, DOTS, ERASE_FRAMES, ROWS, STEPS, TUBE_ERASED, Tek, bright,  # noqa: E402
                      flash, picture, stored, tube, write_png)

ENTER, LEAVE, LEAVE2 = b'\x1b[?38h', b'\x1b[?38l', b'\x1b\x03'
ERASE, ENQ = b'\x1b\x0c', b'\x1b\x05'
GS, FS, RS, US, SPECIAL = b'\x1d', b'\x1c', b'\x1e', b'\x1f', b'\x1b\x1c'
SHIFT_HOME, SHIFT_PGDN, SHIFT_PGUP = 0b100 << 13 | 0x48 << 5 | 16, 0b101 << 13 | 6 << 5 | 16, 0b101 << 13 | 5 << 5 | 16
REPEAT = 1
FRAME = 833750                                              # clocks
GIN = b'\x1b\x1a'


def key(code, kind=0, shift=0, alt=0, num=1, repeat=0):
    """a key event for the script; kind and code as in vt_core"""
    return 'k %x' % (kind << 13 | code << 5 | shift << 4 | alt << 3 | num << 1 | repeat)


ARROWS = {(0, 1): ord('A'), (0, -1): ord('B'), (1, 0): ord('C'), (-1, 0): ord('D')}


class Failed(Exception):
    pass


def check(ok, what):
    if not ok:
        raise Failed(what)


class Run:
    """a script for tb_tek, and what came of it"""

    def __init__(self, work, name):
        self.base = os.path.join(work, name)
        self.lines, self.n = [], 0

    def __call__(self, *what):
        self.lines += what

    def send(self, data):
        if data:
            self.lines.append('b ' + data.hex(' '))

    def file(self, command, more=''):
        self.n += 1
        name = '%s_%d.bin' % (self.base, self.n)
        self.lines.append('%s %s %s' % (command, name, more))
        return name

    def look(self):
        """the next frame, and the memory it shows.  Another look sees the one after the next"""
        return self.file('f'), self.file('m')

    def go(self):
        """returns the state lines, as dictionaries"""
        with open(self.base + '.script', 'w') as f:
            f.write('\n'.join(self.lines) + '\n')
        p = subprocess.run([os.path.join(os.path.dirname(self.base), 'obj', 'Vtb_tek'), self.base + '.script'],
                           capture_output=True, text=True)
        out = p.stdout.splitlines()
        check(p.returncode == 0 and out[-1].startswith('end'), 'simulation: ' + (p.stdout + p.stderr)[-300:])
        states = []
        for x in out[:-1]:
            s = dict(re.findall(r'(\w+)=(\w*)', x))
            states.append({k: bytes.fromhex(v) if k in ('got', 'green') else int(v) for k, v in s.items()})
            check(states[-1]['text_late'] == 0, 'a row of the text is late')
        return states


def read(name):
    """a picture or a memory, and the number of its frame"""
    with open(name, 'rb') as f:
        data = f.read()
    os.remove(name)
    return data[:-1], data[-1]


def same_dots(name, model, what):
    got, now = read(name)
    old = max([(now - v) % 128 for v in set(got) if v > 127], default=0)
    check(old <= 93, '%s: a dot is %d frames old' % (what, old))
    old = max([(now - v) % 64 for v in set(got) if 64 <= v < 128], default=0)
    check(old <= 61, '%s: a dot that is written through is %d frames old' % (what, old))
    got = stored(got)
    if got != model.mem:
        bad = [i for i in range(len(got)) if got[i] != model.mem[i]]
        i = bad[0]
        raise Failed('%s: %d dots differ, first (%d, %d) is %d' % (what, len(bad), i % DOTS, ROWS - 1 - i // DOTS, got[i]))


def same_look(files, what, title=True, cursor=lambda now: None, first=20):
    """a frame shows the memory"""
    return same_frame(files[0], None, what, first, title=title, mem=read(files[1])[0], cursor=cursor)


def same_frame(name, want, what, first=0, last=540, title=True, mem=None, cursor=None):
    got, now = read(name)
    if want is None:
        want = picture(mem, title, now, cursor(now))
    a, b = first * 960 * 3, last * 960 * 3
    if got[a:b] != want[a:b]:
        bad = [i for i in range(a, b, 3) if got[i:i + 3] != want[i:i + 3]]
        write_png(name[:-4] + '_got.png', got)
        write_png(name[:-4] + '_want.png', want)
        raise Failed('%s: %d pixels differ, first (%d, %d): %s' % (what, len(bad), bad[0] // 3 % 960, bad[0] // 2880, name))
    return now


# ---- streams ---------------------------------------------------------------------------------

def addr(x, y, full=True):
    """the five bytes of an address, 12-bit coordinates"""
    a = [0x20 | y >> 7, 0x60 | (y & 3) << 2 | x & 3, 0x60 | y >> 2 & 31, 0x20 | x >> 7, 0x40 | x >> 2 & 31]
    return bytes(a if full else a[:1] + a[2:])


def star(cx, cy, r):
    """vectors to all sides, all octants and their borders"""
    out = b''
    for dx, dy in ((8, 0), (8, 3), (8, 8), (3, 8), (0, 8), (-3, 8), (-8, 8), (-8, 3), (-8, 0), (-8, -3), (-8, -8),
                   (-3, -8), (0, -8), (3, -8), (8, -8), (8, -3), (7, 1), (-1, 7)):
        out += GS + addr(cx, cy) + addr(cx + dx * r // 8, cy + dy * r // 8)
    return out


TEXT = bytes(range(0x21, 0x7F))
A, B, C = addr(400, 500), addr(2000, 1777), addr(3901, 3002)
SHORT = [                                   # the manual's table of shortened addresses
    b'', b'\x20', b'\x6f', b'\x61\x73', b'\x35\x6a', b'\x35\x62\x6a', b'\x6b\x3a', b'\x63\x6b\x3a', b'\x25\x6e\x31',
    b'\x25\x64\x6e\x31']

# name, stream, reply to ENQ at the end if it is worked out here
CASES = [
    ('home', b'', b'5  7?\r'),
    ('text, size 8', b'\x1b8' + TEXT, None),
    ('text, size 9', b'\x1b9' + TEXT, None),
    ('text, size :', b'\x1b:' + TEXT * 2, None),
    ('text, size ;', b'\x1b;' + TEXT * 2, None),
    ('74 characters fill a line', b'M' * 73, None),
    ('the 74th begins the next line', b'M' * 74, b'5  7)\r'),     # 767 - 22 = 745
    ('all sizes on a line', b'ab\x1b9cd\x1b:ef\x1b;gh\x1b8ij', None),
    ('35 lines', b'\r\n'.join(b'%d' % i for i in range(35)), None),
    ('page overflow', b'\r\n'.join(b'line %d' % i for i in range(36)), None),
    ('margin in the middle', b'\n' * 35 + b'x', b'70.7?\r'),      # 512 + 14
    ('overflow twice', b'\r\n'.join(b'line %d ' % i * 3 for i in range(71)), None),
    ('wrap at the middle margin', b'\n' * 35 + b'W' * 80, None),
    ('LF keeps the place in the line', b'abc' + b'\n' * 35 + b'x' + b'\n' * 35 + b'y', None),
    ('LF to the bottom edge', GS + addr(0, 88) + US + b'\nx', b'5 .  \r'),
    ('LF past the bottom edge', GS + addr(0, 87) + US + b'\nx', b'70.7?\r'),
    ('small sizes overflow', b'\x1b;' + b'\r\n'.join(b'%d' % i for i in range(65)), None),
    ('BS', b'abc\b\b_\b\b\b\b\b\bx', None),
    ('HT, VT', b'a\tb\x0bc\x0bd\n\n\ne\x0bf', None),
    ('overstrike', b'0\b/', None),
    ('CR', b'abc\r___', None),
    ('other controls do nothing', b'a\x00\x01\x02\x03\x04\x05\x06\x0c\x0e\x0f\x10\x11\x12\x13\x14\x15\x16\x17\x18\x19\x1a\x7fb', None),
    ('bit 7 is ignored', bytes(b | 128 for b in b'abc' + GS + A + B), None),
    # ---- vectors
    ('vector', GS + A + B, None),
    ('polygon', GS + A + B + C + A, None),
    ('GS again', GS + A + B + GS + C + A, None),
    ('BEL draws the first vector', b'abc' + GS + b'\x07' + A + B, None),
    ('length 0', GS + A + A, None),
    ('off the top', GS + addr(100, 3000) + addr(1000, 4095) + addr(2500, 3119) + addr(2600, 3120) + addr(4095, 3119), None),
    ('border', GS + addr(0, 0) + addr(4095, 0) + addr(4095, 3119) + addr(0, 3119) + addr(0, 0), None),
    ('one unit', GS + addr(1000, 1000) + addr(1003, 1003) + addr(1004, 1004) + addr(1003, 1001), None),
    ('10-bit addresses', GS + addr(400, 400, False) + addr(2000, 1200, False), None),
    ('the Extra byte stays', GS + addr(403, 402) + addr(2000, 1200, False) + US + b'\x1b9quarter dots', None),
    ('CR clears the Extra byte', GS + addr(403, 402) + addr(43, 42) + b'\r' + GS + addr(400, 400, False), b'9#$#$\r'),
    ('address registers are kept', GS + A + B + US + b'text' + GS + b'\x42' + b'\x31\x43', None),
    # a quarter of a dot shows only in the places of characters with a space of 51 units
    ('two Low Y bytes, not in a row', GS + A + b'\x25\x63\x31\x6e\x51' + US + b'\x1b9quarter dots', None),
    ('quarters', GS + addr(401, 502) + US + b'\x1b9quarter dots' + GS + addr(803, 901) + US + b'quarter dots', None),
    ('sequences inside an address', GS + A + B[:2] + b'\x1ba' + B[2:4] + b'\x1b8' + B[4:], None),
    ('ESC ? is DEL', GS + A + b'\x3f\x1b?\x3f\x5f' + A[:1] + b'\x7f' + A[3:], None),
    ('DEL is a Low Y byte', GS + A + b'\x25\x7f\x30\x44', None),
    ('all lines', b''.join(b'\x1b' + bytes([c]) + star(700 + 700 * (i % 5), 2500 - 900 * (i // 5), 330)
                           for i, c in enumerate(range(0x60, 0x6F))), None),
    ('solid ones', b''.join(b'\x1b' + bytes([c]) + star(700 + 700 * (i % 3), 2600 - 900 * (i // 3), 330)
                            for i, c in enumerate(b'efgmnouvw')), None),
    # ---- defocused: 2x2 dots, also at the edges, where they may be cut in half
    ('defocused vectors', b'\x1bh' + star(2000, 1500, 900) + GS + addr(0, 0) + addr(4095, 0) + addr(4095, 3119) + addr(0, 3119) + addr(0, 0), None),
    ('defocused, off the top', b'\x1bi' + GS + addr(100, 3000) + addr(1000, 4095) + addr(2500, 3115) + addr(2600, 3120) + addr(4095, 3119), None),
    ('defocused text', b'\x1bhThe quick\r\n\x1b9brown\r\n\x1b:fox\r\n\x1b;jumps' + GS + addr(3990, 3060) + US + b'\x1b8Mj|', None),
    ('defocused, below the bottom', b'\x1bh' + b''.join(GS + addr(100 + 400 * i, 4 * i) + US + b'\x1b%c' % s + b'gjpqy_' for i, s in enumerate(b'88889:;')), None),
    ('defocused points', b'\x1bh' + FS + A + B + C + RS + b'PDDDDDDDDDEEEEEEEEEAAAA', None),
    # ---- write-through: what is stored stays stored
    ('write-through', A + b'\x1bp' + star(2000, 1500, 900) + US + b'text\x1b`x', None),
    ('write-through over the stored', star(2000, 1500, 900) + b'\x1bp' + star(2030, 1500, 900) + US + b'text', None),
    ('stored over write-through', b'\x1bp' + star(2000, 1500, 900) + b'\x1b`' + star(2030, 1500, 900) + b'\x1bp' + star(2000, 1470, 900), None),
    ('write-through, all sizes', b'\x1bpThe quick\r\n\x1b9brown\r\n\x1b:fox\r\n\x1b;jumps\x1b8' + b'\b' * 5 + b'\x1b`over', None),
    ('write-through, points', GS + A + B + b'\x1bp' + FS + A + B + C + RS + b'PDDDDDDDDDEEEEEEEEEAAAA', None),
    ('write-through, lines', b''.join(b'\x1b' + bytes([c]) + star(700 + 700 * (i % 5), 2000, 330) for i, c in enumerate(b'pqrst')), None),
    ('write-through, then an erase', b'\x1bp' + star(2000, 1500, 900) + ERASE + b'x', None),
    # ---- leaving Graph mode
    ('US', GS + A + US + b'x', None),
    ('CR without an address', b'ab' + GS + b'\rx', None),
    ('CR after one', b'ab' + GS + A + b'\rx', None),
    ('CR to the middle margin', b'\n' * 35 + GS + A + b'\rx', None),
    ('LF and others in Graph mode', GS + A + b'\n\x0b\b\t' + B, None),
    # ---- the plot modes
    ('Point Plot', FS + A + B + C + b'\x41\x42\x43', None),
    ('Special Point Plot', SPECIAL + b'\x7f' + A + b'\x20' + B + b'\x43\x44', None),
    ('Incremental Plot', GS + A + RS + b'P' + b'DDDDDDDDEEEEEEEEAAAAAAAAIIIIIIII' + b' HHHHHHHHJJJJJJJJ' + b'PBBBBBBBBBFFFFFFFF', None),
    ('Incremental, other letters', GS + A + RS + b'PCGKLMNOQ@DRSTabcdef\x7f' + US + b'x', None),
    ('Incremental at the corner', GS + addr(0, 0) + RS + b'PJJJ', b'9????\r'),
    # ---- Bypass
    ('Bypass', b'a\x1b\x18bc\t\b\x0b\rd', None),
    ('Bypass ends at BEL', b'\x1b\x18bc\x07d', None),
    ('Bypass ends at LF', b'\x1b\x18bc\nd', None),
    ('Bypass ends at US', b'\x1b\x18bc\x1fd', None),
    ('Bypass ends at ESC ETB', b'\x1b\x18bc\x1b\x17d', None),
    ('Bypass ends at ESC FF', b'\x1b\x18bc\x1b\x0cd', None),
    ('Bypass ends at a vector', b'\x1b\x18bc' + GS + A + US + b'd', None),
    ('Bypass after ENQ', b'a' + ENQ + b'bc\rd', None),
    # ---- sequences
    ('ESC stays', b'\x1b\x00\x0a\x0d\x7f\x1b9a', None),
    ('ESC, others', b'\x1bA\x1b\x0e\x1b\x0f\x1b\x1a\x1b\x1d\x1b~\x1bx\x1b7b', None),
    ('CSI', b'\x1b[2J\x1b[1;31ma\x1b[?25l\x1b[?38hb\x1b[38l\x1b[>38lc\x1b[?380l\x1b[?138l\x1b[?38 l\x1b[38?ld', None),
    ('CSI, a control', b'\x1b[1\x0aa\x1b[1\x1b9b\x1b[1\x00;\x7f2mc', None),
    ('OSC', b'\x1b]0;a title\x07a\x1b]2;b\x1b\\c\x1b]zz\x1b9d\x1b]zz' + GS + A + B, None),
    ('erase keeps size and line', b'\x1b9\x1bc' + GS + A + ERASE + b'M' + GS + A + B, None),
    ('erase', b'\n' * 35 + TEXT + star(2000, 1500, 900) + ERASE, b'5  7?\r'),
    ('ENQ in Graph mode', GS + addr(1000, 2000), b"9':/4\r"),      # 250 = 7 * 32 + 26, 500 = 15 * 32 + 20
    ('ENQ in the middle', b'\n' * 35 + GS + addr(1000, 2000), b";':/4\r"),
    # ---- GIN mode: 512 = 16 * 32, 390 = 12 * 32 + 6
    ('GIN, ENQ', b'ab' + GIN + b'cd' + ENQ + b'e\rf', None),
    ('GIN from Graph mode', GS + A + B + GIN + C + ENQ + b'e' + GS + A + C + US + b'f', None),
    ('GIN, no other mode', b'ab' + GIN + GS + A + B + FS + A + RS + b'PDDDD' + SPECIAL + b'\x7f' + A + ENQ + b'\x07c', None),
    ('GIN, Bypass stays', b'ab' + GIN + b'\x07c\nd\x1fe\x1b\x17f\x1b9\x1ba' + ENQ + b'g\x1fh' + GS + A + B, None),
    ('GIN ends with CR', b'ab\n' + GIN + b'c\rd' + GS + A + B, None),
    ('GIN ends with ESC FF', b'ab' + GIN + b'c' + ERASE + b'd', b'5 .7?\r'),
    ('GIN again', b'ab' + GIN + GIN + ENQ + GIN + b'\x1b[2Jx\x1b]zz\x07y' + ENQ + b'\rd', None),
] + [('short %d' % i, GS + A + b'\x25\x64\x6e\x31\x51' + s + b'\x4d', None) for i, s in enumerate(SHORT)]


def noise(rnd):
    """a random stream"""
    out = b''
    for _ in range(rnd.randrange(5, 60)):
        k = rnd.randrange(20)
        if k < 6:
            out += bytes(rnd.randrange(0x20, 0x80) for _ in range(rnd.randrange(12)))
        elif k < 9:
            out += rnd.choice((GS, GS, GS, FS, RS, SPECIAL)) + b''.join(
                addr(rnd.randrange(4096), rnd.randrange(3300), rnd.random() < .5) for _ in range(rnd.randrange(5)))
        elif k < 10:
            out += RS + bytes(rnd.choice(b'PP DEAIHJBF') for _ in range(rnd.randrange(60)))
        elif k < 12:
            out += bytes([rnd.randrange(32)])
        elif k < 15:
            out += b'\x1b' + bytes([rnd.choice((rnd.randrange(128), rnd.randrange(0x60, 0x78), rnd.randrange(0x38, 0x3C)))])
        elif k < 16:
            out += b'\n' * rnd.randrange(40)
        elif k < 17:
            out += rnd.choice((b'\x1b[', b'\x1b[?', b'\x1b]')) + bytes(rnd.choice(b'0123;?8lhm$ \x07\x1b\\') for _ in range(rnd.randrange(9)))
        elif k < 18:
            out += rnd.choice((ENQ, GIN))
        elif k < 19:
            out += bytes(rnd.randrange(256) for _ in range(rnd.randrange(12)))
        else:
            out += rnd.choice((ERASE, b'\r', US, b'\r\n'))
    return out[:rnd.randrange(len(out) + 1)] if rnd.random() < .3 else out


def streams(work, name, cases, memory=''):
    """cases: (name, stream, reply).  The state carries on from one to the next, but for ESC FF."""
    run, m, checks, bells = Run(work, name), Tek(), [], 0
    if memory:
        run(memory)
    for what, data, reply in cases:
        if not m.active:
            run.send(ENTER)
            m.enter()
        if reply is not None or not what.startswith('random'):
            # out of any sequence and Bypass, and everything as it is after a reset
            start = b'\x18\x07' + US + GS + addr(0, 0) + b'\x1b8\x1b`' + ERASE
            data = start + data
        if reply is not None:
            data += ENQ
        sent = data[:m.feed(data)]
        run.send(sent)
        if m.active:
            run.send(ENQ)
            m.feed(ENQ)
        run('i', 's')
        checks.append((what, run.file('m'), bytes(m.mem), bytes(m.out), m.active, m.bells - bells, reply))
        bells = m.bells
        m.out = bytearray()
    states = run.go()
    for s, (what, name, mem, out, active, bells, reply) in zip(states, checks):
        same_dots(name, type('', (), {'mem': mem}), what)
        check(s['got'] == out, '%s: replies %r, expected %r' % (what, s['got'], out))
        check(s['active'] == s['wanted'] == active, '%s: active' % what)
        check(s['bells'] == bells, '%s: %d bells, expected %d' % (what, s['bells'], bells))
        if reply is not None:
            check(out[-12:-6] == reply, '%s: the model answers %r' % (what, out[-12:-6]))
    return '%d streams' % len(cases)


# ---- the switch, keys, the screen, the memory ------------------------------------------------------

LINES = b''.join(b'line %d of the text\r\n' % i for i in range(40))
HIDE = b'\x1b[?25l'                                         # the cursor blinks


def visit(work, name, middle):
    """a visit leaves the text screen as it was, though the bytes come without a pause"""
    before, after = LINES + b'\x1b[31;1mred \x1b(0lqk\x1b[5;20r\x1b[4h\x1b[7;9H' + HIDE, b'more\r\nlqk\r\n\x1b[Hx'
    runs = []
    for i, data in enumerate((before + after, before + middle + after)):
        run = Run(work, '%s_%d' % (name, i))
        run.send(data)
        run('i')
        files = [run.file('f')]
        run('k %x' % SHIFT_PGUP, 'n 100')
        files.append(run.file('f'))
        run('s')
        runs.append((run, files))
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        states = list(pool.map(lambda r: r[0].go()[0], runs))
    (a, a_back), (b, b_back) = ([read(f)[0] for f in files] for _, files in runs)
    for i, s in enumerate(states):
        check(s['got'] == b'' and s['wanted'] == 0 and s['used'] == i, 'state')
    check(a == b, 'the text screen has changed')
    check(a_back == b_back, 'the scrollback has changed')
    check(a != a_back, 'no scrollback')
    return '%d bytes' % len(middle)


VISITS = (ENTER + b'A' + GS + A + B + b'\x1bc\x1b[2J' + ERASE + b'text' + LEAVE,
          ENTER + star(2000, 1500, 900) + LEAVE2,
          b'\x1b[?25;38l' + b'\x1b[?1;38;7h' + ERASE + LEAVE + b'\x1b[?1l')


def together(work, name, memory):
    """the 4014 is shown while the text is edited, a row of 132 characters after the other, so that
    every byte or two has one read and 132 written: both are right, and no row is late"""
    start = b'\x1b[?3h' + HIDE + LINES
    text = b'\x1b[4h' + b''.join(b'\x1b[%dH%c' % (i * 7 % 25 + 1, 33 + i % 90) for i in range(2400)) + b'\n' * 60 + LINES[:400]
    m = Tek()
    m.enter()
    m.feed(star(2000, 1500, 900) + b'x')
    alone, both = Run(work, name + '_0'), Run(work, name + '_1')
    alone.send(start + text)
    alone('i')
    want = alone.file('f')
    alone('s')
    both.send(start + ENTER + star(2000, 1500, 900) + b'x' + LEAVE)
    both('i', 'k %x' % SHIFT_HOME, 'n 1700000', 's', memory)
    both.send(text[:len(text) // 2])
    both('s')
    both.send(text[len(text) // 2:])
    both('s', 'w 5 25 10 5', 'i')
    look = both.look()
    both('k %x' % SHIFT_HOME)
    got = both.file('f')
    both('s')
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        _, s = pool.map(lambda r: r.go(), (alone, both))
    check(all(x['late'] == 0 for x in s), 'late raster lines')
    check([x['show'] for x in s] == [1, 1, 1, 0], 'state')
    same_look(look, 'the 4014')
    check(read(want)[0] == read(got)[0], 'the text is not the same')
    return '%s: %d reads, %d writes of the 4014 beside the text' % (memory, s[1]['reads'] + s[2]['reads'], s[1]['writes'] + s[2]['writes'])


def keys(work, name):
    run = Run(work, name)
    checks = []

    def state(what, **want):
        run('s')
        checks.append((what, want))
    m = Tek()
    m.enter()
    data = b'text' + star(2000, 1500, 900) + US + b'more'
    state('at the start', used=0, wanted=0, active=0, reads=0, writes=0, ok=1)
    run('k %x' % SHIFT_HOME, 'k %x' % SHIFT_PGUP, 'n 900000')
    state('Shift-Home is sent', got=b'\x1b[1;2H', used=0, wanted=0, reads=0, writes=0)      # K6: no access
    run.send(ENTER + data)
    m.feed(data)
    run('i')
    state('entered', active=1, wanted=1, show=1, used=1, got=b'')
    dots = [(run.file('m'), bytes(m.mem), 'drawn')]
    run('k %x' % (0 << 13 | 0x61 << 5), 'k %x' % (0b100 << 13 | 0x41 << 5), 'n 500')
    state('keys as before', got=b'a\x1b[A')
    run('k %x' % SHIFT_HOME)
    state('the text', active=1, wanted=0, show=0, got=b'')
    run('k %x' % (SHIFT_HOME | REPEAT))
    state('no repeat', wanted=0)
    run('k %x' % SHIFT_PGDN, 'n 200000')
    state('Shift-Page Down with the text', wanted=0, got=b'', writes=0)
    run('k %x' % SHIFT_HOME, 'z 1', 'n 5', 'k %x' % SHIFT_PGDN, 'n 200000')
    state('below another page', wanted=1, show=0, got=b'', writes=0)
    run('z 0', 'n 5')
    dots.append((run.file('m'), bytes(m.mem), 'still there'))
    run('k %x' % SHIFT_PGUP, 'n 200000')
    state('Shift-Page Up', show=1, got=b'', writes=0)
    run('k %x' % (SHIFT_PGUP | 1 << 2), 'k %x' % (SHIFT_PGDN | 1 << 2), 'n 200000')
    state('the same with Ctrl', show=1, got=b'', writes=0)
    run('k %x' % SHIFT_PGDN, 'i')
    m.page()
    dots.append((run.file('m'), bytes(m.mem), 'PAGE'))
    run.send(b'x' + GS + A + B + b'\x1b')
    m.feed(b'x' + GS + A + B + b'\x1b')
    run('i')
    run('k %x' % SHIFT_PGDN, 'i')
    m.page()
    run.send(b'yz' + LEAVE)
    m.feed(b'yz' + LEAVE)
    run('i')
    dots.append((run.file('m'), bytes(m.mem), 'PAGE in Graph mode, after ESC'))
    state('left', active=0, wanted=0, show=0)
    run('k %x' % SHIFT_HOME, 'n 5')
    state('shown after leaving', active=0, wanted=1, show=1, got=b'')
    run.send(b'\x1b[6n')
    run('i')
    state('the bytes go to the text', got=b'\x1b[1;1R')
    run('k %x' % SHIFT_PGDN, 'i')
    dots.append((run.file('m'), bytes(ROWS * DOTS), 'PAGE after leaving'))
    run.send(ENTER + data)
    run('i', 'r')
    state('machine reset', active=0, wanted=0, used=0, ok=1)
    run('n 850000')                                         # rows for the rest of this frame
    state('until the end of the frame', writes=0)
    run('k %x' % SHIFT_HOME)
    state('Shift-Home is sent again', got=b'\x1b[1;2H', reads=0, writes=0)
    m = Tek()
    m.enter()
    run.send(ENTER + b'new' + ENQ)
    m.feed(b'new' + ENQ)
    run('i')
    state('as new', got=bytes(m.out))
    dots.append((run.file('m'), bytes(m.mem), 'erased at the first use'))
    for s, (what, want) in zip(run.go(), checks):
        for k, v in want.items():
            check(s[k] == v, '%s: %s = %r, expected %r' % (what, k, s[k], v))
    for file, mem, what in dots:
        same_dots(file, type('', (), {'mem': mem}), what)
    return '%d states' % len(checks)


# ---- graphic input -----------------------------------------------------------------------------

class Both(Run):
    """what happens to the terminal and to the model.  "plain" are bytes that keys send outside GIN mode"""

    def __init__(self, work, name):
        super().__init__(work, name)
        self.m, self.want, self.held = Tek.new(), [], 0
        self.send(ENTER)

    def host(self, data):
        self.send(data)
        self.m.feed(data)
        self('i 300')

    def arrow(self, dx, dy, far=0, **more):
        self(key(ARROWS[dx, dy], 4, far, **more))
        self.m.move(dx * (10 if far else 1), dy * (10 if far else 1))

    def mouse(self, dx, dy, buttons=0):
        self('u %d %d %d' % (dx, dy, buttons))
        self.m.move(dx, dy)
        new, self.held = buttons & ~self.held, buttons
        if new:
            self.m.key(ord({1: 'l', 2: 'r', 4: 'm'}[new]))

    def char(self, c, sent=None, kind=0, **more):
        if not self.m.gin:
            self.m.out += c if sent is None else sent
        self(key(c[0], kind, **more))
        self.m.key(c[0])

    def nothing(self, *keys):
        self(*keys)

    def look_back(self, what):
        """what the host has received since the last time"""
        self('i 300', 's')
        self.want.append((what, bytes(self.m.out)))
        self.m.out = bytearray()

    def compare(self):
        states = self.go()
        for s, (what, want) in zip(states, self.want):
            check(s['got'] == want, '%s: received %r, expected %r' % (what, s['got'], want))
        return states


def gin(work, name):
    """every kind of key, the mouse, and what ends GIN mode"""
    r = Both(work, name)
    r.host(b'\x1b[?38l\x1b[20h' + ENTER)                    # Enter sends CR LF now
    r.m.enter()
    r.host(GS + addr(1000, 2000) + US)
    r.host(GIN)
    r.char(b'A')
    r.look_back('in the middle')
    check(r.want[-1][1] == b'A0 ,&\r', 'the model')
    r.char(b'B')
    r.host(b'C\rD' + ENQ)
    r.look_back('after it')
    for dx, dy in ARROWS:
        r.host(GIN)
        r.arrow(dx, dy)
        r.arrow(dx, dy, 1)
        r.arrow(dx, dy, repeat=1)
        r.char(b' ')
        r.look_back('cursor key %d %d' % (dx, dy))
    r.host(GIN)
    for legend, (dx, dy) in (b'8', (0, 1)), (b'2', (0, -1)), (b'6', (1, 0)), (b'4', (-1, 0)), (b'6', (1, 0)), (b'8', (0, 1)):
        r(key(legend[0], 7, num=0))                         # the keypad without Num Lock
        r.m.move(dx, dy)
    r(key(ord('5'), 7, num=0))
    r.char(b'7', kind=7)
    r.look_back('keypad')
    r.host(GIN)
    r.nothing(key(15, 5), key(ord('F'), 4), key(ord('H'), 4), key(ord('P'), 6), key(ord('a'), alt=1), key(0, 2, shift=1),
              key(5, 5), key(6, 5), key(2, 5), key(5, 5, shift=1), key(ord('E'), 4))
    r.look_back('keys that are more than one byte')
    for kind, byte in ((1, b'\r'), (2, b'\t'), (3, b'\b')):
        r.host(GIN)
        r(key(0, kind))
        r.m.key(byte[0])
        r.look_back('kind %d' % kind)
    r(key(0, 1))
    r.m.out += b'\r\n'
    r.look_back('Enter outside GIN mode')
    # ---- the mouse
    r.mouse(100, 50, 1)
    r.mouse(100, 50, 0)
    r.look_back('the mouse outside GIN mode')
    for button in (1, 2, 4):
        r.host(GIN)
        r.mouse(-30, 20)
        r.mouse(7, -9, button)                              # it moves and is clicked at once
        r.look_back('button %d' % button)
        r.host(GIN)
        r.mouse(1, 1, button)                               # still held
        r.mouse(1, 1, 0)
        r.look_back('button %d is let go' % button)
        r.host(b'\r')
    for dx, dy in ((255, 255), (-256, -256), (255, -256), (-256, 255)):
        r.host(GIN)
        for _ in range(6):
            r.mouse(dx, dy)
        r.arrow(1 if dx > 0 else -1, 0, 1)
        r.arrow(0, 1 if dy > 0 else -1)
        r.char(b'c')
        r.look_back('corner %d %d' % (dx, dy))
        check(r.want[-1][1][1:5] in (b'?\x3f8+', b'    ', b'??  ', b'  8+'), 'the model: %r' % r.want[-1][1])
    # ---- not on the screen, and other ends
    r.host(GIN)
    for there, back in (key(ord('H'), 4, shift=1),) * 2, ('z 1', 'z 0'):
        r(there, 'n 5', key(ord('x')), key(ord('A'), 4), 'u 50 50 1', 'u 0 0 0')
        r.m.out += b'x\x1b[A'
        r(back, 'n 5')
        r.look_back('not on the screen')
    r.char(b'y')
    r.look_back('back on the screen')
    r.host(GIN + b'q')
    r('k %x' % SHIFT_PGDN, 'i')
    r.m.page()
    r.char(b'z')
    r.look_back('PAGE')
    for leave in (LEAVE, LEAVE2):
        r.host(GIN + leave)
        r.char(b'1')
        r.host(ENTER)
        r.m.enter()
        r.char(b'2')
        r.look_back('left')
    r.host(GIN)
    r.mouse(50, 50)
    r('r')
    r.host(ENTER)
    r.m = Tek.new()
    r.char(b'3')
    r.host(GIN)
    r.char(b'4')
    r.look_back('reset')
    r.compare()
    return '%d replies' % len(r.want)


def gin_full(work, name):
    """the receive buffer holds 63 bytes: a reply enters it whole or not at all"""
    r = Both(work, name)
    for plain, fits in ((3, True), (4, False), (8, False)):
        r('q 1')
        for i in range(9):                                  # 54 bytes
            r.host(GIN)
            r.char(b'a')
        for i in range(plain):
            r.char(b'-')
        r.host(GIN)
        if fits:
            r.char(b'b')
        else:
            r(key(ord('b')), 'u 0 0 1', 'u 0 0 0')          # lost, and GIN mode goes on
        r('q 0')
        r.look_back('%d bytes' % (54 + plain))
        if fits:
            r.host(GIN)
        r.arrow(1, 0)
        r.char(b'c')
        r.look_back('after %d bytes' % (54 + plain))
    r('q 1')
    for i in range(10):
        r.host(GIN)
        r.char(b'a')
    r.host(GIN)
    r.send(ENQ)
    r.m.gin = False                                         # the reply is lost
    r('i 300', 'q 0')
    r.char(b'd')
    r.look_back('ENQ with a full buffer')
    r.compare()
    return '%d times' % len(r.want)


def gin_race(work, name, click):
    """a key at the moment of an ENQ: one of the two ends GIN mode, and the other is not lost.  But a mouse
    button that comes too late is"""
    run, seen = Run(work, name), []
    run.send(ENTER)
    n = 50
    for d in range(n):
        run.send(GIN)
        run('i 300')
        run.send(b'\x1b')
        run('i 300')
        run('c 5 %d %d' % (d, -1 if click else ord('A') << 5), 'i 300', 's', 'u 0 0 0')
    place, beam = Tek.place(512, 390), b'5' + Tek.place(0, 3071 // 4)
    for d, s in enumerate(run.go()):
        kinds = {b'l' + place + beam: 'key', place: 'ENQ'} if click else {b'A' + place + beam: 'key', place + b'A': 'ENQ'}
        check(s['got'] in kinds, 'after %d clocks: %r' % (d, s['got']))
        seen.append(kinds[s['got']])
    check(set(seen) == {'key', 'ENQ'}, 'only one order: %s' % seen)
    return 'the key was first %d times of %d' % (seen.count('key'), n)


def gin_random(work, name, seed):
    r, rnd = Both(work, name), random.Random(seed)
    for i in range(1200):
        k = rnd.randrange(100)
        if k < 35 and r.m.gin:
            r.arrow(*rnd.choice(list(ARROWS)), rnd.randrange(2))
        elif k < 55:
            r.mouse(rnd.randrange(-256, 256), rnd.randrange(-256, 256), rnd.choice((0, 0, 0, 1, 2, 4)) if not r.held else 0)
        elif k < 65:
            r.char(bytes([rnd.randrange(128)]))
        elif k < 85:
            r.host(GIN)
        elif k < 88:
            r.host(ENQ)
        elif k < 97:
            r.host(rnd.choice((b'\x07', b'\n', US, b'text', GS + A, b'\x1b9', b'\x1b\x17', FS + B, b'\x1b\x18', b'\x00')))
        elif k < 99:
            r.host(b'\r')
        else:
            r.host(ERASE)
        if i % 40 == 39:
            r.look_back('up to %d' % i)
    end = r.file('m')
    r.compare()
    same_dots(end, r.m, 'at the end')
    return '%d actions' % 1200


def cross(work, name, title):
    """the crosshair in the picture: over dots, in the corners, and gone"""
    r, looks = Both(work, name), []
    r('t %d' % title, 'n 1000')

    def look(what):
        r('i')
        looks.append((what, r.look(), r.m.cursor))
        r.m = copy.copy(r.m)
    r.host(show_data() + GIN)
    look('in the middle')
    r.mouse(200, -100)
    r.arrow(1, 0)
    look('moved')
    for dx, dy in ((255, 255), (-256, -256)):
        for _ in range(5):
            r.mouse(dx, dy)
        look('in a corner')
    r.char(b'x')
    look('after a key')
    r.go()
    for what, files, c in looks:
        same_look(files, what, title, c, 20 if title else 0)
    return '%d pictures' % len(looks)


def show_data():
    text = b'\r\n'.join(b'%2d The quick brown fox jumps over the lazy dog 0123456789' % i for i in range(35))
    return text + star(2900, 1200, 800) + b'\x1bd' + star(1200, 900, 700) + b'\x1b`' + CASES[25][1]


def frames(work, name, title):
    """whole frames, the title line included where it is black"""
    run, m = Run(work, name), Tek()
    m.enter()
    data = show_data()
    m.feed(data)
    run('t %d' % title, 'n 1000')
    run.send(ENTER + data)
    run('i')
    one = run.look()
    run('z 1')
    two = run.file('f')
    run('z 0')
    three = run.look()
    run('k %x' % SHIFT_HOME)
    four = run.file('f')
    run('m ' + run.base + '.mem', 's')
    s = run.go()[0]
    first = 20 if title else 0
    same_look(one, 'the 4014', title, m.cursor, first)
    same_frame(two, b'\x12\x34\x56' * 960 * 540, 'the Dazzler comes first', first)
    same_look(three, 'the 4014 again', title, m.cursor, first)
    mem, now = read(run.base + '.mem')
    want = picture(mem, title, now)
    write_png(os.path.join(work, '%s.png' % name), want)
    check(read(four)[0][first * 2880:] != want[first * 2880:], 'Shift-Home shows the text')
    check(s['late'] == 0, 'late raster lines')
    return 'title line %d' % title


def cursor(work, name):
    """the cursor at the edges, in both fonts, and where there is none"""
    run, m, looks = Run(work, name), Tek(), []
    m.enter()
    run.send(ENTER)
    for what, data, on in (
            ('home', b'', True), ('behind a text', b'text\r\nMM\b', True),
            ('small', b'\x1b;small', True), ('small, in the corner', GS + addr(0, 0) + US, True),
            ('right edge', GS + addr(4095, 160) + US, True), ('small, at the top', GS + addr(700, 3119) + US, True),
            ('at the top', b'\x1b8', True), ('above it', GS + addr(700, 3120) + US, False),
            ('far above it', GS + addr(700, 4095) + US, False), ('Graph mode', GS + A, True),
            ('in Bypass', US + b'\x1b\x18', True)):
        run.send(data)
        m.feed(data)
        run('i')
        looks.append((what, run.look(), m.cursor, on))
        m = copy.copy(m)
    run.send(LEAVE)
    run('k %x' % SHIFT_HOME, 'i')
    looks.append(('after leaving', run.look(), lambda now: None, False))
    run.go()
    blink = {}
    for what, files, c, on in looks:
        now = same_look(files, what, True, c)
        blink.setdefault(now & 32, []).append(what)
    check(len(blink[0]) >= 9, 'the cursor is on only in: %s' % blink)
    return 'on in %d pictures, off in %d' % (len(blink[0]), len(blink.get(32, [])))


def glow(work, name):
    """dots of all ages, from a memory with all bytes there can be; and the marks of real strokes"""
    run, rnd, looks, marks = Run(work, name), random.Random(3), [], []
    run.send(ENTER)
    run('i')
    for i in range(3):                                      # dots in twos and threes, and single ones
        mem = b''.join(bytes(random_bytes(rnd)) for _ in range(ROWS))
        with open('%s_in%d' % (run.base, i), 'wb') as f:
            f.write(mem)
        run('M %s_in%d' % (run.base, i))
        looks.append(run.look())
    run.send(ERASE)
    run('i')
    for i in range(5):
        run('v %d' % (100 + 100 * i))
        run.send(GS + addr(100, 400 * i + 100) + addr(3900, 400 * i + 300))
        run('i')
        marks.append(run.file('m'))
    looks.append(run.look())
    run.go()
    for i, files in enumerate(looks):
        same_look(files, 'picture %d' % i, True, lambda now: None if i == 3 else Tek.new().cursor(now))
    seen = bytes(ROWS * DOTS)
    for name in marks:
        mem, now = read(name)
        new = {b for a, b in zip(seen, mem) if a != b}
        check(new == {0x80 | now}, 'struck in frame %d: %s' % (now, new))
        seen = mem
    return '%d pictures' % len(looks)


LINES_2 = GS + addr(500, 500) + addr(3500, 2500) + GS + addr(500, 1600) + addr(3500, 1600)
STROKE = b'\x1bp' + GS + addr(800, 2600) + addr(2500, 600) + addr(2500, 2600) + US + b'write-through\x1b`' + GS + addr(0, 0)


def through(work, name):
    """a stroke that is written through: every frame until it is gone.  It crosses stored lines, which glow
    where it does, and stay"""
    run, course = Run(work, name), []
    run.send(ENTER + LINES_2)
    run('i')
    before = run.file('m')
    for first in 1, 2:                                      # frames 1, 3, 5... after it, then 2, 4, 6...
        run(*['v 100'] * first)
        run.send(STROKE)
        run(*['v 200'] * first)
        course += [(first + 2 * i, run.look()) for i in range(7)]
    run('n %d' % (50 * FRAME))
    after = run.file('m')
    run.go()
    before, after = read(before)[0], read(after)[0]
    light = []
    for i, files in sorted(course):
        with open(files[1], 'rb') as f:
            mem = f.read()
        now, mem = mem[-1], mem[:-1]
        same_look(files, 'frame %d' % i)
        new = {(bool(a), b) for a, b in zip(before, mem) if a != b}
        mark = now - i & 127                                # the frame it was struck in
        check(new == {(False, 0x40 | mark & 63), (True, 0x80 | mark)}, 'frame %d, struck in %d: %s' % (i, mark, new))
        light.append(bright(0x40 | mark & 63, now))
    check(light[:3] == [63, 63, 38] and light[-1] == 0 and light == sorted(light, reverse=True), 'its light: %s' % light)
    check(stored(before) == stored(after), 'something is left, or lost')
    return 'light %s' % light


def steady(work, name):
    """drawn again in every second frame it does not flicker"""
    run, looks = Run(work, name), []
    run.send(ENTER + LINES_2)
    run('t 0', 'i')
    for i in range(6):
        run('v 100')
        run.send(STROKE)
        looks.append(run.look())
    run.go()
    for i, files in enumerate(looks):
        with open(files[1], 'rb') as f:
            mem = f.read()
        same_look(files, 'picture %d' % i, False, first=0)
        ages = {(mem[-1] - b) % 64 for b in set(mem[:-1]) if 64 <= b < 128}
        check(ages == {1}, 'refreshed, but struck %s frames ago' % ages)
    return '%d pictures' % len(looks)


def random_bytes(rnd):
    """a row of the memory"""
    out = []
    while len(out) < DOTS:
        out += [rnd.choice((0, 1, rnd.randrange(128, 256), rnd.randrange(128, 256), rnd.randrange(64, 128)))] * rnd.randrange(1, 4)
    return out[:DOTS]


def waits(work, name, memory, late, beam=b'`', times=60):
    """a slow memory, while the beam draws all the time"""
    run, m = Run(work, name), Tek()
    m.enter()
    data = show_data()
    m.feed(data)
    run.send(ENTER + data)
    run('i', 'n 1700000', 's')
    more = star(2900, 1200, 800)                            # the same dots again, or fatter ones
    old = bytes(m.mem)
    m.feed(b'\x1b' + beam + more)
    run(memory)
    run.send(b'\x1b' + beam + more * times)
    file = None if late else run.file('f')
    run('s', 'w 5 25 10 5', 'h 0 0', 'i', 'n 900000', 's')
    after = run.look()
    run('s')
    s = run.go()
    check(s[0]['late'] == 0, 'late too early')
    check((s[1]['late'] > 0) == late, '%d late raster lines' % s[1]['late'])
    if not late:                                            # each dot is somewhere between fresh and settled
        got, now = read(file)
        low, high = (picture(mem.translate(bytes([0, v]) + bytes(254)), True, 0) for mem, v in ((old, 1), (m.mem, 128)))
        bad = sum(not a <= g <= b for a, g, b in zip(low[20 * 2880 + 1::3], got[20 * 2880 + 1::3], high[20 * 2880 + 1::3]))
        check(bad == 0, '%d pixels are wrong during the waits' % bad)
    check(s[3]['late'] == 0, 'still late')
    same_look(after, 'after the waits')
    return '%s: %d late' % (memory, s[1]['late'])


# ---- speed ------------------------------------------------------------------------------------

def pace(work, name):
    """the times of Original speed.  ENQ is answered as soon as the dot before it can be drawn"""
    run, m, times = Run(work, name), Tek(), []
    m.enter()
    run('o 0 2', 'g 500 300')
    run.send(ENTER)
    run('i', 's')
    dot = GS + addr(5, 5) + addr(5, 5) + ENQ

    def steps(*points):
        return sum(max(abs(a[0] // 4 - b[0] // 4), abs(a[1] // 4 - b[1] // 4)) for a, b in zip(points, points[1:]))
    path = [(0, 0), (4095, 0), (4095, 3119), (0, 0), (2000, 3000), (2010, 3000)]
    items = [('vectors', GS + b''.join(addr(*p) for p in path), 12 * 5 + 2.5 * steps(*path)),
             ('dots', FS + addr(300, 300) * 40, 12 * 40),
             ('characters', US + b'Text 12', 6000),         # a space takes no time
             ('small ones', US + b'\x1b;Te\x1b8', 2000),
             ('defocused ones', US + b'\x1bhTe\x1b`', 2000),
             ('characters written through', US + b'\x1bp0123456789\x1b`', 2500),
             ('vectors written through', b'\x1bp' + GS + b''.join(addr(*p) for p in path) + b'\x1b`', 12 * 5 + 2.5 * steps(*path)),
             ('defocused vectors', b'\x1bh' + GS + b''.join(addr(*p) for p in path[3:]) + b'\x1b`', 12 * 2 + 2.5 * steps(*path[3:]))]
    for what, data, us in items:
        run('s')
        run.send(data + dot)
        run('i 60000', 's')
        times.append((what, us))
        m.feed(data + dot)
    end = [run.file('m')]
    drawn = [bytes(m.mem)]
    # much more than the display buffer holds, while the 4014 is busy
    data = FS + b''.join(addr(i * 37 % 4096, i * 91 % 3120) for i in range(2400)) + b'\x1b`' + star(2000, 1500, 300)
    run.send(data)
    m.feed(data)
    run('i 60000')
    end.append(run.file('m'))
    drawn.append(bytes(m.mem))
    run('v 100', 's')
    run.send(ERASE + dot)
    run('i 60000', 's')                                     # the text terminal has nothing to do either
    m.feed(ERASE + dot)
    end.append(run.file('m'))
    drawn.append(bytes(m.mem))
    # Full speed ends all waiting
    run.send(b'x' * 8 + ERASE + dot)
    run('n 300000', 's', 'o 1 2', 'n 400000', 's')
    states = run.go()
    out = []
    for i, (what, us) in enumerate(times):
        took = (states[2 * i + 2]['replied'] - states[2 * i + 1]['clocks']) / 50
        check(us <= took <= us * 1.005 + 25, '%s: %.0f us instead of %.0f' % (what, took, us))
        out.append('%s %.0f us' % (what, took))
    a, b = states[2 * len(times) + 1:][:2]
    took = (b['replied'] - a['clocks']) / 833750            # frames
    check(ERASE_FRAMES - 1 <= took <= ERASE_FRAMES + 1, 'erase: %.1f frames' % took)
    check(len(set(b['green'])) == 1, 'there was light: %s' % b['green'].hex())
    out.append('erase %.1f frames' % took)
    a, b = states[-2:]
    check(a['got'] == b'' and len(b['got']) == 6, 'from Original to Full')
    for f, mem, what in zip(end, drawn, ('after it', 'more than the buffer', 'erased')):
        same_dots(f, type('', (), {'mem': mem}), what)
    return ', '.join(out)


# ---- the flash -----------------------------------------------------------------------------------

def light(work, name, kind, title):
    """every frame of a flash at Original speed: the old picture, the light, and what comes after"""
    run, m = Run(work, name), Tek()
    m.enter()
    data = show_data() + US + b'ab'
    m.feed(data)
    run('t %d' % title)
    run.send(ENTER + data)
    run('i', 'v 100')
    old = run.file('m')
    run('o 0 %d' % kind)
    run.send(ERASE)
    m.feed(ERASE)
    n = ERASE_FRAMES + 3
    file = run.file('f', n)
    end = run.file('m')
    run('s')
    s = run.go()[0]
    check(s['late'] == 0, 'late raster lines')
    old, dark = read(old)[0], bytes(ROWS * DOTS)
    check(read(end)[0] == dark, 'the memory is not empty at the end')
    until = (TUBE_ERASED, BOOM_ERASED)[kind]
    size = 960 * 540 * 3
    with open(file, 'rb') as f:
        for k in range(n):
            got, now = f.read(size), f.read(1)[0]
            mem = old if k < until else dark
            want = picture(mem, title, now, m.cursor(now) if k >= ERASE_FRAMES - 1 else None,
                           flash(kind, k, k <= until))
            first = 2880 * (20 if title else 0)
            if got[first:] != want[first:]:
                write_png('%s_%d_got.png' % (run.base, k), got)
                write_png('%s_%d_want.png' % (run.base, k), want)
                raise Failed('frame %d of the flash differs: %s_%d_*.png' % (k, run.base, k))
            if kind == 1 and k == 12:
                write_png('%s_%d.png' % (run.base, k), got)
    os.remove(file)
    return '%d frames' % n


def light_fast(work, name, kind):
    """at Full speed the program goes on at once, and draws under the light"""
    run, m = Run(work, name), Tek()
    m.enter()
    run.send(ENTER + b'old' + star(2000, 1500, 900))
    run('i', 'o 1 %d' % kind, 'v 100')
    data = ERASE + b'new' + star(2100, 1300, 900)
    run.send(data)
    m.feed(data)
    run('i')
    new = run.file('m')
    files = []
    for gap in (0, 0, 3, 5, 5, 12, 12, 8):                  # frames, and one that is always skipped
        run('n %d' % (833750 * gap))
        files.append(run.file('f'))
    run.go()
    mem, start, ks = read(new)[0], None, []
    check(stored(mem) == m.mem, 'the new picture')
    for file in files:
        got, now = read(file)
        start = now if start is None else start
        ks.append(now - start)
        want = picture(mem, True, now, None, flash(kind, ks[-1]))
        check(got[20 * 2880:] == want[20 * 2880:], 'frame %d differs' % ks[-1])
    return 'frames %s' % ks


def apart(work, name, kind):
    """a program that erases all the time: never two flashes in half a second"""
    run, rnd = Run(work, name), random.Random(kind)
    run('g 480 280')                                        # near the middle
    run.send(ENTER)
    run('i', 'o 1 %d' % kind, 's')
    for _ in range(45):
        run('n %d' % rnd.randrange(3000000))
        run.send(ERASE)
    run('s')
    green = run.go()[1]['green']
    first = [i for i in range(1, len(green)) if green[i] > green[i - 1] + 40 and green[i - 1] < 30]
    gaps = [b - a for a, b in zip(first, first[1:])]
    check(len(first) >= 3 and min(gaps) >= APART, 'flashes after %s frames' % gaps)
    if kind == 0:
        for i in first:
            n = min(len(green) - i, APART)
            check(list(green[i:i + n]) == [COLORS[tube(k)][1] for k in range(n)], 'the course of a flash')
    return '%d flashes in %d frames, %d frames apart at least' % (len(first), len(green), min(gaps))


def broken_off(work, name, how):
    """an explosion at Original speed, broken off after 5 frames: the memory is erased at once"""
    run, m = Run(work, name), Tek()
    m.enter()
    data = b'text' + star(2000, 1500, 900)
    run.send(ENTER + data)
    run('i', 'o 0 1', 'v 100', 's')
    run.send(ERASE + (LEAVE if how == 'leave' else b'') + (b'x' + ENQ if how in ('page', 'speed') else b''))
    if how != 'leave':
        run('n 4200000')
        before = run.file('m')
    m.feed(ERASE + (b'x' if how in ('page', 'speed') else b''))
    empty = None
    if how == 'page':                                       # another page, and back after a while
        run('z 1', 'n 300000')
        empty = run.file('m')
        run('z 0', 'n 900000')
    elif how == 'leave':
        run('n 300000')
        empty = run.file('m')
        run('k %x' % SHIFT_HOME, 'n 900000')
    elif how == 'speed':
        run('o 1 1', 'n 1200000')
    elif how == 'reset':
        run('r', 'n 2000000')
        run.send(ENTER)
        run('i', 'n 900000')
        empty = run.file('m')
    look = run.look()
    if how == 'page':
        run('n 45000000', 's')
        end = run.look()
    s = run.go()
    if how != 'leave':
        check(any(read(before)[0]), 'the memory before it')
    if empty:
        check(not any(read(empty)[0]), 'the memory is not empty')
    if how == 'page':
        took = (s[1]['replied'] - s[0]['clocks']) / 833750
        check(ERASE_FRAMES - 1 <= took <= ERASE_FRAMES + 1.1, 'erase: %.1f frames' % took)
        same_look(end, 'at the end', True, m.cursor)
    if how == 'speed':                                      # the light goes on
        mem, (got, now) = read(look[1])[0], read(look[0])
        want = [picture(mem, True, now, m.cursor(now), flash(1, k)) for k in range(5, 9)]
        check(any(got[20 * 2880:] == w[20 * 2880:] for w in want), 'the light goes on')
    else:
        same_look(look, 'no light', True, m.cursor if how == 'reset' else lambda now: None)
    return how


def dead(work, name):
    """a memory that stops answering: bytes are still taken, and a reset brings all back once it
    answers again"""
    run, m = Run(work, name), Tek()
    m.enter()
    run.send(ENTER + b'x')
    run('i', 'd 1', 'n 1300000', 's')                 # the first row is asked for in the next frame
    run.send(star(2000, 1500, 900) * 20 + US + b'y' * 3000 + ERASE + ENQ)
    run('i', 's')
    run.send(LEAVE + b'\x1b[H\x1b[6n' + ENTER + b'\x1b[6n')
    run('i', 's', 'r', 'n 20000', 's', 'd 0', 'n 2000', 's')
    run.send(ENTER + b'back')
    m.feed(b'back')
    run('i', 's')
    mem, pic = run.file('m'), run.look()
    s = run.go()
    check(s[0]['ok'] == 0 and s[0]['show'] == 0 and s[0]['active'] == 1, 'no answer: state')
    check(s[1]['got'] == b'5  7?\r', 'no answer: ENQ gives %r' % s[1]['got'])
    check(s[2]['got'] == b'\x1b[1;1R' * 2 and s[2]['active'] == 0, 'no answer: the text terminal')
    check(s[3]['ok'] == 0 and s[3]['active'] == 0, 'no answer: after a reset')
    check(s[4]['ok'] == 1, 'the memory is back')
    check(s[5]['active'] == 1 and s[5]['show'] == 1, 'entered again')
    same_dots(mem, m, 'after no answer')
    same_look(pic, 'after no answer', True, m.cursor)
    return 'bytes taken, back after a reset'


def resets(work, name, beam=b'`', kind='R'):
    """the framework's RESET, or the machine's reset, at any moment of the traffic"""
    run, m, rnd, files = Run(work, name), Tek(), random.Random(5), []
    m.enter()
    data = b'text' + star(2000, 1500, 900)
    m.feed(data)
    for i in range(25):
        run.send(ENTER + b'\x1b' + beam + data * rnd.randrange(3))
        run('n %d' % rnd.randrange(60000 if i % 2 else 900000), kind)
        run('s')
        run.send(ENTER + data)
        run('i', 's')
        files.append(run.file('m'))
    last = run.look()
    s = run.go()
    check(all(x['ok'] == 1 and x['active'] == 0 for x in s[::2]), 'state after RESET')
    check(all(x['show'] == 1 for x in s[1::2]), 'entered after RESET')
    for i, f in enumerate(files):
        same_dots(f, m, 'after RESET %d' % i)
    same_look(last, 'after RESET')
    return '25 times'


def timed(job, *args):
    start = time.time()
    return '%s (%.0f s)' % (job(*args), time.time() - start)


def main():
    args = sys.argv[1:]
    work = os.path.abspath(args[0])
    seeds = int(args[args.index('--seeds') + 1]) if '--seeds' in args else 240
    only = args[args.index('--only') + 1] if '--only' in args else ''
    at_once = int(args[args.index('--jobs') + 1]) if '--jobs' in args else 6
    jobs = [('streams%d' % i, streams, (CASES[i::4], ('', 'w 5 60 40 20')[i % 2])) for i in range(4)]
    for k in range(6):
        rnd = random.Random(1000 + k)
        jobs.append(('random%d' % k, streams, ([('random %d.%d' % (k, i), noise(rnd), None) for i in range(seeds // 6)],)))
    jobs += [('together1', together, ('w 5 25 10 5',)), ('together2', together, ('w 95 95 54 24',))]
    jobs += [('keys', keys, ()), ('frames1', frames, (True,)), ('frames0', frames, (False,)),
             ('dead', dead, ()), ('resets', resets, ()), ('resets_p', resets, (b'p',)), ('resets_m', resets, (b'p', 'r')),
             ('waits1', waits, ('w 600 600 0 0', False)), ('waits2', waits, ('h 900 60000', False)),
             ('waits3', waits, ('w 60 60 40 30', False)), ('waits4', waits, ('w 1500 1500 0 0', True)),
             ('waits5', waits, ('w 400 400 0 0', False, b'p', 6)), ('waits6', waits, ('w 60 60 40 30', False, b'h', 15))]
    jobs += [('through', through, ()), ('steady', steady, ())]
    jobs += [('cursor', cursor, ()), ('glow', glow, ()), ('pace', pace, ()),
             ('light0', light, (0, True)), ('light1', light, (1, False)),
             ('fast0', light_fast, (0,)), ('fast1', light_fast, (1,)), ('apart0', apart, (0,)), ('apart1', apart, (1,))]
    jobs += [('gin', gin, ()), ('gin_full', gin_full, ()), ('gin_race0', gin_race, (False,)), ('gin_race1', gin_race, (True,)), ('cross1', cross, (True,)),
             ('cross0', cross, (False,))] + [('gin_random%d' % i, gin_random, (i,)) for i in range(3)]
    jobs += [('off_' + how, broken_off, (how,)) for how in ('page', 'leave', 'reset', 'speed')]
    jobs += [('visit%d' % i, visit, (v,)) for i, v in enumerate(VISITS)]
    jobs = [j for j in jobs if only in j[0]]
    failed = 0
    with concurrent.futures.ProcessPoolExecutor(at_once) as pool:
        for name, f in [(j[0], pool.submit(timed, j[1], work, j[0], *j[2])) for j in jobs]:
            try:
                print('PASS: %s: %s' % (name, f.result()), flush=True)
            except Failed as e:
                failed += 1
                print('FAIL: %s: %s' % (name, e), flush=True)
    sys.exit(failed != 0)


if __name__ == '__main__':
    main()
