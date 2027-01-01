#!/usr/bin/env python3
"""Make CP/M programs of North Star BASIC, from a disk image of North Star DOS.

    mknsbasic.py IMAGE.NSI -o DIR [--dos nsdos.bin]
    mknsbasic.py --join fpbasic.bin -o FPBASIC.COM      (assembled from fpbasic.azm)

IMAGE is a double density system disk "DOS/BASIC 2.1.1", which has release 5.5 of BASIC in
eight versions, all starting at 1000h.  Of each it makes a .COM: nsdos.azm in place of DOS,
then BASIC with these changes:

- RND(-1) takes its seed from nsdos.azm.  BASIC waits for the disk controller there.
- In the versions for the floating point board, the routine that passes the operands by the
  board's memory addresses uses the ports DAh and DBh of the MrZ80 (doc/FLOATING_POINT.md).

The 8-digit FPBASIC of the disk becomes FPDISK.COM, for the tests: FPBASIC.COM is made from
fpbasic.azm, with --join.
"""
import argparse
import os
import re

BASE, NEEDFP, SEED = 0x1000, 0x144, 0x141
PROGRAMS = {'BASIC': 'NSBASIC', 'BASIC10': 'NSBAS10', 'BASIC12': 'NSBAS12', 'BASIC14': 'NSBAS14',
            'FPBASIC': 'FPDISK', 'FPBAS10': 'FPBAS10', 'FPBAS12': 'FPBAS12', 'FPBAS14': 'FPBAS14'}
hx = bytes.fromhex


def directory(image):
    """{name: contents} of the files in a double density image."""
    files = {}
    for i in range(0, 2048, 16):
        e = image[i:i + 16]
        name = bytes(c & 127 for c in e[:8]).decode('latin1').rstrip()
        start, length = e[8] | e[9] << 8, e[10] | e[11] << 8
        if name and length:
            files[name] = image[512 * start:512 * (start + length)]
    return files


def replace(code, pattern, new):
    """Put new(match) in place of the only match of pattern, filled up with NOPs."""
    found = list(re.finditer(pattern, code, re.S))
    if len(found) != 1:
        raise SystemExit('this is not the BASIC I know: %d matches of %r' % (len(found), pattern))
    m = found[0]
    b = new(m)
    room = m.end() - m.start()
    assert len(b) <= room, (len(b), room)
    code[m.start():m.end()] = b + bytes(room - len(b))


def seed(m):
    return hx('CD') + SEED.to_bytes(2, 'little') + hx('18%02X' % (m.end() - m.start() - 5))


def board(m):
    """A = command, DE = the last byte of the right operand, BC = of the left one and the result.
    The original gives Z and no error for a division by zero, because it tests a bit it has
    just masked out; this one reports it."""
    n = m['right'].count(0x1A)
    b = m['cell'] + hx('D3DB D3DA C5 626B 01DA%02X EDBB 23 EB' % n)     # restart, command, right
    b += hx('E1 E5 06%02X EDBB' % n)                                    # left
    b += hx('DBDA B7 F2') + (BASE + m.start() + len(b)).to_bytes(2, 'little')   # wait
    b += hx('E1 06%02X EDBA 23 444D' % n)                               # result
    b += hx('CB5F C2') + m['ov'] + hx('E602 C2') + m['dz'] + hx('C9')
    return b


def ports(code):
    # at the start BASIC writes the number of the board's page into its code
    replace(code, rb'\x3A\x21\x10(\x32..){3}\x3A\xFE\xEF(?=\x3E\x25)', lambda m: hx('D3DB'))
    replace(code, rb'(?P<cell>\x21..\x77)\xC5\xF3\x3A\xFE\xEF\x7E(?P<right>(\x1A\x1B)+\x1A)(\x0A\x0B)+\x0A\xC1'
                  rb'\x21\xFD\xEF\x7E\xB7\xF2..\xF5(\x7E\x02\x0B)+\x7E\x02\x3A\x2B\x01\xB7\xF2..\xFB\xF1\xEE\x80\xC8'
                  rb'\xE6\x08\xC2(?P<ov>..)\xE6\x02\xC2(?P<dz>..)\xC9', board)
    if re.search(rb'[\xFD\xFE]\xEF', code[0x2400:0x2500]):
        raise SystemExit('the board is used in another place, too')


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('image', help='the disk image; with --join, BASIC assembled for 1000h')
    ap.add_argument('-o', '--out', required=True, help='directory for the .COM files; with --join, the .COM file')
    ap.add_argument('--join', action='store_true', help='only join nsdos.azm and a BASIC for the floating point unit')
    ap.add_argument('--dos', default=os.path.join(here, 'build', 'nsdos.bin'))
    a = ap.parse_args()
    with open(a.dos, 'rb') as h:
        dos = h.read()
    assert len(dos) <= BASE - 0x100
    with open(a.image, 'rb') as h:
        image = h.read()
    if a.join:
        head = bytearray(dos.ljust(BASE - 0x100, b'\0'))
        head[NEEDFP - 0x100] = 1
        with open(a.out, 'wb') as h:
            h.write(head + image)
        print('%s  %d bytes' % (a.out, len(head) + len(image)))
        return
    files = directory(image)
    os.makedirs(a.out, exist_ok=True)
    for name, com in PROGRAMS.items():
        if name not in files or not files[name].startswith(hx('AFC30510')):
            raise SystemExit('%s: no %s for address 1000h in it' % (a.image, name))
        code = bytearray(files[name])
        replace(code, rb'\x3A\x3A\x01\xC6\x03\x57\x1E\x30\x21\x00\x00\x1A\xE6\x0F\x47\x23\x1A\xE6\x0F\xB8\xCA..', seed)
        head = bytearray(dos.ljust(BASE - 0x100, b'\0'))
        if name.startswith('FP'):
            ports(code)
            head[NEEDFP - 0x100] = 1
        with open(os.path.join(a.out, com + '.COM'), 'wb') as h:
            h.write(head + code)
        print('%s.COM  %d bytes' % (com, len(head) + len(code)))


if __name__ == '__main__':
    main()
