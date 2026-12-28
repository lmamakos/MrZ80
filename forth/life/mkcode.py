#!/usr/bin/env python3
"""Assemble glife.azm and write its routines as Forth blocks of hex.

    mkcode.py SOURCE.azm OUTDIR FIRSTBLOCK LASTBLOCK

Writes OUTDIR/NNN-lifecode.fth, rewritten only if the content changes.  The routines
are MCODE definitions; block FIRSTBLOCK - 1 explains them and defines MCODE, X, and ;MC.
Exits 1 if they do not fit, or if one contains anything but relative jumps.
"""
import os
import subprocess
import sys
import tempfile

NAMES = ('LSUMS', 'LSTEP', 'PFILL')
HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.join(HERE, '..', '..', 'tools')


def assemble(src, org):
    with tempfile.TemporaryDirectory() as d:
        rel, out = os.path.join(d, 'x.rel'), os.path.join(d, 'x.hex')
        for cmd in ([os.path.join(TOOLS, 'um80.sh'), os.path.abspath(src), '-o', rel],
                    [os.path.join(TOOLS, 'ul80.sh'), '-p', '%x' % org, '-x', '-o', out, rel]):
            r = subprocess.run(cmd, capture_output=True, text=True, cwd=d)
            if r.returncode:
                sys.exit('mkcode.py: ' + r.stdout + r.stderr)
        mem = {}
        for line in open(out):
            b = bytes.fromhex(line.strip()[1:])
            if b[3] == 0:
                for i in range(b[0]):
                    mem[(b[1] << 8 | b[2]) + i] = b[4 + i]
        code = bytes(mem.get(a, 0) for a in range(org, max(mem) + 1))
    parts = []
    while code[0] | code[1]:
        n = code[0] | code[1] << 8
        parts.append(code[2:2 + n])
        code = code[2 + n:]
    return parts


def main():
    src, outdir, first, last = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
    parts = assemble(src, 0)
    if len(parts) != len(NAMES) or parts != assemble(src, 0x4321):
        sys.exit('mkcode.py: the routines are not what NAMES says, or not relocatable')
    lines = []
    for name, code in zip(NAMES, parts):
        lines.append('MCODE %s   \\ %d bytes' % (name, len(code)))
        text = code.hex().upper()
        lines += ['X, ' + text[i:i + 60] for i in range(0, len(text), 60)]
        lines.append(';MC')
    head = '( %d GLIFE - machine code, made from forth/life/glife.azm )'
    n = first
    while lines:
        if n > last:
            sys.exit('mkcode.py: the code does not fit in blocks %d to %d' % (first, last))
        text = '\n'.join([head % n] + lines[:15]) + '\n'
        lines = lines[15:]
        path = os.path.join(outdir, '%d-lifecode.fth' % n)
        if not os.path.exists(path) or open(path).read() != text:
            with open(path, 'w') as f:
                f.write(text)
        n += 1
    if n <= last:
        sys.exit('mkcode.py: block %d is not needed; change LASTBLOCK' % n)


if __name__ == '__main__':
    main()
