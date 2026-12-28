#!/usr/bin/env python3
"""Alternative MrZ80 splash screens, drawn with the tools in splash.py.

  stripes   the name inside a sweep of six color bands
  die       a stylized chip under the microscope: bond pads, register file, decoder
  panel     a front panel: the registers in lamps, and a row of paddle switches

Usage: variations.py [-o DIR] [name ...]
Writes mrz80-NAME.bin, mrz80-NAME.png and cpm/NAME.png, as splash.py does.
Needs only the Python standard library.
"""
import math
import os
import random
import sys

import splash as s
from splash import H, W, put, rect, shape

s.FONT.update({
    'B': '1E11111E11111E', 'C': '0E11101010110E', 'D': '1E11111111111E',
    'H': '1111111F111111', 'L': '1010101010101F', 'N': '11191513111111',
    'W': '1111111515150A', 'X': '11110A040A1111',
})
GLYPHS = [(s.g_M, 50), (s.g_r, 27), (s.g_Z, 44), (s.g_8, 44), (s.g_0, 44)]
NAME_W = 240                        # at scale 1; the letters are s.GH = 46 high
MARKING = 'Z-80 SYSTEM FOR MiSTer FPGA'


def name(left, top, scale, color):
    """color(glyph number, x, y, fraction of the height)"""
    x = left
    for n, (inside, w) in enumerate(GLYPHS):
        shape(lambda px, py: inside((px - x) / scale, (py - top) / scale),
              (x, top, x + w * scale, top + s.GH * scale),
              lambda px, py: color(n, px, py, max(0, min(.999, (py + .5 - top) / scale / s.GH))))
        x += (w + 7 + 3 * (n == 1)) * scale


def halo(left, top, scale, radius, c):
    """Fill everything within `radius` of the letters."""
    keep = [row[:] for row in s.img]
    for row in s.img:
        row[:] = [0] * W
    name(left, top, scale, lambda *a: 0xFF)
    on = {(x, y) for y in range(H) for x in range(W) if s.img[y][x] not in (0, 0x24, 0x25)}
    for row, old in zip(s.img, keep):
        row[:] = old
    disc = [(i, j) for i in range(-radius, radius + 1) for j in range(-radius, radius + 1)
            if i * i + j * j <= radius * radius + 1]
    for x, y in {(x + i, y + j) for x, y in on for i, j in disc}:
        put(x, y, c)


def text(string, x, y, c, pitch=6):
    for ch in string:
        for j in range(7):
            bits = int(s.FONT[ch][2 * j:2 * j + 2], 16)
            for i in range(5):
                if bits >> (4 - i) & 1:
                    put(x + i, y + j, c)
        x += pitch


# --- stripes ------------------------------------------------------------------

def stripes():
    bands = [0xFC, 0xF0, 0xE4, 0xE2, 0x13, 0x1F]        # inside to outside
    cx, cy, inner, wide = 217, 91, 41, 9
    for y in range(H):
        for x in range(W):
            hits = {}
            for j in range(4):
                for i in range(4):
                    px, py = x + (i + .5) / 4, y + (j + .5) / 4
                    if px < cx:
                        d = py - cy
                    elif py < cy:
                        d = px - cx
                    else:
                        d = math.hypot(px - cx, py - cy)
                    n = math.floor((d - inner) / wide)
                    if 0 <= n < 6:
                        hits[n] = hits.get(n, 0) + 1
            total = [0, 0, 0]
            for n, k in hits.items():
                total = [t + v * k / 16 for t, v in zip(total, s.RGB[bands[n]])]
            s.img[y][x] = s.nearest(total)
    name(9, 48, .99, lambda *a: 0xFF)
    text(MARKING, 9, 106, 0xB6, 8)


# --- die ----------------------------------------------------------------------

