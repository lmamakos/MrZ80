#!/usr/bin/env python3
"""Make a CP/M program of North Star BASIC: nsdos.azm or cpmfiles.azm in place of DOS, at 100h, and BASIC.

    mkcom.py BASIC.bin -o PROGRAM.COM --dos nsdos.bin [--origin 0x1000] [--fpu]

With --fpu the program stops if there is no floating point unit.
"""
import argparse

START, NEEDFP = 0x100, 0x144                            # NEEDFP: a byte in both


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('basic', help='nsbasic.azm, assembled for the address --origin with CPMDOS=1')
    ap.add_argument('-o', '--out', required=True)
    ap.add_argument('--fpu', action='store_true')
    ap.add_argument('--dos', required=True)
    ap.add_argument('--origin', type=lambda s: int(s, 0), default=0x1000, help='where BASIC begins')
    a = ap.parse_args()
    with open(a.dos, 'rb') as h:
        dos = h.read()
    with open(a.basic, 'rb') as h:
        basic = h.read()
    assert len(dos) <= a.origin - START, a.dos + ' is too long'
    dos = bytearray(dos.ljust(a.origin - START, b'\0'))
    dos[NEEDFP - START] = a.fpu
    with open(a.out, 'wb') as h:
        h.write(dos + basic)
    print('%s  %d bytes' % (a.out, len(dos) + len(basic)))


if __name__ == '__main__':
    main()
