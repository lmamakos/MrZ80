#!/usr/bin/env python3
"""Reference model and vector generator for fpb_core.

The model uses exact rational arithmetic and shares no code or structure with
the RTL.  Usage: fpb_model.py [count] [seed] > vectors.txt
Each line: command right left status result   (values in hex, byte 0 = LSB)
"""
import random
import sys
from fractions import Fraction

ADD, SUB, MUL, DIV = 1, 2, 3, 4


def unpack(b):
    return b[0] >> 7, b[0] & 0x7F, int(b[:0:-1].hex() or "0")


def pack(sign, exp, frac, p):
    return bytes([sign << 7 | exp]) + bytes.fromhex("%0*d" % (p, frac))[::-1]


def operate(cmd, left, right):
    """Return (status, result bytes).  Operand bytes are in transfer order."""
    p, oper = (cmd >> 4) & 14, cmd & 15
    zero = bytes(1 + p // 2)
    if p == 0 or oper not in (ADD, SUB, MUL, DIV):
        return 0x80, zero                                   # UN-1, UN-3
    lz, rz = left[0] & 0x7F == 0, right[0] & 0x7F == 0      # UN-4
    if oper == DIV and rz:
        return 0x82, zero                                   # AR-6
    if (lz and rz) or (oper >= MUL and (lz or rz)):
        return 0x80, zero
    ls, le, lf = (0, 0, 0) if lz else unpack(left)
    rs, re, rf = (0, 0, 0) if rz else unpack(right)
    if oper == SUB:
        rs ^= 1                                             # AR-4
    if oper in (ADD, SUB):
        # Fractions as integers with one extra digit, aligned by truncation (AR-2)
        exp = max(le, re)
        a, b = lf * 10 // 10 ** (exp - le), rf * 10 // 10 ** (exp - re)
        v = (-a if ls else a) + (-b if rs else b)
        sign, mag = int(v < 0), Fraction(abs(v), 10 ** (p + 1))
    elif oper == MUL:
        sign, exp, mag = ls ^ rs, le + re - 64, Fraction(lf * rf, 10 ** (2 * p))
    else:
        sign, exp, mag = ls ^ rs, le - re + 64, Fraction(lf, rf)
    if mag == 0:
        return 0x80, zero
    while mag >= 1:
        mag, exp = mag / 10, exp + 1
    while mag < Fraction(1, 10):
        mag, exp = mag * 10, exp - 1
    frac = int(mag * 10 ** p + Fraction(1, 2))              # AR-9
    if frac == 10 ** p:
        frac, exp = frac // 10, exp + 1
    if exp > 127:
        return 0x88, zero                                   # AR-10
    if exp < 1:
        return 0x84, zero
    return 0x80, pack(sign, exp, frac, p)


# The table in the specification: command, right, left, status, result
SPEC = """
84 4100000030 4100000020 80 4067666666
41 467856     433412     80 467956
42 461155     466755     80 440056
61 3A000050   40999999   80 41000010
22 4059       4210       80 4195
63 40573412   40000011   80 3F035813
63 41000030   C1000020   80 C1000060
62 41000010   00000000   80 C1000010
62 41000010   41000010   80 00000000
63 7F000050   7F000050   88 00000000
63 01000010   01000010   84 00000000
64 00000000   41000010   82 00000000
20 4110       4110       80 0000
"""


def random_value(rng, p, near=None):
    kind = rng.random()
    if kind < 0.03:
        junk = rng.random() < 0.5            # EXP = 0 is zero whatever follows (UN-4)
        return pack(rng.randint(0, 1), 0, rng.randint(1, 10 ** p - 1) if junk else 0, p)
    lo, hi = 10 ** (p - 1), 10 ** p - 1
    if near and kind < 0.45:                 # close exponents: cancellation, alignment
        s, e, f = unpack(near)
        exp = min(127, max(1, e + rng.randint(-p - 2, p + 2) * rng.randint(0, 1)))
        frac = min(hi, max(lo, f + rng.choice([0, 1, -1, rng.randint(-99, 99)])))
    else:
        exp = rng.choice([rng.randint(1, 127), rng.randint(58, 70), 1, 127])
        frac = rng.choice([rng.randint(lo, hi), rng.randint(lo, hi), hi, lo, 5 * lo,
                           rng.randint(10, 99) * 10 ** (p - 2)])
    return pack(rng.randint(0, 1), exp, frac, p)


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    line = lambda c, r, l, s, v: print("%02x %016x %016x %02x %016x" % (
        c, *(int.from_bytes(b, "little") for b in (r, l)), s, int.from_bytes(v, "little")))
    for row in SPEC.split("\n"):
        if row:
            c, r, l, s, v = (bytes.fromhex(t) for t in row.split())
            assert operate(c[0], l, r) == (s[0], v), row     # hand values vs model
            line(c[0], r, l, s[0], v)
    for i in range(count):
        p, oper = 2 * rng.randint(1, 7), rng.randint(1, 4)
        if rng.random() < 0.02:                              # UN-1, UN-2, UN-3
            cmd = rng.randint(0, 255)
        else:
            cmd = p << 4 | oper
        p = (cmd >> 4) & 14
        l = random_value(rng, p) if p else bytes([rng.randint(0, 255)])
        r = random_value(rng, p, l) if p else bytes([rng.randint(0, 255)])
        line(cmd, r, l, *operate(cmd, l, r))


if __name__ == "__main__":
    main()
