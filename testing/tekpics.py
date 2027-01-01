#!/usr/bin/env python3
"""The pictures of tektest.asm, tekthru.asm and galactica.asm, as bytes for the video terminal's Tektronix 4014
mode:

    tekpics.py tektest > tektest.inc            and so on

The ships in the second and third picture of galactica are Monty McGraw's drawings, from the Battlestar
Galactica Demo 2025 for the Tektronix 4050 series: the files in galactica/, which are as they were
published but for their names.  Their license is CC BY-NC 4.0 (https://creativecommons.org/licenses/by-nc/4.0/),
so galactica.bin is not for commercial use either; without the files it has only the first picture.
"""
import glob
import math
import os
import random
import sys

ENTER, LEAVE, ERASE = b'\x1b[?38h', b'\x1b\x03', b'\x1b\x0c'
GS, US = b'\x1d', b'\x1f'
KEY = b'\xff'                                       # galactica.asm waits for a key here
SHIPS = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'galactica')


def addr(x, y):
    """an address without its extra byte; coordinates of 12 bits, 4 to a dot"""
    return bytes([0x20 | y >> 7, 0x60 | y >> 2 & 31, 0x20 | x >> 7, 0x40 | x >> 2 & 31])


# ---- tektest: a plot

def plot():
    def p(x, y):
        return addr(int(x * 4), int(y * 4))

    n = 36

    def surface(u, v):
        a, b = (u - n / 2) / n * 17, (v - n / 2) / n * 17
        r = math.hypot(a, b) + 1e-3
        return 512 + (a - b) * 26, 330 + (a + b) * 13 + math.sin(r) / r * 270
    out = ENTER + ERASE
    for u in range(n + 1):
        out += GS + b''.join(p(*surface(u, v)) for v in range(n + 1))
    for v in range(n + 1):
        out += GS + b''.join(p(*surface(u, v)) for u in range(n + 1))
    out += GS + p(40, 60) + p(40, 700) + GS + p(40, 60) + p(980, 60)
    for i in range(11):
        out += GS + p(40, 60 + i * 64) + p(50, 60 + i * 64) + GS + p(40 + i * 94, 60) + p(40 + i * 94, 70)
    for i, c in enumerate(b'`abcd'):                # the line types
        out += b'\x1b' + bytes([c]) + GS + p(760, 700 - i * 24) + p(960, 700 - i * 24)
    out += b'\x1b`'
    for size, y, t in ((b'8', 730, b'Z = SIN(R) / R'),
                       (b':', 36, b'-8.5       -5.1       -1.7        1.7        5.1        8.5   size :'),
                       (b';', 16, b'the smallest characters: 133 in a line, size ;')):
        out += b'\x1b' + size + GS + p(60, y) + US + t
    return out + b'\x1b8' + GS + p(60, 690) + US + b'Type here: '


def tektest():
    return (b'\x1b[2J\x1b[HThis is the text screen.  It should look the same after every visit to the 4014.\r\n\r\n'
            b'Shift-Home       shows the other picture, text or 4014\r\n'
            b'Shift-Page Down  erases the 4014 while it is shown\r\n\r\n'
            b'What you type is echoed to the terminal that has the bytes: now the 4014.\r\n'
            b'ESC Ctrl-C leaves the 4014.  ESC 8 9 : or ; picks its character size.\r\n\r\n') + plot()


# ---- tekthru: a page that is stored, and a cube that turns, as pictures to be written through

def dots(*points):
    """a dark vector to the first point, and lines to the others; in dots"""
    return GS + b''.join(addr(round(x * 4), round(y * 4)) for x, y in points)


def label(x, y, t, size=b':'):
    return b'\x1b' + size + dots((x, y)) + US + t


