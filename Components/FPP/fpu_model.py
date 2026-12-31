#!/usr/bin/env python3
"""Reference model and vector generator for fpu_port (needs fpb_model.py).

Usage: fpu_model.py [count] [seed] > fpu_vectors.txt
       fpu_model.py --selftest      check the model against numpy and Python's
                                    own decimal conversion (needs numpy)
Each line: command nin input status nout result   (hex, first byte = LSB)
"""
import random
import struct
import sys
from decimal import Decimal, ROUND_HALF_UP, localcontext
from fractions import Fraction

import fpb_model

NV, OF, UF, DZ, NX = 16, 8, 4, 2, 1
QNAN = 0x7FC00000


def is_nan(u): return u & 0x7FFFFFFF > 0x7F800000
def is_snan(u): return is_nan(u) and not u & 0x400000
def is_inf(u): return u & 0x7FFFFFFF == 0x7F800000


def value(u):
    """Exact value of a finite fp32; subnormals read as zero."""
    e = u >> 23 & 255
    if e == 0:
        return Fraction(0)
    return (-1) ** (u >> 31) * Fraction(u & 0x7FFFFF | 0x800000) * Fraction(2) ** (e - 150)


def half_even(f):
    return round(f)                      # Fraction.__round__ is ties-to-even


def to_fp32(v, sign=0):
    """Round an exact value to nearest even, flushing tiny results to zero."""
    if v == 0:
        return sign << 31, 0
    s, v = int(v < 0), abs(v)
    e = v.numerator.bit_length() - v.denominator.bit_length()
    if Fraction(2) ** e > v:
        e -= 1
    m = half_even(v / Fraction(2) ** (e - 23))
    exact = m * Fraction(2) ** (e - 23) == v
    if m == 1 << 24:
        m, e = m >> 1, e + 1
    if e > 127:
        return s << 31 | 0x7F800000, OF | NX
    if e < -126:
        return s << 31, UF | NX
    return s << 31 | e + 127 << 23 | m & 0x7FFFFF, 0 if exact else NX


def fp_binary(op, a, b):                 # a = left, b = right
    if is_nan(a) or is_nan(b):
        snan = NV if is_snan(a) or is_snan(b) else 0
        return (2 if op == 5 else QNAN), snan
    sa, sb = a >> 31, b >> 31
    if op == 5:
        inf = lambda u: Fraction(10) ** 40 * (-1) ** (u >> 31) if is_inf(u) else value(u)
        x, y = inf(a), inf(b)
        return (0 if x == y else 1 if x > y else 0xFF), 0
    if op == 2:
        b, sb, op = b ^ 1 << 31, sb ^ 1, 1
    if op == 1:
        if is_inf(a) or is_inf(b):
            if is_inf(a) and is_inf(b) and sa != sb:
                return QNAN, NV
            return (a if is_inf(a) else b), 0
        x, y = value(a), value(b)
        return to_fp32(x + y, sa & sb if x == 0 and y == 0 else 0)
    s = sa ^ sb
    inf = s << 31 | 0x7F800000
    if op == 3:
        if is_inf(a) or is_inf(b):
            other = b if is_inf(a) else a
            return (QNAN, NV) if not is_inf(other) and value(other) == 0 else (inf, 0)
        return to_fp32(value(a) * value(b), s)
    if is_inf(a):
        return (QNAN, NV) if is_inf(b) else (inf, 0)
    if is_inf(b):
        return s << 31, 0
    if value(b) == 0:
        return (QNAN, NV) if value(a) == 0 else (inf, DZ)
    return to_fp32(value(a) / value(b), s)


def fp_to_int(u, nearest):
    if is_nan(u):
        return 0x7FFFFFFF, NV
    lim = 0x80000000 if u >> 31 else 0x7FFFFFFF
    if is_inf(u):
        return lim, NV
    v = value(u)
    i = half_even(v) if nearest else int(v)
    if not -2 ** 31 <= i < 2 ** 31:
        return lim, NV
    return i & 0xFFFFFFFF, 0 if i == v else NX


def bcd_to_fp(b):
    p = 2 * (len(b) - 1)
    s, e, f = fpb_model.unpack(b)
    if e == 0 or f == 0:
        return 0, 0
    return to_fp32((-1) ** s * Fraction(f, 10 ** p) * Fraction(10) ** (e - 64))


