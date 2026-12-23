#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compile terminfo/mrz80.ti and compare the keys it declares with what vt_core
(tb_vt_core, compiled in WORKDIR) sends for them after "smkx".

  test_terminfo.py WORKDIR
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_core import run, CHAR, ENTER, TAB, BS, CURSOR, TILDE, PF, PAD     # noqa: E402

SOURCE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'terminfo', 'mrz80.ti')
FN = [(PF, c) for c in 'PQRS'] + [(TILDE, n) for n in (15, 17, 18, 19, 20, 21, 23, 24)]
KEYS = {'kbs': (BS, 0), 'kdch1': (CHAR, 0x7F), 'kcbt': (TAB, 0, 's'), 'kent': (PAD, '\r'),
        'kcuu1': (CURSOR, 'A'), 'kcud1': (CURSOR, 'B'), 'kcuf1': (CURSOR, 'C'), 'kcub1': (CURSOR, 'D'),
        'khome': (CURSOR, 'H'), 'kend': (CURSOR, 'F'),
        'kich1': (TILDE, 2), 'kpp': (TILDE, 5), 'knp': (TILDE, 6),
        'kIC': (TILDE, 2, 's'), 'kPRV': (TILDE, 5, 's'), 'kNXT': (TILDE, 6, 's'),
        'kPRV5': (TILDE, 5, 'c'), 'kNXT5': (TILDE, 6, 'c')}
for names, mod in ((('kri', 'kind', 'kRIT', 'kLFT', 'kHOM', 'kEND'), 's'), (('kUP', 'kDN'), 's'),
                   (('kUP5', 'kDN5', 'kRIT5', 'kLFT5', 'kHOM5', 'kEND5'), 'c')):
    KEYS.update({n: (CURSOR, c, mod) for n, c in zip(names, 'ABCDHF')})
for i, k in enumerate(FN):
    KEYS['kf%d' % (i + 1)] = k
    KEYS['kf%d' % (i + 13)] = k + ('s',)


def value(text):
    """a string capability without parameters, as bytes"""
    out = re.sub(r'\\E', '\x1b', text).replace('\\r', '\r').replace('^?', '\x7f')
    return re.sub(r'\^(.)', lambda m: chr(ord(m[1]) & 31), out).encode()


def main():
    work = os.path.abspath(sys.argv[1])
    lib = os.path.join(work, 'terminfo')
    r = subprocess.run(['tic', '-x', '-o', lib, SOURCE], capture_output=True, text=True)
    if r.returncode or r.stderr:
        sys.exit('tic: ' + r.stderr)
    text = subprocess.run(['infocmp', '-x', '-1', 'mrz80'], env={**os.environ, 'TERMINFO': lib},
                          capture_output=True, text=True, check=True).stdout
    caps = dict(re.findall(r'^\t(\w+)=(.*),$', text, re.M))
    keys = {n: value(v) for n, v in caps.items() if n[0] == 'k'}
    errors = ['%s has no test' % n for n in set(keys) - set(KEYS)] + ['%s is not declared' % n for n in set(KEYS) - set(keys)]
    both = [n for n in keys if n in KEYS]
    bad, _ = run(work, 'terminfo', [(n, value(caps['smkx']), dict(keys=[KEYS[n]], out=keys[n], model=False))
                                    for n in both])
    errors += bad
    print('terminfo: %d keys, %d errors' % (len(both), len(errors)))
    for e in errors[:20]:
        print('   ', e)
    sys.exit(bool(errors))


if __name__ == '__main__':
    main()
