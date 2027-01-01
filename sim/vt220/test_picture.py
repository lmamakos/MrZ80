#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compare frames drawn by vt_render (tb_vt_picture, GHDL) with the same screens
drawn here from the font files and vtmodel.py, pixel by pixel; and frames of
vt_display (tb_vt_display) with its title line and indicators.

  test_picture.py WORKDIR [--jobs N] [SCENE...]    frames are also left there as .png files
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

WHOLE = ('80x25', '132x27')             # their second frame is recorded: see tb_vt_picture.vhd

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
    for r, row in enumerate(m.shown):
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
            cursor = m.show and not m.view and (r, c) == (m.y, m.x) and (phase or not m.blink)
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
                        '-gBLINK=%d' % blink, '-gSKIP=%d' % (name in WHOLE), '--assert-level=failure', '--ieee-asserts=disable'],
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

# ---- vt_display: page shown (0 Z-80, 1 Dazzler, 2 SSP monitor, 3 bitmap,
# 4 a bitmap that covers the title line, 5 the TMS9918A, 6 the 4014), title line on, OSD rows,
# streams to the two terminals
TITLES = b'\x1b]2;Own title \xc4\xc4 Wjg\x07\x1b]1976;' + b'Life, generation 123 ' * 4 + b'\x07'
DISPLAY = [
    ('title', 0, 1, 0, TITLES + SAMPLER, b'monitor'),
    ('title24w', 0, 1, 1, TITLES + b'\x1b[?3h\x1b[?5h\x1b#6' + SAMPLER + b'\x1b[H', b''),
    ('title26', 0, 1, 2, b'\x1b#3top\x1b[26;80HZ', b''),
    ('titledz', 1, 1, 0, TITLES + b'hidden', b''),
    ('titlessp', 2, 1, 0, TITLES + b'hidden', b'monitor'),
    ('titlessp2', 2, 1, 0, b'', b'\x1b]0;Paused\x1b\\monitor'),
    # Shift Page Up, on both screens
    ('back', 0, 1, 0, TITLES + SAMPLER + b'\r\n\x1b#6wide' * 20 + b'\x1b[33m\r\nend', b'', 1),
    ('backssp', 2, 1, 0, b'', b''.join(b'\r\n%d' % i for i in range(30)), 1),
    ('backoff', 0, 0, 0, SAMPLER + b'\r\n1' * 20, b'', 2),
    ('notitle', 0, 0, 2, TITLES + SAMPLER, b''),
    ('notitledz', 1, 0, 0, TITLES, b''),
    ('titlebm', 3, 1, 0, TITLES + b'\r\n1' * 40, b'', 1),     # scrolled back, unseen
    ('notitlebm', 3, 0, 0, TITLES, b''),
    ('fullbm', 4, 1, 0, TITLES, b''),
    ('titletms', 5, 1, 0, TITLES, b''),
    ('titletek', 6, 1, 0, TITLES + b'\r\n1' * 40, b'', 1),    # scrolled back, unseen
    ('notitletek', 6, 0, 0, TITLES, b''),
]
BACK, INK, DAZZLER, BITMAP = (0x30,) * 3, (0xD0,) * 3, (0x12, 0x34, 0x56), (0x9A, 0xBC, 0xDE)
TEK = (0x21, 0x43, 0x65)
UNUSED = (5, 14)                        # indicators the bench leaves unassigned


