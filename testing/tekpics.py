#!/usr/bin/env python3
"""The pictures of tekdemo.asm, tektest.asm, tekthru.asm and galactica.asm, as bytes for the video terminal's Tektronix 4014
mode:

    tekpics.py tektest > tektest.inc            and so on
    tekpics.py files DIR                        .TEK files for TEKDEMO to play

The ships in the second and third picture of galactica are Monty McGraw's drawings, from the Battlestar
Galactica Demo 2025 for the Tektronix 4050 series: the files in galactica/, which are as they were
published but for their names.  Their license is CC BY-NC 4.0 (https://creativecommons.org/licenses/by-nc/4.0/),
so galactica.bin, BATTLE2.TEK and BATTLE3.TEK are not for commercial use either.  Without the files they have only the
first picture.

The coastlines of the globe are from Natural Earth and in the public domain (coastline.txt).
"""
import glob
import math
import os
import random
import struct
import sys

ENTER, LEAVE, ERASE = b'\x1b[?38h', b'\x1b\x03', b'\x1b\x0c'
GS, US = b'\x1d', b'\x1f'
KEY = b'\xff'                                       # galactica.asm waits for a key here
HERE = os.path.dirname(os.path.abspath(__file__))
SHIPS = os.path.join(HERE, 'galactica')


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
    out = b''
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
    return out + b'\x1b8' + GS + p(60, 690) + US


def tektest():
    return (b'\x1b[2J\x1b[HThis is the text screen.  It should look the same after every visit to the 4014.\r\n\r\n'
            b'Shift-Home       shows the other picture, text or 4014\r\n'
            b'Shift-Page Down  erases the 4014 while it is shown\r\n\r\n'
            b'What you type is echoed to the terminal that has the bytes: now the 4014.\r\n'
            b'ESC Ctrl-C leaves the 4014.  ESC 8 9 : or ; picks its character size.\r\n\r\n') + ENTER + ERASE + plot() + b'Type here: '


# ---- tekthru: a page that is stored, and a cube that turns, as pictures to be written through

def dots(*points):
    """a dark vector to the first point, and lines to the others; in dots"""
    return GS + b''.join(addr(round(x * 4), round(y * 4)) for x, y in points)


def label(x, y, t, size=b':'):
    return b'\x1b' + size + dots((x, y)) + US + t


def thru_page(esc):
    out = b'\x1b`' + label(20, 740, b'Beams of the 4014', b'8')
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
                           b'Esc    ' + esc)):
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
    return {'PAGE': ENTER + ERASE + thru_page(b'the text screen') + end, 'CUBES': b''.join(cube(1.5 * i) + end for i in range(60)) + b'\xfe'}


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


def battle():
    scenes = [alert()]
    ships = [ship(n) for n in (43, 45, 56, 58, 60)]
    if all(ships):
        scenes += [chase(*ships[:2]), fleet(*ships[2:])]
    else:
        print('one picture of the battle computer; the ship drawings for the other two are not here', file=sys.stderr)
    return scenes


def galactica():
    scenes = battle()
    out = (b'\x1b[2J\x1b[HThis is the text screen.  It should look the same after every visit to the 4014.\r\n\r\n'
           b'Any key          next picture; while one is drawn: full speed and back\r\n'
           b'Shift-Home       shows the other picture, text or 4014\r\n'
           b'Shift-Page Down  erases the 4014 while it is shown\r\n\r\nAny key starts.\r\n')
    out += KEY + ENTER + b''.join(ERASE + s + KEY for s in scenes) + LEAVE
    assert out.count(KEY) == len(scenes) + 1
    return out


# ---- equations: pictures as lists of paths, and a path is a list of dots (x, y)

