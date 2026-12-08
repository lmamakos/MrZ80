#!/usr/bin/env python3
"""Emulator regression for the LIFE benchmark blocks (forth/blocks 56-63).

Usage:  bench/life/forth/lifebench_check.py   (run `make -C forth/blocks` first)

Loads 50-63 into the stock kernel under tools/z80sim.py, then checks the
benchmark words against a Python reference Life:

  - pattern planting on the 64x64 Dazzler board (bit-plane words, the
    kernel's W@ is the board-INDEX word `i -- w` from block 51, not a
    standard word fetch) and the monochrome window bytes (white nybble
    pairs from PAIRM),
  - LBRUN timing: the BenchTimer model reports a sane us/gen and the
    blinker's period-2 behaviour survives the timed run,
  - FPSTEP (32x8 torus, byte-per-cell) against the reference for several
    patterns and generation counts, including the front-panel framebuffer
    mirror (read back through the simulator's $A0-$A7 model),
  - FP-SOUP (seed 1234) plant count and 3 timed generations,
  - LB-SUITE / FP-SUITE end-to-end with LBN=1.

All RAM inspection goes through Forth C@ (address-based), so the same
checks apply on hardware; only the front-panel framebuffer state, which
lives in I/O registers rather than RAM, is read from the simulator's
peripheral model.

Kernel quirks this checker works around (all verified against the sources
in forth/*.azm):
  - numbers precede the word that consumes them (`1 PATTERN`, not
    `PATTERN 1`);
  - `."` with an all-space string wedges the parser - the suites use SPACE;
  - BEGIN...WHILE...REPEAT leaves the pre-loop stack value (PLANTL DROPs
    it, like SPARK/RUN in the game blocks);
  - DO...LOOP's limit is exclusive (`8 1 DO` runs I=1..7);
  - 50 63 THRU needs ~700M T-states in the simulator, so settle() gets a
    high limit;
  - UM/MOD is 32/16->16; block 61's UD/ gives the full 32-bit quotient.
"""
import os
import re
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))  # bench/life/forth -> repo
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Z80Forth, build_kernel   # noqa: E402

ERR = re.compile(r'\S+\?\s*$|\n\S+\?( |$)', re.M)

f = Z80Forth(build_kernel(), blk=os.path.join(ROOT, 'forth/blocks/forth.blk'))
_settle = f.settle
f.settle = lambda: _settle(limit=100000)
fails = []


def sendraw(c, strict=True):
    """Send a line, record failures, return (text, ok)."""
    t, ok = f.send(c)
    err = (not ok) or (c not in t) or (
        strict and bool(ERR.search(t[t.index(c) + len(c):])))
    if err:
        print('FAIL on [%s]: %r' % (c, t[-160:]))
        fails.append(c)
    return t, not err


def send(c, strict=True, quiet=False):
    t, ok = sendraw(c, strict)
    if ok and not quiet:
        body = t.split(c, 1)[-1].strip()
        print('  %-24s %s' % (c[:24], body[:90]))
    return ok


def check(name, got, want):
    ok = got == want
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL got=%r want=%r' % (got, want)))
    if not ok:
        fails.append(name)


def checkrange(name, got, lo, hi):
    ok = got is not None and lo <= got <= hi
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL got=%r range=[%d,%d]' % (got, lo, hi)))
    if not ok:
        fails.append(name)


def val(c):
    """First integer printed after the echoed command (C@-based readers)."""
    t, ok = sendraw(c)
    if not ok:
        return None
    m = re.search(r'(-?\d+)', t.split(c, 1)[-1])
    return int(m.group(1)) if m else None


def vals(c):
    """All integers printed after the echoed command."""
    t, ok = sendraw(c)
    if not ok:
        return []
    return [int(x) for x in re.findall(r'-?\d+', t.split(c, 1)[-1])]


def depth0(what):
    check('data stack clean after %s' % what, val('DEPTH .'), 0)


