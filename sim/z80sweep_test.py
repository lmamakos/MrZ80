#!/usr/bin/env python3
"""z80sweep_test.py - broad T80 instruction sweep against a reference Z-80.

Executes nearly every instruction that neither transfers control nor does
I/O, each from two or three register, flag and data states, and compares the
complete result: AF, BC, DE, HL, IX, IY, SP, the alternate register set and
16 bytes of memory around the operands.  Covered:

- the unprefixed opcodes and the whole CB page
- ED 40h-BFh, including the undocumented mirrors and NOPs
- DD and FD in front of every one of the unprefixed opcodes, including the
  IXH/IXL/IYH/IYL forms and prefixes that have no effect

Flag F is all 0, all 1 and (third state) random on entry; everything else is
random from a fixed seed, so every run executes the same cases.  Registers
used as pointers point into the compared memory.

Left out: jumps, calls, returns, RST, HALT, DI/EI, IN/OUT and block I/O, and
the core's custom ED opcodes.  sim/z80ref_test.py covers DD/FD CB, block I/O,
interrupted repeats and the interrupt mode.  Instruction timing is not
compared.  The reference takes flags 5/3 of SCF/CCF from A alone, as T80 does,
so the sweep says nothing about how a Zilog part sets them.

One difference is expected: T80 has no MEMPTR, so BIT b,(HL) leaves flags 5
and 3 at 0.  Those eight opcodes must do exactly that, and match the reference
in everything else.

The cases are split into independent payloads which run in parallel, one GHDL
process per CPU core less two.  sim/run_z80sweep.sh analyses the testbench
(sim/tb_z80ref.vhd) and runs this.  Exits 1 on any difference or hang.

Usage: sim/z80sweep_test.py WORKDIR     (WORKDIR holds the analysed tb_z80ref)
"""
import os
import random
import sys
from concurrent.futures import ThreadPoolExecutor

from z80ref_test import assemble, reference, t80

# control transfer, HALT, DI/EI, I/O and the prefixes themselves
SKIP = {0x10, 0x18, 0x20, 0x28, 0x30, 0x38, 0x76, 0xC3, 0xC9, 0xCB, 0xCD, 0xD3, 0xDB,
        0xDD, 0xE9, 0xED, 0xF3, 0xFB, 0xFD}
SKIP |= {op for op in range(0xC0, 0x100) if op & 7 in (0, 2, 4, 7)}     # RET/JP/CALL cc, RST
IMM8 = {op for op in range(0x100) if op & 0xC7 in (0x06, 0xC6)}         # LD r,n and ALU A,n
IMM16 = {0x01, 0x11, 0x21, 0x31, 0x22, 0x2A, 0x32, 0x3A}
MEM_HL = {0x34, 0x35, 0x36} | {op for op in range(0x40, 0xC0)           # (HL), or (IX+d)
                               if op != 0x76 and (op & 7 == 6 or op & 0xF8 == 0x70)}
ED_SKIP = {op for op in range(0x40, 0x80) if op & 7 in (0, 1, 5)}       # IN, OUT, RETN/RETI
ED_SKIP |= {op for op in range(0xA0, 0xC0) if op & 7 in (2, 3)}         # block I/O
ED_SKIP |= {0x90, 0x91, 0x92}                                           # custom opcodes
ED_IMM16 = {op for op in range(0x40, 0x80) if op & 7 == 3}
NN = [0x0E, 0xC0]                       # C00Eh, inside the compared memory
BIT_HL = {'CB %02X' % op for op in range(0x46, 0x80, 8)}

BATCH = 128
REC = 64                                # record size; the last byte is the case index
SIZE = 38                               # bytes of result in a record
NAMES = ['F', 'A', 'C', 'B', 'E', 'D', 'L', 'H', 'IXl', 'IXh', 'IYl', 'IYh', 'SPl', 'SPh',
         "F'", "A'", "C'", "B'", "E'", "D'", "L'", "H'"] + ['m%X' % i for i in range(16)]


