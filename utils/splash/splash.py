#!/usr/bin/env python3
"""Draw the MrZ80 splash screen for the 320x200 bitmap page.

The picture is a Z-80 in its 40-pin package, seen from above, with pin 1 at the
lower left.  Each trace is colored by the signal on that pin of a real Z-80:
address, data, control, clock or power.

Writes, next to this script or in the directory given as the argument:

  mrz80-splash.bin   65,536 bytes, the on-chip RAM exactly as the display reads it:
                     51 rows of 320 bytes in each 16 KB page, then 64 unused bytes
  mrz80-splash.png   the same pixels in the colors the display shows, at 3x
  cpm/chip.png       the same at 1x, about 3 KB, for MZSHOW under CP/M

Rows 10-189 hold everything that matters, so the 320x180 size shows the picture
centered when the first row is set to 10.

Needs only the Python standard library.
"""
import math
import os
import struct
import sys
import zlib

W, H = 320, 200
MEM_ROWS, PAGE_ROWS, PAGE = 204, 51, 16384


# --- color: RRRGGGBB, expanded as the display does it -------------------------

def expand(c):
    r, g, b = c >> 5, (c >> 2) & 7, c & 3
    return (r << 5 | r << 2 | r >> 1, g << 5 | g << 2 | g >> 1, b * 0x55)


RGB = [expand(c) for c in range(256)]
_nearest = {}


def nearest(rgb):
    key = tuple(int(v + 0.5) for v in rgb)
    if key not in _nearest:
        _nearest[key] = min(range(256), key=lambda c: sum(
            k * (a - b) ** 2 for k, a, b in zip((3, 5, 2), key, RGB[c])))
    return _nearest[key]


def mix(under, over, a):
    """Color number `over` on top of `under` with coverage a (0-1)."""
    if a <= 0:
        return under
    if a >= 1:
        return over
    return nearest([u + (o - u) * a for u, o in zip(RGB[under], RGB[over])])


# --- the picture --------------------------------------------------------------

BOARD, GRID = 0x01, 0x05
img = [[BOARD] * W for _ in range(MEM_ROWS)]


def put(x, y, c, a=1.0):
    if 0 <= x < W and 0 <= y < H:
        img[y][x] = mix(img[y][x], c, a)


def rect(x0, y0, x1, y1, c):
    """Inclusive corners."""
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            put(x, y, c)


def shape(inside, box, color, n=6):
    """Fill the points where inside(x, y); color(x, y) gives each pixel's color."""
    x0, y0, x1, y1 = box
    for y in range(int(y0) - 1, int(y1) + 2):
        for x in range(int(x0) - 1, int(x1) + 2):
            hits = sum(inside(x + (i + .5) / n, y + (j + .5) / n)
                       for i in range(n) for j in range(n))
            if hits:
                put(x, y, color(x, y), hits / (n * n))