def thru_page():
    out = ENTER + ERASE + b'\x1b`' + label(20, 740, b'Beams of the 4014', b'8')
    out += label(120, 700, b'normal') + label(270, 700, b'defocused')
    for i, (c, name) in enumerate(zip(b'`abcd', (b'solid', b'dotted', b'dot-dash', b'short', b'long'))):
        y = 670 - 34 * i
        out += b'\x1b`' + label(20, y - 4, name) + b'\x1b' + bytes([c]) + dots((120, y), (180, y), (240, y - 20))
        out += b'\x1b' + bytes([c + 8]) + dots((270, y), (330, y), (390, y - 20))
    for i, size in enumerate((b'8', b'9', b':', b';')):
        y = 440 - 32 * i
        out += b'\x1b`' + label(20, y, b'Tektronix', size) + b'\x1bh' + label(220, y, b'Tektronix', size)
    out += b'\x1b`' + label(20, 290, b'The cube is written through: it is') + label(20, 272, b'drawn 30 times a second, and what')
    out += label(20, 254, b'is stored behind it stays.')
    for i, t in enumerate((b'Space  stops it, and goes on', b'S      stores the cube as it is', b'R      draws the page again',
                           b'Esc    the text screen')):
        out += label(20, 210 - 18 * i, t)
    for i in range(11):                             # the grid behind the cube
        out += dots((440 + 56 * i, 80), (440 + 56 * i, 640)) + dots((440, 80 + 56 * i), (1000, 80 + 56 * i))
    return out + dots(*((720 + 260 * math.cos(math.radians(a)), 360 + 260 * math.sin(math.radians(a))) for a in range(0, 361, 5)))


def cube(turn):
    """from a little above; turn is in degrees"""
    def corner(i, up):
        a = math.radians(turn + 90 * i + 45)
        x, y, z = math.cos(a), math.sin(a), up
        y, z = y * math.cos(.4) + z * math.sin(.4), z * math.cos(.4) - y * math.sin(.4)
        k = 900 / (5 + y)
        return 720 + x * k, 360 + z * k
    top, bottom = [[corner(i, up) for i in range(4)] for up in (.75, -.75)]
    return (dots(*top, top[0]) + dots(*bottom, bottom[0]) + b''.join(dots(a, b) for a, b in zip(top, bottom))
            + label(640, 60, b'write-through', b'9'))


def tekthru():
    end = b'\xff'
    return {'PAGE': thru_page() + end, 'CUBES': b''.join(cube(1.5 * i) + end for i in range(60)) + b'\xfe'}


# ---- galactica: coordinates are percent of the height; paths are lists of points

G = 7.8                                             # dots in 1 %


def lines(*paths):
    """the paths as vectors; what is outside the screen is cut off"""
    out = b''
    for p in paths:
        down = False
        for (x0, y0), (x1, y1) in zip(p, p[1:]):
            t0, t1, dx, dy = 0., 1., x1 - x0, y1 - y0
            for q, r in ((-dx, x0), (dx, 131.2 - x0), (-dy, y0), (dy, 99.8 - y0)):
                if q == 0:
                    if r < 0:
                        t0, t1 = 1., 0.
                elif q < 0:
                    t0 = max(t0, r / q)
                else:
                    t1 = min(t1, r / q)
            if t0 >= t1:
                down = False
                continue
            a, b = [addr(int((x0 + t * dx) * G * 4), int((y0 + t * dy) * G * 4)) for t in (t0, t1)]
            out += b if down and t0 == 0 else GS + a + b
            down = t1 == 1
    return out


def text(x, y, t, size=b'8'):
    return b'\x1b' + size + GS + addr(int(x * G * 4), int(y * G * 4)) + US + t


