#!/usr/bin/env python3
"""Make a CP/M program of North Star BASIC: nsdos.azm in place of DOS, at 100h, and BASIC at 1000h.

    mkcom.py BASIC.bin -o PROGRAM.COM [--fpu] [--dos nsdos.bin]

With --fpu the program stops if there is no floating point unit.
"""
import argparse
import os

START, BASE, NEEDFP = 0x100, 0x1000, 0x144              # NEEDFP: a byte in nsdos.azm


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('basic', help='nsbasic.azm, assembled for 1000h with CPMDOS=1')
    ap.add_argument('-o', '--out', required=True)
    ap.add_argument('--fpu', action='store_true')
    ap.add_argument('--dos', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build', 'nsdos.bin'))
    a = ap.parse_args()
    with open(a.dos, 'rb') as h:
        dos = h.read()
    with open(a.basic, 'rb') as h:
        basic = h.read()
    assert len(dos) <= BASE - START, 'nsdos is too long'
    dos = bytearray(dos.ljust(BASE - START, b'\0'))
    dos[NEEDFP - START] = a.fpu
    with open(a.out, 'wb') as h:
        h.write(dos + basic)
    print('%s  %d bytes' % (a.out, len(dos) + len(basic)))


if __name__ == '__main__':
    main()
