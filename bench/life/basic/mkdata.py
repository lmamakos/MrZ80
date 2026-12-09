#!/usr/bin/env python3
"""Write the starting-board DATA lines (9000 onwards) into lifebench.bas.

With a file name, also write a CP/M copy of the program there (CR/LF line
ends and a ^Z), ready for MBASIC; add --compiled for the copy BASCOM takes.
"""
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))
import lifecommon as lc   # noqa: E402

SRC = os.path.join(_HERE, 'lifebench.bas')


def data_lines(first, values):
    return ['%d DATA %s' % (first + i // 16, ','.join(map(str, values[i:i + 16])))
            for i in range(0, len(values), 16)]


def program():
    with open(SRC) as f:
        code = [l for l in f.read().split('\n')
                if l and int(l.split()[0]) < 9000]
    for first, name in ((9000, 'DZ SOUP'), (9200, 'DZ RPENT')):
        w, h, cells = lc.CASES[name]
        code += data_lines(first, sum(lc.row_bytes(cells, w, h), []))
    for first, name in ((9400, 'FP SOUP'), (9500, 'FP RPENT')):
        w, h, cells = lc.CASES[name]
        code += data_lines(first, lc.column_bytes(cells, w))
    return '\n'.join(code) + '\n'


def write_cpm(path, compiled=False):
    text = program()
    if compiled:                 # a compiled program has no CLEAR statement
        text = '\n'.join(l for l in text.split('\n')
                         if not l.startswith('30 CLEAR'))
    with open(path, 'wb') as f:
        f.write(text.replace('\n', '\r\n').encode('ascii') + b'\x1a')


if __name__ == '__main__':
    args = [a for a in sys.argv[1:] if a != '--compiled']
    text = program()
    with open(SRC, 'w') as f:
        f.write(text)
    if args:
        write_cpm(args[0], '--compiled' in sys.argv)