def lamp_errors(got):
    """The indicators, from the description in 16.3: indicator n has level 17 n."""
    for n in range(16):
        x0 = 954 - 12 * (n + 1) - 6 * (n // 4)
        code = round((255 * 17 * n) ** .5)
        lit = [d + (f - d) * code / 256 for d, f in ((0x50, 0xFF), (0x10, 0x38), (0x10, 0x20))]
        for y in range(20):
            for x in range(x0, x0 + 12):
                px = got[y][x]
                dist = ((x + .5 - x0 - 6) ** 2 + (y + .5 - 10) ** 2) ** .5
                if n in UNUSED or dist > 5.6:
                    bad = px != BACK
                elif dist < 4.2:
                    bad = any(abs(a - b) > 1.5 for a, b in zip(px, lit))
                else:
                    bad = not all(min(b, v) - 1.5 <= a <= max(b, v) + 1.5 for a, b, v in zip(px, BACK, lit))
                if bad:
                    yield 'indicator %d, line %d, pixel %d: %r' % (n, y, x, px)


def display_scene(args):
    work, (name, page, on, rows, z80, ssp, *back) = args
    path = os.path.join(work, 'picture_' + name)
    with open(path + '.in', 'w') as f:
        f.writelines('%d\n' % b for b in list(z80) + [256 + b for b in ssp] + [512] * sum(back))
    r = subprocess.run(['ghdl', '-r', '--std=08', '--workdir=' + work, 'tb_vt_display',
                        '-gSCRIPT=' + path + '.in', '-gDUMP=' + path + '.out', '-gPAGE=%d' % page,
                        '-gTITLE=%d' % on, '-gROWS=%d' % rows, '--assert-level=failure', '--ieee-asserts=disable'],
                       capture_output=True, text=True, cwd=work)
    if r.returncode:
        return name, 'simulation failed: ' + (r.stdout + r.stderr)[-400:]
    got = []
    for line in open(path + '.out'):
        b = bytes.fromhex(line)
        got.append(list(zip(b[::3], b[1::3], b[2::3])))
    write_png(path + '.png', got)
    models = [Model(), Model(True)]
    for m, stream in zip(models, (z80, ssp)):
        m.cfg = (0, rows, 0, 0, on)
        m.reset()
        m.feed(stream)
    m = models[page == 2]
    for _ in range(sum(back)):
        m.key(5, 5, 's')
    if page not in (0, 2):
        want = [[{1: DAZZLER, 6: TEK}.get(page, BITMAP)] * 960 for _ in range(540)]
    else:
        want = expected(m, 2 if page == 2 else 7, True)
        if on and m.rows != 24:         # 25 and 26 rows begin right below the title line
            blank = [[(0, 0, 0)] * 960] * 540
            top = (540 - 20 * m.rows) // 2
            want = (blank[:20] + want[top:top + 20 * m.rows] + blank)[:540]
    if on and page != 4:
        text = (models[0].titles + models[1].titles[:1] + [[]] * 4)[page]
        if page in (0, 2) and m.view:
            text = list(b'Scrolled back %3d line%s' % (m.view, b's' * (m.view > 1)))
        text = text or list((b'Z-80 Terminal', b'Dazzler', b'SSP Monitor', b'Graphics',
                              b'', b'TMS9918A', b'Tektronix 4014')[page])
        cells = ([32] + text + [32] * 80)[:80]
        for y in range(20):
            want[y] = [INK if FONTS[12][c][y] >> (11 - x) & 1 else BACK for c in cells for x in range(12)]
            want[y][744:] = got[y][744:]        # checked by lamp_errors
        bad = list(lamp_errors(got))
        if bad:
            return name, '%d indicator pixels are wrong, first %s' % (len(bad), bad[0])
        # between the lamps, and beside them
        gaps = [x for x in range(744, 960) if not any(
            954 - 12 * (n + 1) - 6 * (n // 4) <= x < 954 - 12 * n - 6 * (n // 4) for n in range(16))]
        if len(gaps) != 24 or any(got[y][x] != BACK for y in range(20) for x in gaps):
            return name, 'the gaps between the indicators are wrong'
    diff = [(y, x) for y in range(540) for x in range(960) if got[y][x] != want[y][x]]
    if not diff:
        return name, ''
    y, x = diff[0]
    return name, ('%d pixels differ, first at line %d, pixel %d: %r, expected %r'
                  % (len(diff), y, x, got[y][x], want[y][x]))


def main():
    args, at_once = sys.argv[1:], 5
    if '--jobs' in args:
        i = args.index('--jobs')
        at_once = int(args[i + 1])
        del args[i:i + 2]
    work = os.path.abspath(args[0])
    scenes = [s for s in SCENES if not args[1:] or s[0] in args[1:]]
    display = [s for s in DISPLAY if not args[1:] or s[0] in args[1:]]
    failed = False
    with concurrent.futures.ProcessPoolExecutor(at_once) as pool:
        results = [pool.submit(scene, (work, s)) for s in scenes]
        results += [pool.submit(display_scene, (work, s)) for s in display]
        for name, err in (r.result() for r in results):
            print('picture %-9s %s' % (name, err or 'OK'))
            failed |= bool(err)
    sys.exit(failed)


if __name__ == '__main__':
    main()