def simplify(path, far=.45):
    """without the points that are less than this many dots from the line (Douglas and Peucker)"""
    keep, todo = {0, len(path) - 1}, [(0, len(path) - 1)]
    while todo:
        a, b = todo.pop()
        (x0, y0), (x1, y1) = path[a], path[b]
        d = math.hypot(x1 - x0, y1 - y0)
        best, at = far, None
        for i in range(a + 1, b):
            x, y = path[i][0] - x0, path[i][1] - y0
            q = abs((x1 - x0) * y - (y1 - y0) * x) / d if d > .5 else math.hypot(x, y)
            if q > best:
                best, at = q, i
        if at:
            keep.add(at)
            todo += [(a, at), (at, b)]
    return [path[i] for i in sorted(keep)]


def whole(paths, far=.45):
    """simplified, in whole dots, without what is no line"""
    out = []
    for path in paths:
        q = [(round(x), round(y)) for x, y in simplify(path, far)]
        q = [p for i, p in enumerate(q) if i == 0 or p != q[i - 1]]
        assert all(0 <= x < 1024 and 0 <= y < 780 for x, y in q)
        if len(q) > 1:
            out.append(q)
    return out


def span(a, b, n):
    return [a + (b - a) * i / n for i in range(n + 1)]


def horizon(rows):
    """rows of points from front to back, with the same whole numbers as x: what is not behind the rows before"""
    top, out = {}, []
    for row in rows:
        points = [(x0 + i, y0 + (y1 - y0) * i / (x1 - x0)) for (x0, y0), (x1, y1) in zip(row, row[1:]) for i in range(x1 - x0)]
        seen = []
        for x, y in points + [(None, None)]:
            if x is not None and y > top.get(x, -1):
                top[x] = y
                seen.append((x, y))
            else:
                if len(seen) > 1:
                    out.append(seen)
                seen = []
    return whole(out)


def mesh(f, us, vs, turn, tilt, scale, at, far=.05, accuracy=.45):
    """the lines of a surface f(u, v) -> (x, y, z) that are not behind another part of it, found with a depth for every dot"""
    def view(x, y, z):
        x, y = x * math.cos(turn) - y * math.sin(turn), x * math.sin(turn) + y * math.cos(turn)
        y, z = y * math.cos(tilt) - z * math.sin(tilt), y * math.sin(tilt) + z * math.cos(tilt)
        return at[0] + scale * x, at[1] + scale * z, y
    grid = [[view(*f(u, v)) for v in vs] for u in us]
    depth = [1e9] * (1024 * 780)

    def triangle(a, b, c):
        d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(d) < 1e-9:
            return
        for y in range(max(0, math.ceil(min(a[1], b[1], c[1]))), min(779, math.floor(max(a[1], b[1], c[1]))) + 1):
            for x in range(max(0, math.ceil(min(a[0], b[0], c[0]))), min(1023, math.floor(max(a[0], b[0], c[0]))) + 1):
                s = ((b[1] - c[1]) * (x - c[0]) + (c[0] - b[0]) * (y - c[1])) / d
                t = ((c[1] - a[1]) * (x - c[0]) + (a[0] - c[0]) * (y - c[1])) / d
                if s >= -1e-6 and t >= -1e-6 and s + t <= 1 + 1e-6:
                    i = y * 1024 + x
                    depth[i] = min(depth[i], s * a[2] + t * b[2] + (1 - s - t) * c[2])
    for p, q in zip(grid, grid[1:]):
        for a, b, c, d in zip(p, q, q[1:], p[1:]):
            triangle(a, b, c)
            triangle(a, c, d)

    def visible(x, y, z):
        x, y = round(x), round(y)
        return 1 <= x < 1023 and 1 <= y < 779 and z <= far + max(depth[j * 1024 + i] for i in (x - 1, x, x + 1) for j in (y - 1, y, y + 1))
    out = []
    for row in grid + list(zip(*grid)):
        seen = []
        for a, b in zip(row, row[1:]):
            n = max(1, int(max(abs(b[0] - a[0]), abs(b[1] - a[1])) / 2))
            for i in range(n + 1):
                p = [s + (t - s) * i / n for s, t in zip(a, b)]
                if visible(*p):
                    seen.append(p[:2])
                else:
                    if len(seen) > 1:
                        out.append(seen)
                    seen = []
        if len(seen) > 1:
            out.append(seen)
    return whole(out, accuracy)