# --- Python reference Life ------------------------------------------------
def step64(board):
    """64x64 torus step on a set of (x, y)."""
    n = {}
    for (x, y) in board:
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                if dx or dy:
                    k = ((x + dx) & 63, (y + dy) & 63)
                    n[k] = n.get(k, 0) + 1
    return {k for k, v in n.items() if v == 3 or (v == 2 and k in board)}


def step32(b, w=32, h=8):
    """32x8 torus step on a 256-byte bytearray (1 = alive)."""
    nb = bytearray(len(b))
    for y in range(h):
        for x in range(w):
            n = 0
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if dx or dy:
                        n += b[((y + dy) % h) * w + (x + dx) % w]
            nb[y * w + x] = 1 if (n == 3 or (n == 2 and b[y * w + x])) else 0
    return nb


def board_cells(words):
    """Live (x, y) cells from 256 board words (word i: row i>>2, cols 16*(i&3)+b)."""
    live = set()
    for i, w in enumerate(words):
        for b in range(16):
            if w >> b & 1:
                live.add((((i & 3) << 4) + b, i >> 2))
    return live


# --- load ------------------------------------------------------------------
for c in ['0 LOAD', '1 LOAD', 'blocks']:
    assert send(c, strict=False, quiet=True), c
send('50 63 THRU', quiet=True)
send('DECIMAL', quiet=True)
# C@-based inspection helpers (see module docstring)
send(': WNC ( off -- ) WIN + C@ . ;', quiet=True)
send(': FPDUMP ( -- ) 256 0 DO I FBC @ + C@ . LOOP ;', quiet=True)
send(': ALLW ( -- ) 256 0 DO I W@ . LOOP ;', quiet=True)

# --- division words used by the report -------------------------------------
send(': umt 12345 0 100 UM/MOD . . ;', quiet=True)
check('UM/MOD 12345/100 -> "123 45" (quot on TOS)', vals('umt')[:2], [123, 45])
send(': udt2 33920 30 3 UD/ . . ;', quiet=True)   # ud=2000000 /3 = 666666
check('UD/ 2000000/3 -> (qh=10 ql=11306)', vals('udt2')[:2], [10, 11306])

# --- Dazzler board: blinker plant + monochrome window ----------------------
send('DZ-INIT', quiet=True)
send('1 PATTERN', quiet=True)
check('PATTERN 1: board word 130 = 7', val('130 W@ .'), 7)
check('window byte 1536 = $FF (both cells white)', val('1536 WNC') & 0xFF, 0xFF)
check('window byte 1537 = $0F (one cell white)', val('1537 WNC') & 0xFF, 0x0F)
check('window byte 1538 = 0', val('1538 WNC') & 0xFF, 0)
check('window byte 0 = 0', val('0 WNC') & 0xFF, 0)
depth0('1 PATTERN')

# --- LBRUN timing + blinker period 2 ---------------------------------------
t, ok = sendraw('2 LBRUN')
m = re.search(r'(\d+) us total, (\d+) ms total, (\d+) us/gen', t)
if m:
    tot, ms, per = int(m.group(1)), int(m.group(2)), int(m.group(3))
    checkrange('LBRUN us/gen plausible [300k, 3M]', per, 300000, 3000000)
    check('LBRUN total = 2 x per-gen (truncation ok)', abs(tot - 2 * per) <= 2, True)
    check('LBRUN ms total consistent', abs(ms * 1000 - tot) < 2000, True)
else:
    check('LBRUN timing line parsed', t[-120:], 'has us total/ms total/us gen')
check('blinker period 2: word 130 = 7 after 2 gens', val('130 W@ .'), 7)
depth0('2 LBRUN')

# --- glider: plant, then 4 generations = +1,+1 ------------------------------
send('4 PATTERN', quiet=True)
check('glider word 130 = 2', val('130 W@ .'), 2)
check('glider word 134 = 4', val('134 W@ .'), 4)
check('glider word 138 = 7', val('138 W@ .'), 7)
depth0('4 PATTERN')
send('4 RUN', quiet=True)
check('glider+4: word 134 = 4', val('134 W@ .'), 4)
check('glider+4: word 138 = 8', val('138 W@ .'), 8)
check('glider+4: word 142 = 14', val('142 W@ .'), 14)
depth0('4 RUN')

