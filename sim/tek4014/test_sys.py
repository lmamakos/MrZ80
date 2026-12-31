#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The 4014 in the whole computer: a Z-80 program switches to it, draws, asks for the position
and switches back, without a pause.  sim/run_tek4014.sh has compiled the bench in WORKDIR.

  test_sys.py WORKDIR stream     writes WORKDIR/stream.inc, which the program includes
  test_sys.py WORKDIR check      runs the program and compares
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tekmodel import Tek, stored                                              # noqa: E402
from test_tek import ENQ, ENTER, ERASE, GS, LEAVE, LEAVE2, US, addr, star     # noqa: E402

CPR = b'\x1b[6n'                    # the text terminal: where is the cursor?
FIRST = b'4014 in the computer\r\n' + star(2000, 1500, 1100) + b'\x1ba' + GS + addr(0, 0) + addr(4095, 3119)
SECOND = US + b'again' + ENQ
STREAM = b'\x1b[2;3Hab' + CPR + ENTER + FIRST + LEAVE2 + b'cd' + CPR + ENTER + SECOND + LEAVE + b'e'


def replies():
    """what the program should receive, and the 4014 as it should be at the end"""
    m = Tek()
    for part in (FIRST, SECOND):
        m.enter()
        m.feed(part)
    return b'\x1b[2;5R' + b'\x1b[2;7R' + bytes(m.out), m


def main():
    work, what = sys.argv[1:]
    if what == 'stream':
        with open(os.path.join(work, 'stream.inc'), 'w') as f:
            f.write('STREAM:\n')
            for i in range(0, len(STREAM), 12):
                f.write('        DB %s\n' % ','.join('%d' % b for b in STREAM[i:i + 12]))
            f.write('LENGTH  EQU $-STREAM\nEXPECT  EQU %d\n' % len(replies()[0]))
        return
    dump = os.path.join(work, 'dump.bin')
    p = subprocess.run(['ghdl', '-r', '--std=08', '-fsynopsys', '--workdir=' + work, 'tb_tek_sys',
                        '-gBIN=' + os.path.join(work, 'tek_sys.bin'), '-gDUMP=' + dump,
                        '--ieee-asserts=disable', '--assert-level=failure'], capture_output=True, text=True, cwd=work)
    out = p.stdout + p.stderr
    said = re.findall(r'sys: (.*)', out)
    if said[-1:] != ['end']:
        sys.exit('FAIL: sys: ' + out[-600:])
    want, m = replies()
    got = bytes(int(x.split()[1]) for x in said if x.startswith('reply'))
    if got != want:
        sys.exit('FAIL: sys: replies %r, expected %r' % (got, want))
    if said[-2] != "column 7 row 1 active '0' used '1'":
        sys.exit('FAIL: sys: at the end: ' + said[-2])
    with open(dump, 'rb') as f:
        if stored(f.read()) != m.mem:
            sys.exit('FAIL: sys: the picture differs')
    print('PASS: sys: %d bytes, %d of them back' % (len(STREAM), len(got)))


if __name__ == '__main__':
    main()
