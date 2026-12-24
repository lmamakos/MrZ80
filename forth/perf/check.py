#!/usr/bin/env python3
"""Test the performance counter words in both Forths.

Scripted counter values, worked out here, go through PERF-START, PERF-STOP,
PERF-LAP and the reports: in CamelFORTH under tools/z80sim.py (the block
library, port $D9), and in Mecrisp-Quintus under tools/qforth.py (perf.fth with
the buffers of the SSP's port; reading the port is replaced, as qemu has no Z80).
The printed tables must be the expected ones in both.
Needs: pip install --user z80; make -C forth/blocks; make -C ssp/fw qemu.
Exit status 1 on any difference.  -v prints the tables.
"""
import os
import random
import re
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Z80Forth, build_kernel          # noqa: E402
from qforth import QForth                          # noqa: E402

NAMES = ('Cache read hits', 'Cache read misses', 'Cache write hits', 'Cache write misses', 'T-states', 'Instructions',
         'I/O reads', 'I/O writes', 'Wait T-states', '50 MHz clocks', 'M1 cycles', 'Interrupts')
TABLE = 0x80100000


def script(rng, big):
    """Counters at the latches for A, B and C, and the result: C - B - (B - A)"""
    a = [rng.randrange(2**rng.randrange(1, big)) for _ in range(12)]
    cost = [rng.randrange(3000) for _ in range(12)]
    n = [rng.choice([0, 1, 255, 256, 65535, 65536, rng.randrange(2**rng.randrange(1, big))]) for _ in range(12)]
    b = [x + y for x, y in zip(a, cost)]
    c = [x + y + z for x, y, z in zip(b, cost, n)]
    if rng.random() < .3:                       # noise: less than the cost was
        k = rng.randrange(12)
        if cost[k]:
            c[k], n[k] = b[k] + rng.randrange(cost[k]), 0
    return [a, b, c], n


def percent(hit, miss):
    """as the words do it: both halved until the sum is below 65536"""
    x, y = hit, hit + miss
    while y >= 65536:
        x, y = x // 2, y // 2
    return '' if not y else ' %d.%d%%' % divmod(1000 * x // y, 10)


def report(n):
    return ['%s %d%s' % (name, n[i], percent(n[i], n[i + 1]) if i in (0, 2) else '') for i, name in enumerate(NAMES)]


def laps(runs):
    return ['%d runs average least most' % len(runs)] + [
        '%s %d %d %d' % (name, sum(r) // len(runs), min(r), max(r)) for name, r in zip(NAMES, zip(*runs))]


def scenario():
    """lines to type, the latched values they read, and what they must print"""
    rng = random.Random(9)
    lines, latched, want = [], [], []
    for big in (8, 20, 33, 50, 62, 63):
        sets, n = script(rng, big)
        lines.append('PERF-START PERF-STOP'); latched += sets; want.append(report(n))
    # everything 0, and the longest numbers
    lines.append('PERF-START PERF-STOP'); latched += [[7] * 12] * 3; want.append(report([0] * 12))
    lines.append('PERF-START PERF-STOP'); latched += [[0] * 12] * 2 + [[2**63 - 1] * 12]
    want.append(report([2**63 - 1] * 12))
    for count, big in ((1, 40), (3, 30), (20, 50)):
        lines.append('PERF-CLEAR'); want.append([])
        runs = []
        for _ in range(count):
            sets, n = script(rng, big)
            runs.append(n); latched += sets
            lines.append('PERF-START PERF-LAP'); want.append([])
        lines.append('.PERF-LAPS'); want.append(laps(runs))
    lines += ['PERF-CLEAR .PERF-LAPS', 'DEPTH .']; want += [['No runs'], ['0']]
    return lines, latched, want


def tidy(text, line):
    rows = [' '.join(r.split()) for r in text.replace('\r', '\n').split('\n')]
    rows = [r for r in rows if r]
    rows = [re.sub(r'(^| )ok\.?$', '', r, flags=re.I).strip() for r in rows]
    if rows and rows[0].upper().startswith(line.upper()):
        rows[0] = rows[0][len(line):].strip()
    return [r for r in rows if r]


def camel(lines, latched):
    f = Z80Forth(build_kernel(), blk=os.path.join(ROOT, 'forth/blocks/forth.blk'))
    for l in ('0 LOAD 1 LOAD', 'blocks', 'perf'):
        text, _ = f.send(l)
    assert 'done' in text, text
    values = iter(latched)
    f.periph.perf_counts = lambda: next(values)
    out = [tidy(f.send(l)[0], l) for l in lines]
    assert next(values, None) is None, 'not all latches used'
    return out


def mecrisp(lines, latched):
    with tempfile.NamedTemporaryFile(suffix='.bin') as t:
        t.write(b''.join((v % 2**64).to_bytes(8, 'little') for s in latched for v in s))
        t.flush()
        q = QForth(loads=[(t.name, TABLE)])
        port = open(os.path.join(ROOT, 'ssp/fw/apps/perf-port.fs')).read().split('$D9 constant')[0]
        src = port.split('\n') + [
            '0 variable tp',
            ': perf-read ( set -- ) 96 0 do tp @ $%X + c@ over i + c! 1 tp +! loop drop ;' % TABLE,
            ': perf-start pf-a perf-read pf-b perf-read ;'] + open(os.path.join(HERE, 'perf.fth')).read().split('\n')
        for l in src:
            if l.strip() and not l.startswith('\\'):
                text, ok = q.line(l)
                assert ok, text
        out = [tidy(q.line(l)[0], l) for l in lines]
        q.close()
    return out


def main():
    lines, latched, want = scenario()
    bad = 0
    with ThreadPoolExecutor() as pool:
        jobs = [(f.__name__, pool.submit(f, lines, latched)) for f in (camel, mecrisp)]
        for name, job in jobs:
            for l, got, exp in zip(lines, job.result(), want):
                if '-v' in sys.argv and got:
                    print(name, l, *got, sep='\n   ')
                if got != exp:
                    bad += 1
                    diff = [(g, e) for g, e in zip(got + [''] * 20, exp + [''] * 20) if g != e][:3]
                    print('%s: %s: %s' % (name, l, '; '.join('%r, expected %r' % d for d in diff)))
    print('perf check: %d lines in 2 Forths, %d errors' % (len(lines), bad))
    sys.exit(bool(bad))


if __name__ == '__main__':
    main()