def globe(lat=35, lon=-70, r=350, cx=512, cy=372):
    def seen(path):
        out = [[]]
        for a, b in path:
            a, b = math.radians(a - lon), math.radians(b)
            if math.sin(s) * math.sin(b) + math.cos(s) * math.cos(b) * math.cos(a) > 0:
                out[-1].append((cx + r * math.cos(b) * math.sin(a),
                                cy + r * (math.cos(s) * math.sin(b) - math.sin(s) * math.cos(b) * math.cos(a))))
            elif out[-1]:
                out.append([])
        return [p for p in out if len(p) > 1]
    s = math.radians(lat)
    paths = [[(cx + r * math.cos(math.radians(3 * i)), cy + r * math.sin(math.radians(3 * i))) for i in range(121)]]
    for a in range(-180, 180, 15):
        paths += seen([(a, b) for b in range(-75, 76, 3)])
    for b in range(-75, 76, 15):
        paths += seen([(a, b) for a in range(-180, 181, 3)])
    with open(os.path.join(HERE, 'coastline.txt')) as f:
        for line in f:
            if line[0] != '#':
                paths += seen([tuple(int(v) / 10 for v in p.split(',')) for p in line.split()])
    return whole(paths)


def knot():
    """a tube along the knot that goes around a torus three times one way and twice the other"""
    def line(t):
        r = 2 + math.cos(3 * t)
        return r * math.cos(2 * t), r * math.sin(2 * t), 1.15 * math.sin(3 * t)

    def unit(v):
        n = math.sqrt(sum(a * a for a in v))
        return [a / n for a in v]

    def tube(t, v):
        p = line(t)
        along = unit([b - a for a, b in zip(line(t - 1e-3), line(t + 1e-3))])
        m = math.hypot(p[0], p[1])
        out = [p[0] - 2 * p[0] / m, p[1] - 2 * p[1] / m, p[2]]
        k = sum(a * b for a, b in zip(out, along))
        out = unit([a - k * b for a, b in zip(out, along)])
        side = [along[1] * out[2] - along[2] * out[1], along[2] * out[0] - along[0] * out[2], along[0] * out[1] - along[1] * out[0]]
        return [a + .52 * (math.cos(v) * b + math.sin(v) * c) for a, b, c in zip(p, out, side)]
    return mesh(tube, span(0, 2 * math.pi, 132), span(0, 2 * math.pi, 12), .3, .95, 104, (512, 375), .06, .6)


def shell():
    def f(u, v):
        k = math.exp(.16 * u)
        return k * math.cos(u) * (1 + .95 * math.cos(v)), k * math.sin(u) * (1 + .95 * math.cos(v)), -k * 1.9 + .95 * k * math.sin(v)
    return mesh(f, span(-9, 7.2, 110), span(0, 2 * math.pi, 18), 2.5, .35, 64, (470, 640), .06, .6)


def klein():
    def f(u, v):
        r = 4 * (1 - math.cos(u) / 2)
        x = 6 * math.cos(u) * (1 + math.sin(u)) + r * (math.cos(u) * math.cos(v) if u < math.pi else math.cos(v + math.pi))
        return x, r * math.sin(v), 16 * math.sin(u) + (r * math.sin(u) * math.cos(v) if u < math.pi else 0)
    return mesh(f, span(0, 2 * math.pi, 60), span(0, 2 * math.pi, 30), .75, .25, 15, (512, 390), .35)