def seg_dist(px, py, a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    t = ((px - a[0]) * dx + (py - a[1]) * dy) / ((dx * dx + dy * dy) or 1)
    t = max(0, min(1, t))
    return math.hypot(px - a[0] - t * dx, py - a[1] - t * dy)


def stroke(points, width, c):
    for a, b in zip(points, points[1:]):
        for y in range(min(a[1], b[1]) - 3, max(a[1], b[1]) + 4):
            for x in range(min(a[0], b[0]) - 3, max(a[0], b[0]) + 4):
                put(x, y, c, width / 2 + .5 - seg_dist(x, y, a, b))


# --- pins ---------------------------------------------------------------------

# (edge, core) colors.  Address runs yellow to magenta with the bit number,
# data runs cyan to blue; control runs yellow through green to blue-green.
ADDR = [0xFC, 0xF8, 0xF4, 0xF4, 0xF0, 0xEC, 0xEC, 0xE8,
        0xE8, 0xE4, 0xE4, 0xE1, 0xE1, 0xE2, 0xE2, 0xE3]
DATA = [0x1F, 0x1F, 0x1B, 0x1B, 0x17, 0x17, 0x13, 0x13]
SIGNAL = {'CLK': 0xFF, '+5V': 0xE0, 'GND': 0x92,
          'RFSH': 0xDC, 'M1': 0x9C, 'RESET': 0x5C, 'BUSREQ': 0x1C, 'WAIT': 0x1D,
          'BUSACK': 0x1E, 'WR': 0x1A, 'RD': 0x16,
          'INT': 0x1D, 'NMI': 0x1C, 'HALT': 0x5C, 'MREQ': 0x9C, 'IORQ': 0xDC}
SIGNAL.update({f'A{i}': c for i, c in enumerate(ADDR)})
SIGNAL.update({f'D{i}': c for i, c in enumerate(DATA)})

BOTTOM = ('A11 A12 A13 A14 A15 CLK D4 D3 D5 D6 '         # pins 1-20
          '+5V D2 D7 D0 D1 INT NMI HALT MREQ IORQ').split()
TOP = ('A10 A9 A8 A7 A6 A5 A4 A3 A2 A1 '                 # pins 40-21
       'A0 GND RFSH M1 RESET BUSREQ WAIT BUSACK WR RD').split()

BODY = (13, 65, 306, 134)
PITCH, PIN0 = 14, 27                    # pin centers: 27, 41, ... 293


def draw_pins():
    for row, names in ((0, TOP), (1, BOTTOM)):
        for i, name in enumerate(names):
            x = PIN0 + PITCH * i
            left = i < 10
            depth = i if left else 19 - i           # 0 at the package's ends
            edge = 0 if left else W - 1
            away = -1 if left else 1
            lane = 56 - 5 * depth
            cut = 2 + 3 * depth                     # length of the 45-degree part
            path = [(x, 62), (x, lane + cut), (x + away * cut, lane), (edge + away * 4, lane)]
            if row:
                path = [(px, H - 1 - py) for px, py in path]
            c = SIGNAL[name]
            stroke(path, 3, mix(0x00, c, .62))
            stroke(path, 1, c)
            # the pin itself: tinned metal, lit from above
            y0, y1 = (59, 64) if not row else (135, 140)
            rect(x - 3, y0, x + 3, y1, 0x92)
            rect(x - 2, y0, x + 1, y1, 0xDB)
            rect(x - 1, y0, x - 1, y1, 0xFF)
            rect(x - 3, y1 if row else y0, x + 3, y1 if row else y0, 0x6D)


def draw_body():
    x0, y0, x1, y1 = BODY
    rect(x0, y0, x1, y1, 0x00)
    rect(x0, y0, x1, y0, 0x92)
    rect(x0, y0 + 1, x1, y0 + 1, 0x49)
    rect(x0, y0, x0, y1, 0x6D)
    rect(x1, y0 + 1, x1, y1, 0x49)
    rect(x0, y1, x1, y1, 0x49)
    # the notch that marks the pin 1 end, and the pin 1 dot
    cy = (y0 + y1) / 2 + .5
    shape(lambda x, y: x > x0 and math.hypot(x - x0, y - cy) < 9,
          (x0, cy - 9, x0 + 9, cy + 9), lambda x, y: 0x49)
    shape(lambda x, y: x > x0 and math.hypot(x - x0, y - cy) < 7.5,
          (x0, cy - 9, x0 + 9, cy + 9), lambda x, y: BOARD)
    shape(lambda x, y: math.hypot(x - 23, y - 127) < 2.6, (19, 123, 27, 131),
          lambda x, y: 0x92)


# --- the name -----------------------------------------------------------------

def rrect(x, y, x0, y0, x1, y1, r):
    if not (x0 <= x <= x1 and y0 <= y <= y1):
        return False
    dx = max(x0 + r - x, x - (x1 - r), 0)
    dy = max(y0 + r - y, y - (y1 - r), 0)
    return dx * dx + dy * dy <= r * r


GH, S = 46, 11                                      # letter height, stroke width


def g_M(x, y):                                      # 50 wide
    if not (0 <= x <= 50 and 0 <= y <= GH):
        return False
    if x <= S or x >= 50 - S:
        return True
    d = abs(x - 25)                                 # the V in the middle
    return (14 - d) * 1.75 <= y <= (14 - d) * 1.75 + 17


def g_r(x, y):                                      # 27 wide
    if 0 <= x <= S and 13 <= y <= GH:
        return True
    return (S <= x <= 27 and 13 <= y <= 13 + S + 6
            and not rrect(x, y, S, 13 + S, 45, 60, 6))


def g_Z(x, y):                                      # 44 wide
    if not (0 <= x <= 44 and 0 <= y <= GH):
        return False
    if y <= S or y >= GH - S:
        return True
    t = (y - S) / (GH - 2 * S)
    return 28 - 28 * t <= x <= 44 - 28 * t


def g_8(x, y):                                      # 44 wide
    top = rrect(x, y, 2, 0, 42, 27, 11) and not rrect(x, y, 13, 9.5, 31, 18, 4)
    low = rrect(x, y, 0, 18, 44, GH, 12) and not rrect(x, y, S, 27, 33, 36.5, 4.5)
    hole = rrect(x, y, 13, 9.5, 31, 18, 4) or rrect(x, y, S, 27, 33, 36.5, 4.5)
    return (top or low) and not hole


def g_0(x, y):                                      # 44 wide
    return rrect(x, y, 0, 0, 44, GH, 16) and not rrect(x, y, S, S, 33, GH - S, 6)


COOL = [0xFF, 0xDF, 0x9F, 0x5F, 0x1F, 0x1B, 0x17, 0x13]
HOT = [0xFE, 0xFC, 0xF8, 0xF4, 0xF0, 0xEC, 0xE8, 0xE4]


def draw_name(top):
    glyphs = [(g_M, 50, COOL), (g_r, 27, COOL), (g_Z, 44, HOT), (g_8, 44, HOT), (g_0, 44, HOT)]
    gap = 7
    x = (W - sum(w for _, w, _ in glyphs) - gap * (len(glyphs) - 1) - 3) // 2
    for inside, w, ramp in glyphs:
        shape(lambda px, py: inside(px - x, py - top), (x, top, x + w, top + GH),
              lambda px, py: ramp[max(0, min(7, (py - top) * 8 // GH))])
        x += w + gap + 3 * (inside is g_r)          # the r is open on the right


# --- the marking under the name -----------------------------------------------

FONT = {
    'A': '0E11111F111111', 'E': '1F10101E10101F', 'F': '1F10101E101010',
    'G': '0E11101711110F', 'I': '0E04040404040E', 'M': '111B1515111111',
    'O': '0E11111111110E', 'R': '1E11111E141211',
    'P': '1E11111E101010', 'S': '0F10100E01011E', 'T': '1F040404040404',
    'U': '1111111111110E', 'Y': '11110A04040404', 'Z': '1F01020408101F',
    'e': '00000E111F100E', 'i': '04000C0404040E', 'r': '00001619101010',
    '-': '0000001F000000', '8': '0E11110E11110E', '0': '0E11111111110E',
    ' ': '00000000000000',
}


def draw_text(s, y, c, pitch=7):
    x = (W - (len(s) * pitch - (pitch - 5))) // 2
    for ch in s:
        for j in range(7):
            bits = int(FONT[ch][2 * j:2 * j + 2], 16)
            for i in range(5):
                if bits >> (4 - i) & 1:
                    put(x + i, y + j, c)
        x += pitch


# --- output -------------------------------------------------------------------

def memory_image():
    out = bytearray()
    for page in range(4):
        for row in img[page * PAGE_ROWS:(page + 1) * PAGE_ROWS]:
            out += bytes(row)
        out += bytes(PAGE - PAGE_ROWS * W)
    return bytes(out)


def png(mem, scale):
    """Made from the memory image, so that it shows what the display will.
    The palette holds only the colors in use."""
    rows = bytearray()
    used = sorted({c for y in range(H)
                   for c in mem[y // PAGE_ROWS * PAGE + y % PAGE_ROWS * W:][:W]})
    index = bytes(used.index(c) if c in used else 0 for c in range(256))
    for y in range(H):
        at = y // PAGE_ROWS * PAGE + y % PAGE_ROWS * W
        line = b''.join(bytes([c]) * scale for c in mem[at:at + W].translate(index))
        rows += (b'\0' + line) * scale

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data
                + struct.pack('>I', zlib.crc32(tag + data)))
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', W * scale, H * scale, 8, 3, 0, 0, 0))
            + chunk(b'PLTE', b''.join(bytes(RGB[c]) for c in used))
            + chunk(b'IDAT', zlib.compress(bytes(rows), 9)) + chunk(b'IEND', b''))


def save(out, name, cpm_name):
    """The memory image, the preview and the CP/M file of the picture in img."""
    mem = memory_image()
    os.makedirs(os.path.join(out, 'cpm'), exist_ok=True)
    for file, data in ((f'mrz80-{name}.bin', mem), (f'mrz80-{name}.png', png(mem, 3)),
                       (f'cpm/{cpm_name}.png', png(mem, 1))):
        with open(os.path.join(out, file), 'wb') as f:
            f.write(data)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    for y in range(4, H, 8):                        # a faint grid of board holes
        for x in range(4, W, 8):
            put(x, y, GRID)
    draw_pins()
    draw_body()
    draw_name(71)
    draw_text('Z-80 SYSTEM FOR MiSTer FPGA', 122, 0xB6)
    save(out, 'splash', 'chip')


if __name__ == '__main__':
    main()
