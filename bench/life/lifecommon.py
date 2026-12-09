"""Definition of the Life benchmark, shared by every target's checker.

Four cases, the same for every target: two boards (64x64 torus on the
Dazzler, 32x8 torus on the front panel LEDs), each from a dense random soup
and from an R-pentomino at the centre.  Every case runs GENS generations of
B3/S23.  This module is the reference: the starting boards, the stepped
boards, and the bytes each display must hold afterwards.

A board is a set of live (x, y) cells.
"""

GENS = 10                    # generations per timed run
SEED = 1234                  # soup seed (16-bit xorshift)

DZ_W, DZ_H, DZ_SOUP = 64, 64, 1200
FP_W, FP_H, FP_SOUP = 32, 8, 64

RPENT = [(1, 0), (2, 0), (0, 1), (1, 1), (1, 2)]

# Dazzler: x4 resolution, 512-byte buffer, monochrome white, 64x64.
DZ_FORMAT = 0x4F
DZ_BYTES = 512


def rndx(x):
    x ^= (x << 7) & 0xFFFF
    x ^= x >> 9
    x ^= (x << 8) & 0xFFFF
    return 1 if x == 0 else x


def soup(w, h, count, seed=SEED):
    """`count` distinct cells by rejection sampling: x first, then y."""
    rnd, cells = seed, set()
    while len(cells) < count:
        rnd = rndx(rnd)
        x = rnd & (w - 1)
        rnd = rndx(rnd)
        y = rnd & (h - 1)
        cells.add((x, y))
    return cells


def rpent(w, h):
    return {(w // 2 + dx, h // 2 + dy) for dx, dy in RPENT}


# name -> (width, height, starting cells); the order every target runs them in
CASES = {
    'DZ SOUP': (DZ_W, DZ_H, soup(DZ_W, DZ_H, DZ_SOUP)),
    'DZ RPENT': (DZ_W, DZ_H, rpent(DZ_W, DZ_H)),
    'FP SOUP': (FP_W, FP_H, soup(FP_W, FP_H, FP_SOUP)),
    'FP RPENT': (FP_W, FP_H, rpent(FP_W, FP_H)),
}


def step(cells, w, h):
    n = {}
    for x, y in cells:
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if dx or dy:
                    k = ((x + dx) % w, (y + dy) % h)
                    n[k] = n.get(k, 0) + 1
    return {k for k, v in n.items() if v == 3 or (v == 2 and k in cells)}


def run(name, gens=GENS):
    w, h, cells = CASES[name]
    for _ in range(gens):
        cells = step(cells, w, h)
    return cells


def window(cells):
    """The 512 Dazzler window bytes for a 64x64 board.

    A byte covers 4 cells wide by 2 tall: D0 D1 D4 D5 on the top row,
    D2 D3 D6 D7 on the bottom row.
    """
    win = [0] * DZ_BYTES
    for x, y in cells:
        bit = (0, 1, 4, 5)[x & 3] + (2 if y & 1 else 0)
        win[(y >> 1) * 16 + (x >> 2)] |= 1 << bit
    return win


def leds(cells):
    """The 256 front panel framebuffer bits (LED index y*32+x)."""
    fb = [0] * 256
    for x, y in cells:
        fb[y * FP_W + x] = 1
    return fb


def row_bytes(cells, w, h):
    """h rows of w/8 bytes, bit 0 = leftmost cell."""
    rows = [[0] * (w // 8) for _ in range(h)]
    for x, y in cells:
        rows[y][x >> 3] |= 1 << (x & 7)
    return rows


def column_bytes(cells, w):
    """w column bytes of an 8-row board, bit 0 = top row."""
    cols = [0] * w
    for x, y in cells:
        cols[x] |= 1 << y
    return cols