def breather(a=.4):
    w = math.sqrt(1 - a * a)

    def f(u, v):
        ch, sh = math.cosh(a * u), math.sinh(a * u)
        d = a * ((w * ch) ** 2 + (a * math.sin(w * v)) ** 2)
        return (-u + 2 * w * w * ch * sh / d,
                2 * w * ch * (-w * math.cos(v) * math.cos(w * v) - math.sin(v) * math.sin(w * v)) / d,
                2 * w * ch * (-w * math.sin(v) * math.cos(w * v) + math.cos(v) * math.sin(w * v)) / d)
    return mesh(f, span(-13.2, 13.2, 70), span(-37.4, 37.4, 220), .35, .4, 46, (512, 375), .12)


def enneper():
    def f(u, v):
        return u - u ** 3 / 3 + u * v * v, v - v ** 3 / 3 + v * u * u, u * u - v * v
    return mesh(f, span(-2, 2, 40), span(-2, 2, 40), .65, .45, 42, (512, 390), .12)


def mountain():
    """the Mandelbrot set; the height is the number of steps to get away"""
    def height(a, b):
        x = y = 0
        for n in range(60):
            x, y = x * x - y * y + a, 2 * x * y + b
            if x * x + y * y > 400:
                return 1 - math.exp(-max(0, n + 1 - math.log2(math.log(x * x + y * y) / 2)) / 9)
        return 1
    return horizon([[(62 + 3 * i, 30 + 5 * j + 190 * height(-2.15 + 2.85 * i / 300, -1.25 + 2.5 * j / 99)) for i in range(301)]
                    for j in range(100)])