# --- guard, toad, remaining patterns ---------------------------------------
t, ok = sendraw('8 PATTERN')
check('8 PATTERN -> "bad pattern"', 'bad pattern' in t, True)
depth0('8 PATTERN')
send('2 PATTERN', quiet=True)
check('toad word 130 = 14', val('130 W@ .'), 14)
check('toad word 134 = 7', val('134 W@ .'), 7)
send('2 RUN', quiet=True)
check('toad period 2: word 130 = 14 again', val('130 W@ .'), 14)
depth0('toad')
for n in (3, 5, 7):
    t, ok = sendraw('%d PATTERN' % n)
    check('%d PATTERN loads' % n, ok and 'bad pattern' not in t, True)
    check('%d PATTERN: word 130 nonzero' % n, (val('130 W@ .') or 0) != 0, True)
    depth0('%d PATTERN' % n)

# pulsar: 48 cells, period 3 (whole board stable over 3 generations)
send('6 PATTERN', quiet=True)
before = vals('ALLW')
check('pulsar: 48 live cells', sum(bin(w & 0xFFFF).count('1') for w in before), 48)
send('3 RUN', quiet=True)
check('pulsar period 3: board stable after 3 gens', vals('ALLW'), before)
depth0('pulsar')

# --- front panel: plant, FPSTEP vs reference, framebuffer mirror ------------
send('FP-INIT', quiet=True)
send('1 FP-PATTERN', quiet=True)
check('FP blinker cells (16,4)(17,4)(18,4)',
      [i for i, b in enumerate(vals('FPDUMP')) if b], [144, 145, 146])
check('FP framebuffer mirrors board after plant',
      [i for i, v in enumerate(f.periph.fp_fb) if v], [144, 145, 146])
depth0('1 FP-PATTERN')

for pat, gens in [(1, 2), (1, 1), (2, 3), (4, 8), (7, 5), (5, 6)]:
    send('FP-INIT', quiet=True)
    send('%d FP-PATTERN' % pat, quiet=True)
    b0 = bytearray(vals('FPDUMP'))
    for _ in range(gens):
        send('FPSTEP', quiet=True)
    got = bytearray(vals('FPDUMP'))
    ref = b0
    for _ in range(gens):
        ref = step32(ref)
    check('FP pattern %d after %d gens == reference' % (pat, gens),
          list(got), list(ref))
    check('FP pattern %d: framebuffer mirrors board' % pat,
          [i for i, v in enumerate(f.periph.fp_fb) if v],
          [i for i, v in enumerate(got) if v])

# --- FP soup ----------------------------------------------------------------
send('1234 SEED 64 FP-SOUP', quiet=True)
b0 = bytearray(vals('FPDUMP'))
check('FP-SOUP 64 plants exactly 64 cells', sum(1 for x in b0 if x), 64)
depth0('FP-SOUP')
t, ok = sendraw('3 FP-RUN')
m = re.search(r'(\d+) us/gen', t)
checkrange('FP-RUN us/gen plausible [2k, 500k]',
           int(m.group(1)) if m else None, 2000, 500000)
ref = b0
for _ in range(3):
    ref = step32(ref)
check('FP soup after 3 gens == reference',
      bytearray(vals('FPDUMP')), ref)

# --- suites end-to-end ------------------------------------------------------
send('1 LBN !', quiet=True)
t, ok = sendraw('LB-SUITE')
check('LB-SUITE: 8 timed runs (patterns 1-7 + soup)',
      len(re.findall(r'us/gen', t)), 8)
check('LB-SUITE: all us/gen positive',
      all(int(g) > 100000 for g in re.findall(r'(\d+) us/gen', t)), True)
t, ok = sendraw('FP-SUITE')
check('FP-SUITE: 7 timed runs (patterns 1-5,7 + soup)',
      len(re.findall(r'us/gen', t)), 7)
depth0('FP-SUITE')

print()
if fails:
    sys.exit('FAILED: ' + ' | '.join(fails))
print('ALL TESTS PASS')