def fp_to_bcd(u, p):
    zero = bytes(1 + p // 2)
    if is_nan(u):
        return zero, NV
    if is_inf(u):
        return zero, OF
    v = abs(value(u))
    if v == 0:
        return zero, 0
    e = 0
    while v >= 1:
        v, e = v / 10, e + 1
    while v < Fraction(1, 10):
        v, e = v * 10, e - 1
    f = int(v * 10 ** p + Fraction(1, 2))          # half up
    nx = 0 if f == v * 10 ** p else NX
    if f == 10 ** p:
        f, e = f // 10, e + 1
    return fpb_model.pack(u >> 31, e + 64, f, p), nx


def operate(cmd, data):
    """data = input bytes in transfer order; returns (status, result bytes)."""
    p, op = cmd >> 4 & 14, cmd & 15
    w = lambda i: int.from_bytes(data[i:i + 4], "little")
    le = lambda u: u.to_bytes(4, "little")
    if p and op == 5:
        r, f = bcd_to_fp(data)
        return 0x80 | f, le(r)
    if p and op == 6:
        r, f = fp_to_bcd(w(0), p)
        return 0x80 | f, r
    if cmd >> 4 == 0 and 1 <= op <= 5:
        r, f = fp_binary(op, w(4), w(0))
        return 0x80 | f, le(r)[:1] if op == 5 else le(r)
    if cmd == 6:
        i = w(0)
        r, f = to_fp32(Fraction(i - (1 << 32) if i >> 31 else i))
        return 0x80 | f, le(r)
    if cmd in (7, 8):
        r, f = fp_to_int(w(0), cmd == 7)
        return 0x80 | f, le(r)
    n = 1 + p // 2
    return fpb_model.operate(cmd, data[n:], data[:n])


SPECIAL = [0, 1 << 31, 0x7F800000, 0xFF800000, QNAN, 0xFFC00001, 0x7F800001, 0xFFBFFFFF,
           0x00800000, 0x80800000, 0x007FFFFF, 0x00000001, 0x7F7FFFFF, 0xFF7FFFFF,
           0x3F800000, 0xBF800000, 0x4F000000, 0xCF000000, 0x4EFFFFFF, 0xCF000001,
           0x3F000000, 0x3EFFFFFF, 0x3F000001, 0x3FC00000, 0x40200000, 0xBF000000]


def random_fp(rng, near=None):
    k = rng.random()
    if k < 0.06:
        return rng.choice(SPECIAL)
    man = rng.choice([rng.getrandbits(23), rng.getrandbits(23), rng.getrandbits(4),
                      0x7FFFFF - rng.getrandbits(3), rng.getrandbits(8) << 15])
    if near is not None and k < 0.5:
        e = min(254, max(1, (near >> 23 & 255) + rng.randint(-27, 27) * rng.randint(0, 1)))
        if rng.random() < 0.4:
            man = min(0x7FFFFF, max(0, (near & 0x7FFFFF) + rng.randint(-3, 3)))
    else:
        e = rng.choice([rng.randint(1, 254), rng.randint(110, 145), rng.randint(125, 160)])
    return rng.getrandbits(1) << 31 | e << 23 | man


def random_bcd_for_fp(rng, p):
    k = rng.random()
    if k < 0.35:                          # at or beside a value fp32 can hold
        b, _ = fp_to_bcd(random_fp(rng) & 0x7FFFFFFF, p)
        s, e, f = fpb_model.unpack(b)
        if e:
            f = min(10 ** p - 1, max(10 ** (p - 1), f + rng.randint(-1, 1)))
        return fpb_model.pack(rng.getrandbits(1) if e else 0, e, f, p)
    if k < 0.45:                          # exact ties between two fp32 values
        n = rng.randint(1 << 24, min((1 << 26) - 1, 10 ** p - 1)) if p >= 8 else 5
        d = str(n)
        return fpb_model.pack(rng.getrandbits(1), 64 + len(d), int(d.ljust(p, "0")), p)
    return fpb_model.random_value(rng, p) if k < 0.6 else \
        fpb_model.pack(rng.getrandbits(1), 64 + rng.randint(-39, 41),
                       rng.randint(10 ** (p - 1), 10 ** p - 1), p)


# Hand-checked cases: command, input bytes, status, result bytes
KNOWN = """
01 0000803F 00000040 80 00004040
02 0000803F 00000040 80 0000803F
03 00004040 000000C0 80 0000C0C0
04 00004040 0000803F 81 ABAAAA3E
04 00000000 0000803F 82 0000807F
04 00000000 00000000 90 0000C07F
05 0000803F 00000040 80 01
05 00000040 0000803F 80 FF
05 00000080 00000000 80 00
05 0000C07F 0000803F 80 02
06 FFFFFFFF -        80 000080BF
06 01000001 -        81 0000804B
07 00002040 -        81 02000000
08 0000C0BF -        81 FFFFFFFF
07 0000004F -        90 FFFFFF7F
85 40000000 10       81 CDCCCC3D
86 CDCCCC3D -        81 4000000010
E6 CDCCCC3D -        81 4012901400000010
85 6700000040        89 0000807F
"""


def cases(count, seed):
    for row in KNOWN.strip().split("\n"):
        t = row.replace("-", " ").split()
        c, st, res = int(t[0], 16), int(t[-2], 16), bytes.fromhex(t[-1])
        data = bytes.fromhex("".join(t[1:-2]))
        assert operate(c, data) == (st, res), (row, operate(c, data))
        yield c, data
    rng = random.Random(seed)
    for _ in range(count):
        k = rng.random()
        p = 2 * rng.randint(1, 7)
        le = lambda u: u.to_bytes(4, "little")
        if k < 0.45:
            a = random_fp(rng)
            yield rng.randint(1, 5), le(random_fp(rng, a)) + le(a)
        elif k < 0.52:
            i = rng.choice([rng.getrandbits(32), rng.getrandbits(rng.randint(1, 32)),
                            0x80000000, 0x7FFFFFFF, 0xFFFFFFFF - rng.getrandbits(26)])
            yield 6, le(i)
        elif k < 0.60:
            yield rng.randint(7, 8), le(random_fp(rng))
        elif k < 0.75:
            yield p << 4 | rng.getrandbits(1) << 4 | 5, random_bcd_for_fp(rng, p)
        elif k < 0.90:
            yield p << 4 | rng.getrandbits(1) << 4 | 6, le(random_fp(rng))
        elif k < 0.98:
            l = fpb_model.random_value(rng, p)
            yield p << 4 | rng.randint(1, 4), fpb_model.random_value(rng, p, l) + l
        else:                              # still undefined: zero, no flags
            c = rng.choice([0x00, 0x09, 0x0F, 0x10, 0x15, 0x16, p << 4, p << 4 | 7, p << 4 | 15])
            yield c, rng.randbytes(2 * (1 + (c >> 4 & 14) // 2))


def selftest(n=200000):
    import numpy as np
    rng = random.Random(99)
    f32 = lambda u: np.array([u], dtype=np.uint32).view(np.float32)[0]
    u32 = lambda f: int(np.array([f], dtype=np.float32).view(np.uint32)[0])
    sub = lambda u: u & 0x7F800000 == 0 and u & 0x7FFFFF != 0
    np.seterr(all="ignore")
    checked = 0
    for _ in range(n):
        a = random_fp(rng)
        b = random_fp(rng, a)
        if sub(a) or sub(b):
            continue                        # the host does not flush
        for op, h in ((1, np.add), (2, np.subtract), (3, np.multiply), (4, np.divide)):
            r, _ = fp_binary(op, a, b)
            want = u32(h(f32(a), f32(b)))
            if is_nan(want):
                want = QNAN
            if sub(want) or want & 0x7FFFFFFF == 0x800000:
                continue
            assert r == want, (op, hex(a), hex(b), hex(r), hex(want))
            checked += 1
        i = rng.getrandbits(32)
        assert to_fp32(Fraction(i - (1 << 31)))[0] == u32(np.float32(np.int64(i - (1 << 31))))
        # fp32 -> decimal, against the decimal module; and back, against numpy's parser
        p = 2 * rng.randint(1, 7)
        if value(a) if not is_nan(a) and not is_inf(a) else 0:
            s, e, f = fpb_model.unpack(fp_to_bcd(a, p)[0])
            with localcontext() as ctx:
                ctx.prec, ctx.rounding = p, ROUND_HALF_UP
                d = +Decimal(float(f32(a)))
            assert d == Decimal((s, tuple(map(int, str(f))), e - 64 - p)), (hex(a), p)
        bcd = random_bcd_for_fp(rng, p)
        s, e, f = fpb_model.unpack(bcd)
        if e and f:
            want = u32(np.float32("%s%de%d" % ("-" * s, f, e - 64 - p)))
            if not sub(want) and want & 0x7FFFFFFF not in (0, 0x800000):
                assert bcd_to_fp(bcd)[0] == want, (bcd.hex(), hex(want))
        checked += 3
    print("model agrees with numpy and decimal on about", checked, "results")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
    else:
        count = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
        for c, data in cases(count, int(sys.argv[2]) if len(sys.argv) > 2 else 1):
            st, res = operate(c, data)
            print("%02x %x %032x %02x %x %016x" % (c, len(data), int.from_bytes(data, "little"),
                                                  st, len(res), int.from_bytes(res, "little")))
