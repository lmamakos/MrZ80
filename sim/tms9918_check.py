#!/usr/bin/env python3
"""Scenes for sim/tb_tms9918.vhd, and a second TMS9918A, written from TI's data manual, to
compare its pictures with (sim/run_tms9918.sh).

    tms9918_check.py make DIR           writes DIR/NAME.scene for every scene
    tms9918_check.py check DIR          compares DIR/NAME.rgb and DIR/NAME.log
"""
import os
import random
import re
import sys

PALETTE = [0x000000, 0x000000, 0x21C842, 0x5EDC78, 0x5455ED, 0x7D76FC, 0xD4524D, 0x42EBF5,
           0xFC5554, 0xFF7978, 0xD4C154, 0xE6CE80, 0x21B03B, 0xC95BBA, 0xCCCCCC, 0xFFFFFF]
G1, G2, MC, TEXT = 'graphics1', 'graphics2', 'multicolor', 'text'


def scene(mode, seed, size=0, mag=0, irq=0, sprites=32, y=(0, 255), masks=False, on=1):
    rnd = random.Random(seed)
    vram = bytearray(rnd.randrange(256) for _ in range(16384))
    reg = [2 if mode == G2 else 0,
           0x80 | on << 6 | irq << 5 | (mode == TEXT) << 4 | (mode == MC) << 3 | size << 1 | mag,
           rnd.randrange(16), rnd.randrange(256), rnd.randrange(8),
           rnd.randrange(128), rnd.randrange(8), rnd.randrange(256)]
    if mode == G2 and not masks:
        reg[3] |= 0x7F
        reg[4] |= 3
    sat = reg[5] * 128
    for n in range(32):
        yy = 208
        while yy == 208:                    # that would end the list
            yy = rnd.randint(*y) & 255
        vram[(sat + 4 * n) & 0x3FFF] = yy
        vram[(sat + 4 * n + 3) & 0x3FFF] &= 0x8F
    if sprites < 32:
        vram[(sat + 4 * sprites) & 0x3FFF] = 208
    return bytes(reg), bytes(vram)


SCENES = {
    'g1':        scene(G1, 1, sprites=20),
    'g1_16':     scene(G1, 2, size=1, irq=1),
    'g2':        scene(G2, 3, mag=1),
    'g2_masks':  scene(G2, 4, size=1, mag=1, masks=True),
    'multi':     scene(MC, 5, size=1, y=(-31, 40)),
    'text':      scene(TEXT, 6, irq=1),
    'crowd':     scene(G1, 7, y=(90, 100)),
    'top':       scene(G2, 9, size=1, mag=1, y=(-33, -20)),
    'nosprites': scene(G2, 8, sprites=0),
}


def render(reg, vram):
    """The colors (0-15) of 192 lines, and the status bits 6 (fifth sprite), its number, 5."""
    m1, m2, m3 = reg[1] >> 4 & 1, reg[1] >> 3 & 1, reg[0] >> 1 & 1
    back, fore = reg[7] & 15, reg[7] >> 4
    names, colors, pats = (reg[2] & 15) << 10, reg[3] << 6, (reg[4] & 7) << 11
    sat, spats = (reg[5] & 127) << 7, (reg[6] & 7) << 11
    size16, mag = reg[1] >> 1 & 1, reg[1] & 1
    fifth, coincidence, lines = None, False, []
    for y in range(192):
        line = [0] * 256
        if m1:
            line = [back] * 256
            for col in range(40):
                p = vram[pats + vram[names + y // 8 * 40 + col] * 8 + y % 8]
                for i in range(6):
                    if p >> (7 - i) & 1:
                        line[8 + col * 6 + i] = fore
        else:
            for col in range(32):
                name = vram[names + y // 8 * 32 + col]
                if m2:
                    c, p = vram[pats + name * 8 + y // 4 % 8], 0xF0
                elif m3:
                    n = y // 64 << 8 | name
                    c = vram[(reg[3] & 0x80) << 6 | (n << 3 | y % 8) & ((reg[3] & 0x7F) << 6 | 0x3F)]
                    # the low bits of the pattern's number are masked by register 3, too
                    mask = (reg[4] & 3) << 11 | (reg[3] & 0x1F) << 6 | 0x3F
                    p = vram[(reg[4] & 4) << 11 | (n << 3 | y % 8) & mask]
                else:
                    c, p = vram[colors + name // 8], vram[pats + name * 8 + y % 8]
                for i in range(8):
                    line[col * 8 + i] = c >> 4 if p >> (7 - i) & 1 else c & 15
            height = (16 if size16 else 8) << mag
            on_line, taken = [], [0] * 256
            for n in range(32):
                sy, sx, name, attr = vram[sat + 4 * n:sat + 4 * n + 4]
                if sy == 208:
                    break
                row = (y - sy - 1) & 255
                if row >= height:
                    continue
                if len(on_line) == 4:
                    if fifth is None:
                        fifth = n
                    break
                on_line.append(n)
                row >>= mag
                if size16:
                    a = spats + (name & 0xFC) * 8 + row
                    bits = vram[a] << 8 | vram[a + 16]
                else:
                    bits = vram[spats + name * 8 + row] << 8
                for i in range(16 << mag):
                    x = sx - (attr >> 7) * 32 + i
                    if 0 <= x < 256 and bits >> (15 - (i >> mag)) & 1:
                        if taken[x] & 1:
                            coincidence = True
                        taken[x] |= 1
                        if attr & 15 and not taken[x] & 2:
                            taken[x] |= 2
                            line[x] = attr & 15
        lines.append([c or back for c in line])
    return lines, fifth, coincidence


def check(d, name):
    reg, vram = SCENES[name]
    log = open(os.path.join(d, name + '.log')).read()
    if 'PASS: tb_tms9918' not in log:
        return log.strip().splitlines()[-1] if log.strip() else 'no output'
    lines, fifth, coincidence = render(reg, vram)
    rgb = [bytes((p >> 16, p >> 8 & 255, p & 255)) for p in PALETTE]
    border = rgb[reg[7] & 15]
    want = [border * 960] * 78
    for line in lines:
        want += [border * 224 + b''.join(rgb[c] * 2 for c in line) + border * 224] * 2
    want = b''.join(want + [border * 960] * 78)
    got = open(os.path.join(d, name + '.rgb'), 'rb').read()
    if got != want:
        bad = [i for i in range(518400) if got[3 * i:3 * i + 3] != want[3 * i:3 * i + 3]]
        return '%d wrong pixels, first at x %d, y %d of the raster' % (len(bad), bad[0] % 960, bad[0] // 960)
    status = int(re.search(r'STATUS (\d+)', log)[1])
    if bool(status & 0x40) != (fifth is not None) or fifth is not None and status & 31 != fifth:
        return 'status %02X, but the fifth sprite is %s' % (status, fifth)
    if bool(status & 0x20) != coincidence:
        return 'status %02X, but coincidence is %s' % (status, coincidence)
    return None


if __name__ == '__main__':
    what, where = sys.argv[1:3]
    if what == 'make':
        for name, (reg, vram) in SCENES.items():
            with open(os.path.join(where, name + '.scene'), 'wb') as f:
                f.write(reg + vram)
        print(' '.join(SCENES))
    else:
        failed = 0
        for name in SCENES:
            error = check(where, name)
            print('%s: tms9918 %s%s' % ('FAIL' if error else 'PASS', name, ': ' + error if error else ''))
            failed |= error is not None
        sys.exit(failed)