def make_cases():
    """(name, code bytes, main registers, alternate registers, data) per case."""
    rnd = random.Random(1234)
    cases = []

    def add(name, code, states, bc=None, de=None):
        for k in range(states):
            r = [rnd.randrange(256) for _ in range(6)]                  # F A C B E D
            r[0] = (0x00, 0xFF, r[0])[k]
            if bc is not None:
                r[2:4] = bc & 0xFF, bc >> 8
            if de is not None:
                r[4:6] = de & 0xFF, de >> 8
            # HL=C005h IX=C006h IY=C008h: different operands inside the data
            cases.append((name, code, r + [0x05, 0xC0, 0x06, 0xC0, 0x08, 0xC0],
                          [rnd.randrange(256) for _ in range(8)],
                          [rnd.randrange(256) for _ in range(16)]))

    def operands(op, disp):
        return disp + ([0x5A] if op in IMM8 else []) + (NN if op in IMM16 else [])

    def pointers(op):                   # LD (BC)/(DE),A and back: use the data area
        return dict(bc=0xC00B if op in (0x02, 0x0A) else None,
                    de=0xC00A if op in (0x12, 0x1A) else None)

    plain = [op for op in range(256) if op not in SKIP]
    for op in plain:
        add('%02X' % op, [op] + operands(op, []), 3, **pointers(op))
    for op in range(256):
        add('CB %02X' % op, [0xCB, op], 2)
    for op in range(0x40, 0xC0):
        if op not in ED_SKIP:
            block = op >= 0xA0 and op & 4 == 0          # up to 3 bytes, C005h to C00Ah
            add('ED %02X' % op, [0xED, op] + (NN if op in ED_IMM16 else []), 3,
                **(dict(bc=3, de=0xC00A) if block else {}))
    for pfx in (0xDD, 0xFD):
        for op in plain:
            add('%02X %02X' % (pfx, op),
                [pfx, op] + operands(op, [0x01] if op in MEM_HL else []), 2,
                **pointers(op))
    return cases


def payload(batch):
    db = lambda vals: '\tDB ' + ','.join('0%02Xh' % v for v in vals)
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tdi', '\tjp start']
    for j, (_, _, regs, alt, data) in enumerate(batch):
        out += ['T%d:' % j, db(data), db(alt), db(regs)]
    out += ['start:']
    for j, (_, code, _, _, _) in enumerate(batch):
        r = 0x8000 + REC * j
        out += ['\t' + l for l in (
            'ld sp,0F000h', 'ld hl,T%d' % j, 'ld de,0C000h', 'ld bc,16', 'ldir',
            'ld sp,T%d+16' % j, 'pop af', 'pop bc', 'pop de', 'pop hl', "ex af,af'", 'exx',
            'pop af', 'pop bc', 'pop de', 'pop hl', 'pop ix', 'pop iy',
            'ld sp,0C00Ch')]
        out += [db(code)]
        out += ['\t' + l for l in (
            'ld (0%04Xh),sp' % (r + 12), 'ld sp,0%04Xh' % (r + 12),
            'push iy', 'push ix', 'push hl', 'push de', 'push bc', 'push af',
            "ex af,af'", 'exx', 'ld sp,0%04Xh' % (r + 22),
            'push hl', 'push de', 'push bc', 'push af',
            'ld sp,0F000h', 'ld hl,0C000h', 'ld de,0%04Xh' % (r + 22), 'ld bc,16', 'ldir',
            'ld a,%d' % j, 'ld (0%04Xh),a' % (r + REC - 1))]
    out += ['\thalt', '\tEND']
    return '\n'.join(out) + '\n'


def run_batch(work, n, batch):
    """Run one payload on both CPUs; return a list of (name, difference)."""
    b = assemble(work, 'sweep%02d' % n, payload(batch))
    assert os.path.getsize(b) < 0x7F00, 'payload overlaps the results area'
    ref = reference(b)
    got, note = t80(work, b, maxclk=500000)
    if 'halted after' not in note:
        return [('payload %d (%s to %s)' % (n, batch[0][0], batch[-1][0]), note or 'no result')]
    bad = []
    for j, (name, _, regs, _, _) in enumerate(batch):
        a, g = bytearray(ref[REC * j:REC * j + REC]), got[REC * j:REC * j + REC]
        if a[REC - 1] != j or g[REC - 1] != j:
            bad.append((name, 'no result record'))
            continue
        if name in BIT_HL:
            a[0] &= ~0x28               # expected: flags 5 and 3 are 0
        if a[:SIZE] != g[:SIZE]:
            bad.append((name, 'F in %02X: ' % regs[0] + ', '.join(
                '%s ref %02X t80 %02X' % (NAMES[k], a[k], g[k])
                for k in range(SIZE) if a[k] != g[k])))
    return bad


def main():
    work = sys.argv[1]
    cases = make_cases()
    batches = [cases[i:i + BATCH] for i in range(0, len(cases), BATCH)]
    with ThreadPoolExecutor(max(1, (os.cpu_count() or 1) - 2)) as pool:
        results = pool.map(lambda nb: run_batch(work, *nb), enumerate(batches))
        bad = [d for r in results for d in r]
    for name, diff in bad[:40]:
        print('  %-8s %s' % (name, diff))
    ops = len({c[0] for c in cases})
    if bad:
        print('z80sweep: FAIL, %d differences in %d opcodes (%d cases, %d opcodes run)' % (
            len(bad), len({n for n, _ in bad}), len(cases), ops))
    else:
        print('z80sweep: PASS, all %d cases (%d opcodes) match' % (len(cases), ops))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