def arc(cx, cy, rx, ry, a0=0, a1=360, step=4):
    n = max(1, round(abs(a1 - a0) / step))
    return [(cx + rx * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cy + ry * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


def scanner(cx, cy, r):
    d = r * 1.02
    return [arc(cx, cy, r / 2, r / 2), arc(cx, cy, r, r * .8), arc(cx, cy, r * .98, r, 15, 165),
            arc(cx, cy, r * .98, r, 195, 345), [(cx - r, cy), (cx + r, cy)], [(cx, cy - r), (cx, cy + r)],
            [(cx - d * .75, cy - d * .75), (cx + d * .75, cy + d * .75)],
            [(cx - d * .75, cy + d * .75), (cx + d * .75, cy - d * .75)]]


def cross(cx, cy, s):
    return [[(cx - s, cy - s), (cx + s, cy + s)], [(cx - s, cy + s), (cx + s, cy - s)]]


def triangle(cx, cy, s):
    return [[(cx + s, cy), (cx - s * .8, cy + s * .8), (cx - s * .8, cy - s * .8), (cx + s, cy)]]


def long_range():
    return lines(*scanner(80, 48, 47), arc(80, 48, 74, 74, 148, 212), arc(80, 48, 79, 79, 148, 212))


def alert():
    """made here, from geometry only: X for our ships, triangles for theirs"""
    rnd = random.Random(1978)
    out = long_range()
    for wave in range(4):                           # wedges that come in from the left
        for k in range(5):
            for side in ((-1, 1) if k else (1,)):
                out += lines(*triangle(30 - k * 3 + wave % 2 * 9 + rnd.uniform(-.7, .7),
                                       16 + wave * 21 + side * k * 2.6 + rnd.uniform(-.5, .5), 1.2))
    for p in ((88, 66), (101, 34), (112, 74), (117, 20)):
        out += lines(*cross(*p, 2.6)) + text(p[0] + 4, p[1] - 1, b'%02d' % (p[0] % 90), b';')
    for p in ((66, 52), (62, 46), (70, 41), (58, 57), (73, 58)):
        out += lines(*cross(*p, 1.1))
    return (out + text(2, 95, b'LONG RANGE SCAN') + text(98, 95, b'CONDITION RED')
            + text(2, 5, b'RANGE  067.03', b':') + text(2, 2.4, b'CLOSING   36 CONTACTS', b':'))


def ship(n):
    """the paths of one of Monty McGraw's drawings, or None"""
    files = glob.glob(os.path.join(SHIPS, 'Battlestar_Galactica_Demo_2025_%d_ASCII_DATA_*' % n))
    if not files:
        return None
    paths = []
    with open(files[0], errors='replace') as f:
        for line in f.read().split('\n')[2:]:
            try:
                k, a, b = (float(v) for v in line.split(','))
            except ValueError:
                continue
            if k == 1:
                paths.append([(a, b)])
            elif k == 0 and paths:
                paths[-1].append((a, b))
    return [p for p in paths if len(p) > 1]


def put(paths, cx, cy, h=None, w=None):
    """a drawing at a place, with a height or a width"""
    xs, ys = [p[0] for q in paths for p in q], [p[1] for q in paths for p in q]
    k = h / (max(ys) - min(ys)) if h else w / (max(xs) - min(xs))
    mx, my = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    return [[(cx + (a - mx) * k, cy + (b - my) * k) for a, b in q] for q in paths]


CREDIT = text(1, .6, b'Ship drawings: Monty McGraw 2025, CC BY-NC 4.0', b';')


def chase(raider, viper):
    viper = [[(-b, a) for a, b in q] for q in viper]    # nose up
    out = lines(*scanner(66, 48, 47)) + lines(*put(viper, 66, 41, w=7))
    for p in ((36, 21), (51, 26), (70, 15), (82, 25)):
        out += lines(*put(raider, *p, w=12))
    return out + text(2, 95, b'FOUR CYLONS CHASING APOLLO') + CREDIT


def fleet(raider, viper, battlestar):
    out = long_range()
    for wave in range(3):
        for k in range(5):
            for side in ((-1, 1) if k else (1,)):
                out += lines(*put(raider, 34 - k * 4 + wave % 2 * 5, 20 + wave * 28 + side * k * 2.9, w=2.6))
    for p in ((88, 74), (93, 26), (118, 66), (116, 18)):
        out += lines(*put(battlestar, *p, h=26))
    for p in ((56, 46), (74, 50)):
        out += lines(*put(viper, *p, w=5))
    return out + text(2, 95, b'CONDITION RED') + CREDIT


def galactica():
    scenes = [alert()]
    ships = [ship(n) for n in (43, 45, 56, 58, 60)]
    if all(ships):
        scenes += [chase(*ships[:2]), fleet(*ships[2:])]
    else:
        print('galactica: one picture; the ship drawings for the other two are not here', file=sys.stderr)
    out = (b'\x1b[2J\x1b[HThis is the text screen.  It should look the same after every visit to the 4014.\r\n\r\n'
           b'Any key          next picture; while one is drawn: full speed and back\r\n'
           b'Shift-Home       shows the other picture, text or 4014\r\n'
           b'Shift-Page Down  erases the 4014 while it is shown\r\n\r\nAny key starts.\r\n')
    out += KEY + ENTER + b''.join(ERASE + s + KEY for s in scenes) + LEAVE
    assert out.count(KEY) == len(scenes) + 1
    return out


data = {'tektest': tektest, 'tekthru': tekthru, 'galactica': galactica}[sys.argv[1]]()
for name, part in data.items() if isinstance(data, dict) else [('STREAM', data)]:
    print(name + ':')
    for i in range(0, len(part), 16):
        print('        DB %s' % ','.join(map(str, part[i:i + 16])))
if not isinstance(data, dict):
    print('LENGTH  EQU $-STREAM')