def dragon():
    turns = []
    for _ in range(13):
        turns += [1] + [-t for t in reversed(turns)]
    x = y = a = 0
    path = [(0, 0)]
    for t in turns + [1]:
        x, y = x + (1, 0, -1, 0)[a], y + (0, 1, 0, -1)[a]
        a = (a + t) % 4
        path.append((x, y))
    left, low = min(x for x, y in path), min(y for x, y in path)
    k = min(960 // (max(x for x, y in path) - left), 700 // (max(y for x, y in path) - low))
    wide = k * (max(x for x, y in path) - left)
    return whole([[(512 - wide // 2 + k * (x - left), 24 + k * (y - low)) for x, y in path]], .1)


def harmonograph():
    """two pendulums for each direction, which slowly come to rest"""
    path = []
    for i in range(14000):
        t = .02 * i
        d = math.exp(-.0075 * t)
        path.append((512 + 245 * d * (math.sin(2 * t + .3) + math.sin(3.003 * t + 1.1)),
                     372 + 180 * d * (math.sin(3 * t) + math.sin(2.004 * t + 1.9))))
    return whole([path[i:i + 401] for i in range(0, len(path) - 1, 400)])


def strokes(paths):
    """for the 4014"""
    return b''.join(GS + b''.join(addr(4 * x, 4 * y) for x, y in p) for p in paths)


def packed(data):
    """a picture for tekdemo.asm: its paths are shorter, and everything else is as it was.

    80h or 81h, x and y of the first dot as words, then for each vector
        after 80h: two signed bytes, how far it goes to the right and up
        after 81h: one byte if it is short, 16 * (right + 8) + up + 8; else 0 and two signed bytes
    or, before x and y as words, a code for a long one: 81h after 80h, 1 after 81h.  The path ends with 80h or 2."""
    out, rest, i = b'', b'', 0
    while i < len(data):
        if data[i] == GS[0]:
            n = i + 1
            while n < len(data) and data[n] >= 32:
                n += 4
            p = [(32 * (data[k + 2] & 31) + (data[k + 3] & 31), 32 * (data[k] & 31) + (data[k + 1] & 31)) for k in range(i + 1, n, 4)]
            if len(p) > 1:
                both = [b'\x80' + struct.pack('<HH', *p[0]), b'\x81' + struct.pack('<HH', *p[0])]
                for (x0, y0), (x, y) in zip(p, p[1:]):
                    far = max(abs(x - x0), abs(y - y0))
                    step = struct.pack('<HH', x, y) if far > 126 else struct.pack('bb', x - x0, y - y0)
                    both[0] += (b'\x81' if far > 126 else b'') + step
                    both[1] += (b'\x01' if far > 126 else b'\x00') + step if far > 7 else bytes([16 * (x - x0 + 8) + y - y0 + 8])
                out += short(rest) + min(both[0] + b'\x80', both[1] + b'\x02', key=len)
                rest = b''
            else:
                rest += data[i:n]
            i = n
        else:
            n = 2 if data[i] == 0x1B else 1
            rest += data[i:i + n]
            i += n
    return out + short(rest)


def title(t):
    return label(8, 752, t, b'8')


GALLERY = ((b'The Earth', globe), (b'A torus knot', knot), (b'A sea shell', shell))
FILES = {'BREATHER': (b'A breather, a surface like a saddle everywhere', breather), 'DRAGON': (b'The dragon curve', dragon),
         'ENNEPER': (b"Enneper's surface", enneper), 'HARMONO': (b'Harmonograph', harmonograph),
         'KLEIN': (b'A Klein bottle', klein),
         'MANDEL': (b'Mandelbrot mountain', mountain),
         'PACIFIC': (b'The Pacific', lambda: globe(0, -160))}


def gallery():
    return [title(t) + strokes(f()) for t, f in GALLERY]


def files(where):
    for name, (t, f) in FILES.items():
        with open(os.path.join(where, name + '.TEK'), 'wb') as out:
            out.write(ERASE + short(title(t) + strokes(f())))
    for i, data in enumerate(battle(), 1):
        with open(os.path.join(where, 'BATTLE%d.TEK' % i), 'wb') as out:
            out.write(ERASE + short(data))


# ---- what tekdemo.asm computes itself: single precision numbers, and the roses

SINGLES = {
    'K_ONE': 1, 'K_HALF': .5, 'K_SIND': math.sin(math.pi / 360), 'K_COSD': math.cos(math.pi / 360),
    'K_ROSE': 350,
    # Lorenz: the three numbers of the equations, the step and half of it, the view, the start
    'K_SIGMA': 10, 'K_RHO': 28, 'K_BETA': 8 / 3, 'K_STEP': .005, 'K_HALFST': .0025,
    'K_LXX': 15.2, 'K_LXY': 4.75, 'K_LYZ': 14, 'K_LX0': 1, 'K_LY0': 1, 'K_LZ0': 20,
    # two waves: the first point, the steps, the two places (between two rows, so that no distance is 0), the height
    'K_WMIN': -11, 'K_WDX': 22 / 180, 'K_WDY': 22 / 61, 'K_WAX': -4, 'K_WAY': -11 + 24.5 * 22 / 61, 'K_WBX': 4,
    'K_WBY': -11 + 38.5 * 22 / 61, 'K_WTURN': 2.1 * 360 / math.pi, 'K_WFADE': .28, 'K_WHIGH': 62, 'K_WRA': 11.3, 'K_WRB': 20.4}
ROSES = ((6, 71), (5, 97), (2, 39), (7, 19), (4, 31), (3, 47))


def singles():
    return {name: struct.pack('<f', v) for name, v in SINGLES.items()}


# ---- tekdemo: all of it, with a menu.  0FFh ends each part

def short(data):
    """without the bytes of addresses that are as they were the last time, which the 4014 remembers"""
    out, last, graph, i = bytearray(), None, False, 0
    while i < len(data):
        b = data[i]
        if graph and b >= 32:
            hy, ly, hx, lx = data[i:i + 4]
            assert [v >> 5 for v in (hy, ly, hx, lx)] == [1, 3, 1, 2]
            if last is None or hy != last[0]:
                out.append(hy)
            if last is None or (ly, hx) != last[1:]:    # a High X needs a Low Y before it
                out.append(ly)
            if last is None or hx != last[2]:
                out.append(hx)
            out.append(lx)
            last = hy, ly, hx
            i += 4
            continue
        graph = b == 0x1D or graph and b not in (0x1F, 0x0D)
        out.append(b)
        i += 1
        if b == 0x1B:
            graph = graph and data[i] != 0x0C
            out.append(data[i])
            i += 1
    return bytes(out)


DIGITS = {'4': [[(3, 0), (3, 7), (0, 2.5), (4, 2.5)]], '1': [[(1, 5.5), (2.5, 7), (2.5, 0)], [(1, 0), (4, 0)]],
          '0': [[(0, 1), (1, 0), (3, 0), (4, 1), (4, 6), (3, 7), (1, 7), (0, 6), (0, 1)]]}


def menu():
    out = b'\x1b`'
    for k in range(8):                                  # eight times, and the nearest one is fat
        if k == 7:
            out += b'\x1bh'
        for i, c in enumerate('4014'):
            for path in DIGITS[c]:
                out += dots(*((290 + 120 * i + 20 * x - 5 * k, 590 + 20 * y - 4 * k) for x, y in path))
    out += b'\x1b`' + label(256, 500, b'TEKDEMO 1.2', b'8') + label(430, 500, b'graphics of the video terminal', b'9')
    for i, (c, name, more) in enumerate((
            (b'1', b'Plot', b'lines of all types, and letters of all sizes'),
            (b'2', b'Beams', b'bold strokes, and a cube that is not stored'),
            (b'3', b'Sketch pad', b'draw with the crosshair, by mouse or keys'),
            (b'4', b'Battle computer', b'ship drawings by Monty McGraw'),
            (b'5', b'Gallery', b'the Earth, a knot and a sea shell'),
            (b'6', b'Equations', b'computed as you watch, with the floating point unit'),
            (b'7', b'Files', b'the pictures in *.TEK, one by one'),
            (b'Space', b'All', b'one after the other, until Esc'),
            (b'Esc', b'Back', b'to CP/M'))):
        y = 446 - 32 * i - 12 * (i > 6)
        out += label(200, y, c, b'8') + label(300, y, name, b'8') + label(530, y, more)
    return out + label(200, 130, b'Shift-Home shows the text screen, and the picture again.') + label(
        200, 108, b'Shift-Page Down erases the picture.') + label(200, 60, b'Your choice: ', b'8')


def sketch():
    return (label(0, 767, b'Sketch pad: move the crosshair with the mouse or the cursor keys (with Shift 10 dots)') + b'\r\n'
            b'left button, L, space: a line to here    middle button, M: a new line begins    right button, R: erase\r\n'
            b'Enter: write the position    Esc: the menu    other keys: write the character')


def tekdemo():
    end = b'\xff'
    parts = {'P_MENU': menu(), 'P_PLOT': plot(), 'P_BEAMS': thru_page(b'the menu'), 'P_SKETCH': sketch()}
    parts = {name: packed(ERASE + data) + end for name, data in parts.items()}
    parts['P_CUBES'] = b''.join(packed(cube(1.5 * i)) + end for i in range(60)) + b'\xfe'
    parts['P_GALLERY'] = b''.join(packed(ERASE + data) + end for data in gallery()) + b'\xfe'
    # n and d as text, d, and the steps of the two angles, in half degrees
    parts['ROSES'] = b''.join(b'N = %d, D = %-3d' % (n, d) + b'\xff' + struct.pack('<HHHH', 2 * d, 2 * n * d % 720, 2, 2 * n)
                              for n, d in ROSES) + b'\xfe'
    parts.update(singles())
    return parts


if sys.argv[1] == 'files':
    files(sys.argv[2])
    sys.exit()
data = {'tekdemo': tekdemo, 'tektest': tektest, 'tekthru': tekthru, 'galactica': galactica}[sys.argv[1]]()
for name, part in data.items() if isinstance(data, dict) else [('STREAM', data)]:
    print(name + ':')
    for i in range(0, len(part), 16):
        print('        DB %s' % ','.join(map(str, part[i:i + 16])))
if not isinstance(data, dict):
    print('LENGTH  EQU $-STREAM')
