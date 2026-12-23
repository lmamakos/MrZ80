#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compare frames drawn by vt_render (tb_vt_picture, GHDL) with the same screens
drawn here from the font files and vtmodel.py, pixel by pixel.

  test_picture.py WORKDIR [SCENE...]    frames are also left there as .png files
"""
import concurrent.futures
import os
import struct
import subprocess
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, '..', '..', 'tools')]
import vt_font                                                      # noqa: E402
from vtmodel import Model                                           # noqa: E402

ANSI = ('000000 AA0000 00AA00 AA5500 0000AA AA00AA 00AAAA AAAAAA '
        '555555 FF5555 55FF55 FFFF55 5555FF FF55FF 55FFFF FFFFFF').split()
PALETTE = [tuple(bytes.fromhex(c)) for c in ANSI]
PALETTE += [(r, g, b) for r in (0, 95, 135, 175, 215, 255) for g in (0, 95, 135, 175, 215, 255)
            for b in (0, 95, 135, 175, 215, 255)]
PALETTE += [(v, v, v) for v in range(8, 248, 10)]

SAMPLER = (
    '┌ CP437 ┐'.encode('cp437') + b'\r\n'
    + bytes(range(32, 127)) + bytes(range(128, 256)) + b'\r\n'
    + b'\x1b[1mbold\x1b[0m \x1b[2mdim\x1b[0m \x1b[3mitalic Wjg\x1b[0m \x1b[4munderline\x1b[0m '
    + b'\x1b[21mdouble\x1b[0m \x1b[7mreverse\x1b[0m \x1b[8mconceal\x1b[0m \x1b[9mstrike\x1b[0m '
    + b'\x1b[1;2;3;4;7;9;33;44mall\x1b[0m \x1b[5mblink\x1b[0m\r\n'
    + b''.join(b'\x1b[%dm%x' % (30 + i % 8 + 60 * (i // 8), i) for i in range(16)) + b'\x1b[0m'
    + b''.join(b'\x1b[%dm%x' % (40 + i % 8 + 60 * (i // 8), i) for i in range(16)) + b'\x1b[0m\r\n'
    + b''.join(b'\x1b[48;5;%dm ' % i for i in range(256)) + b'\x1b[0m\r\n'
    + '╔═╦═╗\r\n║ ║ ║\r\n╠═╬═╣\r\n╚═╩═╝ ░▒▓█▄▌▐▀ ├─┼─┤'.encode('cp437') + b'\r\n'
    # the characters that CP437 does not have
    + b'\x1b%G' + ''.join(vt_font.glyph_list()[256:]).encode() + b'\x1b%@\r\n')

LOOKS = (b'Wjg \x1b[3mitalic\x1b[0m \x1b[4munder\x1b[0m \x1b[21mdbl\x1b[0m \x1b[9mstrike\x1b[0m '
         + '░▒┼═╬'.encode('cp437') + b' \x1b[7;1;33mrev\x1b[0m')
DOUBLE = (b'single ' + LOOKS + b'\r\n\x1b#6' + LOOKS + b'\r\n\x1b#3' + LOOKS + b'\r\n\x1b#4' + LOOKS
          + b'\r\nsingle ' + LOOKS + b'\r\n\x1b#4' + LOOKS + b'\r\n\x1b#3\r\n')

#        name       stream                                    default foreground, blink frames
SCENES = [
    ('80x25', SAMPLER + b'\x1b[25;80HZ\x1b[12;5H', 7, 30),
    ('132x27', b'\x1b[8;27;132t' + SAMPLER + b'\x1b[27;132HZ\x1b[1;1H\x1b[2 q', 7, 30),
    ('reverse', b'\x1b[24t\x1b[?5h' + SAMPLER + b'\x1b[24;80H\x1b[6 q', 2, 30),
    ('132x25', b'\x1b[?3h' + SAMPLER + b'\x1b[25;132HZ\x1b[6 q', 7, 30),
    ('double', DOUBLE + b'\x1b[7;3H', 7, 30),
    ('double132', b'\x1b[8;24;132t' + DOUBLE + b'\x1b[24H\x1b#6end\x1b[3;66H\x1b[2 q', 7, 30),
    ('dblbar', b'\x1b[27t' + DOUBLE + b'\x1b[3;2H\x1b[6 q', 2, 30),
    ('blink', b'\x1b[5mblinking\x1b[0m steady', 7, 1),
]


def expected(m, def_fg, phase):
    """The frame as 540 lines of 960 (r, g, b)"""
    w = 12 if m.cols == 80 else 7
    fonts = FONTS[w]
    x0, y0 = (960 - w * m.cols) // 2, (540 - 20 * m.rows) // 2
    img = [[(0, 0, 0)] * 960 for _ in range(540)]
    for r, row in enumerate(m.scr):
        zoom = 2 if row.size else 1
        for c, cell in enumerate(row[:m.cols // zoom]):
            flag = lambda b: bool(cell >> b & 1)
            fg = def_fg if flag(26) else cell >> 10 & 255
            bg = 0 if flag(27) else cell >> 18 & 255
            if flag(28) and fg < 8:
                fg += 8
            fg, bg = PALETTE[fg], PALETTE[bg]
            if flag(29):
                fg = tuple(v // 2 for v in fg)
            cursor = m.show and (r, c) == (m.y, m.x) and (phase or not m.blink)
            if flag(34) ^ m.rev ^ (cursor and m.shape == 1):
                fg, bg = bg, fg
            for line in range(20):
                ln = {2: line // 2, 3: 10 + line // 2}.get(row.size, line)
                bits = [fonts[cell & 511][ln] >> (w - 1 - x) & 1 for x in range(w)]
                if flag(30):
                    s = 2 if ln < 5 else 1 if ln < 10 else -1 if ln > 14 else 0
                    bits = [bits[x - s] if 0 <= x - s < w else 0 for x in range(w)]
                if (flag(31) and ln in ((17, 18) if w == 12 else (17,))
                        or flag(32) and ln in (17, 19) or flag(36) and ln == 10):
                    bits = [1] * w
                if flag(35) or flag(33) and not phase:
                    bits = [0] * w
                if cursor and m.shape == 0 and line >= 18:
                    bits = [1] * w
                if cursor and m.shape == 2:
                    bits[:2 if w == 12 else 1] = [1] * (2 if w == 12 else 1)
                img[y0 + r * 20 + line][x0 + c * w * zoom:x0 + (c + 1) * w * zoom] = [
                    fg if b else bg for b in bits for _ in range(zoom)]
    return img


def write_png(path, img):
    raw = b''.join(b'\0' + bytes(v for px in line for v in px) for line in img)
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 960, 540, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def scene(args):
    work, (name, stream, def_fg, blink) = args
    path = os.path.join(work, 'picture_' + name)
    with open(path + '.in', 'w') as f:
        f.writelines('%d\n' % b for b in stream)
    r = subprocess.run(['ghdl', '-r', '--std=08', '--workdir=' + work, 'tb_vt_picture',
                        '-gSCRIPT=' + path + '.in', '-gDUMP=' + path + '.out', '-gDEF_FG=%d' % def_fg,
                        '-gBLINK=%d' % blink, '--assert-level=failure', '--ieee-asserts=disable'],
                       capture_output=True, text=True, cwd=work)
    if r.returncode:
        return name, 'simulation failed: ' + (r.stdout + r.stderr)[-400:]
    got = []
    for line in open(path + '.out'):
        b = bytes.fromhex(line)
        got.append(list(zip(b[::3], b[1::3], b[2::3])))
    write_png(path + '.png', got)
    m = Model()
    m.feed(stream)
    # with a period of one frame, the captured frame is one where blinking things are off
    want = expected(m, def_fg, phase=blink > 1)
    diff = [(y, x) for y in range(540) for x in range(960) if got[y][x] != want[y][x]]
    if not diff:
        return name, ''
    y, x = diff[0]
    return name, ('%d pixels differ, first at line %d, pixel %d: %r, expected %r'
                  % (len(diff), y, x, got[y][x], want[y][x]))


FONTS = vt_font.build()[1]


def main():
    work = os.path.abspath(sys.argv[1])
    scenes = [s for s in SCENES if not sys.argv[2:] or s[0] in sys.argv[2:]]
    failed = False
    with concurrent.futures.ProcessPoolExecutor(5) as pool:
        for name, err in pool.map(scene, [(work, s) for s in scenes]):
            print('picture %-9s %s' % (name, err or 'OK'))
            failed |= bool(err)
    sys.exit(failed)


if __name__ == '__main__':
    main()