def die():
    rnd = random.Random(1976)

    rect(0, 0, W - 1, H - 1, 0x00)
    rect(4, 4, W - 5, H - 5, 0x49)
    rect(5, 5, W - 6, H - 6, 0x00)
    # bond pads and their wires
    for i in range(16):
        x = 14 + i * 19
        for y0, wire in ((8, range(0, 8)), (H - 15, range(H - 8, H))):
            rect(x, y0, x + 8, y0 + 6, 0xF4)
            rect(x + 1, y0 + 1, x + 7, y0 + 5, 0xFD)
            for y in wire:
                put(x + 4, y, 0xFE)
    # power rails
    for y in (18, H - 21):
        rect(8, y, W - 9, y + 2, 0xF0)
        rect(8, y, W - 9, y, 0xFC)
    # instruction decoder: a grid with a transistor at some crossings
    rect(8, 24, 199, 60, 0x40)
    for y in range(25, 60, 3):
        for x in range(9, 199):
            put(x, y, 0x84)
        for x in range(10, 199, 3):
            if rnd.random() < .45:
                rect(x, y, x + 1, y + 1, rnd.choice((0xF0, 0xF8, 0xEC, 0xE4)))
    # timing and control: irregular cells
    rect(203, 24, 311, 60, 0x02)
    for y in range(25, 58, 5):
        x = 204
        while x < 308:
            w = min(rnd.randint(2, 9), 310 - x)
            rect(x, y, x + w, y + 3, rnd.choice((0x43, 0x63, 0x83, 0xC3, 0x0B, 0xE2)))
            x += w + 2
    # the bus that runs behind the name
    rect(8, 63, 311, 133, 0x01)
    for i, y in enumerate(range(65, 133, 4)):
        c = (0x12, 0x0E, 0x16, 0x0A)[i % 4]
        for x in range(8, 312):
            put(x, y, c)
        for _ in range(14):
            x = rnd.randint(9, 308)
            rect(x, y - 1, x + 2, y + 1, 0x1B)
    # register file: 16 bits wide, one row for each register
    rect(8, 137, 171, 176, 0x04)
    for r, y in enumerate(range(138, 175, 3)):
        for b in range(16):
            x = 10 + b * 10
            on = rnd.random() < .5
            rect(x, y, x + 3, y + 1, 0x1C if on else 0x0D)
            rect(x + 5, y, x + 8, y + 1, 0x0D if on else 0x5D)
    # ALU: four bits wide, as in the Z-80
    rect(175, 137, 311, 176, 0x20)
    cell = []
    for y, h in ((0, 5), (7, 3), (12, 8), (22, 3), (27, 8)):        # rows of transistors
        x = 0
        while x < 30:
            w = min(rnd.choice((2, 3, 3, 5, 8)), 31 - x)
            cell.append((x, y, w, h, rnd.choice((0xE1, 0xE2, 0xE8, 0xC1, 0xA2, 0xF1))))
            x += w + 1
    for b in range(4):
        x0 = 177 + b * 34
        for x, y, w, h, c in cell:
            rect(x0 + x, 139 + y, x0 + x + w - 1, 139 + y + h - 1, c)
        for y in (145, 150, 160, 165):                              # wires between them
            rect(x0, y, x0 + 30, y, 0x64)
        for x in (6, 15, 24):
            rect(x0 + x, 139, x0 + x, 173, 0xF9)

    scale = 1.2
    left, top = round((W - NAME_W * scale) / 2), 71
    halo(left, top, scale, 4, 0x00)
    metal = [0xFF, 0xFF, 0xFE, 0xFD, 0xFC, 0xF8, 0xF4, 0xF0]
    name(left, top, scale, lambda n, x, y, f: metal[int(f * 8)])


# --- panel --------------------------------------------------------------------

def panel():
    rect(0, 0, W - 1, H - 1, 0x00)
    rect(0, 0, W - 1, 7, 0x25)
    rect(0, 192, W - 1, H - 1, 0x25)
    # (register, value, lit, unlit)
    rows = [('PC', 0x0100, 0xE4, 0x40), ('SP', 0xDC06, 0xF0, 0x44), ('AF', 0x80D5, 0xFC, 0x48),
            ('BC', 0x1976, 0x9C, 0x28), ('DE', 0x005C, 0x1C, 0x08), ('HL', 0xC3A5, 0x1F, 0x09),
            ('IX', 0x5AA5, 0x13, 0x05), ('IY', 0xFDCB, 0xC3, 0x21)]
    for r, (reg, value, lit, unlit) in enumerate(rows):
        y = 69 + r * 10
        text(reg, 14, y - 3, lit)
        for b in range(16):
            x = 41 + b * 17 + (b // 4) * 2
            on = value >> (15 - b) & 1
            if on:
                for j in range(-6, 7):
                    for i in range(-6, 7):
                        put(x + i, y + j, lit, .42 * max(0, 1 - math.hypot(i, j) / 6.5))
            shape(lambda px, py: math.hypot(px - x - .5, py - y - .5) < 3.6,
                  (x - 4, y - 4, x + 4, y + 4), lambda px, py: lit if on else unlit)
            if on:
                rect(x - 1, y - 1, x, y - 1, 0xFF)
                put(x - 1, y, 0xFF)
    # paddle switches in groups of four; the pattern is C3h 76h
    colors = [(0xE0, 0xE9, 0x60), (0xF0, 0xF9, 0x88), (0x1A, 0x5F, 0x09), (0x0F, 0x57, 0x02)]
    for b in range(16):
        x = 41 + b * 17 + (b // 4) * 2
        face, light, dark = colors[b // 4]
        up = 0xC376 >> (15 - b) & 1
        rect(x - 7, 151, x + 7, 188, 0x49)
        rect(x - 6, 152, x + 6, 187, 0x00)
        if up:
            rect(x - 5, 153, x + 5, 170, face)
            rect(x - 5, 153, x + 5, 154, light)
            rect(x - 5, 171, x + 5, 181, dark)
        else:
            rect(x - 5, 158, x + 5, 168, dark)
            rect(x - 5, 169, x + 5, 186, face)
            rect(x - 5, 169, x + 5, 170, light)
    text('SW', 14, 166, 0xB6)
    cool = [0xFF, 0xDF, 0x9F, 0x5F, 0x1F, 0x1B, 0x17, 0x13]
    hot = [0xFE, 0xFC, 0xF8, 0xF4, 0xF0, 0xEC, 0xE8, 0xE4]
    name(40, 12, 1, lambda n, x, y, f: (cool if n < 2 else hot)[int(f * 8)])


DESIGNS = {'stripes': stripes, 'die': die, 'panel': panel}


def main():
    args = sys.argv[1:]
    out = os.path.dirname(os.path.abspath(__file__))
    if args[:1] == ['-o']:
        out, args = args[1], args[2:]
    for design in args or DESIGNS:
        for row in s.img:
            row[:] = [0] * W
        DESIGNS[design]()
        s.save(out, design, design)


if __name__ == '__main__':
    main()
