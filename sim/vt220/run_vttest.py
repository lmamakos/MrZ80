#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run vttest (https://invisible-island.net/vttest/) against vtmodel.py, pressing
Return at every prompt, and keep what it sent.

  run_vttest.py VTTEST WORKDIR [--rows 24|25|27] [--menus 1,2] [--png] [--rtl]

  --png   draw every screen shown at a prompt as WORKDIR/vttest_<menu>_<n>.png, to
          be judged by eye: vttest says on each screen what it should look like
  --rtl   replay the streams, up to each prompt, through vt_core (the bench must be
          compiled in WORKDIR, as run_vt220.sh does) and compare it with the model
"""
import argparse
import concurrent.futures
import os
import pty
import select
import subprocess
import sys
import termios
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vtmodel import Model                                           # noqa: E402

ROWS = {25: 0, 24: 1, 27: 2}


def session(prog, menu, rows, work):
    """Returns [(stream so far, text of the screen)], one per prompt"""
    m = Model()
    m.cfg = (0, ROWS[rows], 0, 0)
    m.reset()
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(work)
        os.environ.update(TERM='vt220', LC_ALL='C')
        os.execv(prog, [prog, '%dx80.132' % rows])
    t = termios.tcgetattr(fd)
    termios.tcsetattr(fd, termios.TCSANOW, t)
    stream, since, stops = b'', b'', []
    chosen = False
    last = time.time()
    while True:
        if select.select([fd], [], [], .1)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            stream += data
            since += data
            m.feed(data)
            if m.out:
                os.write(fd, bytes(m.out))
                m.out = []
            last = time.time()
            continue
        idle = time.time() - last
        at_menu = b'Enter choice number' in since
        if not (at_menu or b'<RETURN>' in since) and idle < 6:
            continue
        text = '\n'.join(''.join(chr(c & 255) for c in r).rstrip() for r in m.scr)
        stops.append((stream, text))
        if at_menu:
            key = b'0\r' if chosen else b'%d\r' % menu
            chosen = True
        else:
            key = b'\r'
        since = b''
        os.write(fd, key)
        last = time.time()
        if len(stops) > 200:
            break
    os.close(fd)
    os.waitpid(pid, 0)
    return stops


def main():
    a = argparse.ArgumentParser(usage=__doc__)
    a.add_argument('prog')
    a.add_argument('work')
    a.add_argument('--rows', type=int, default=24, choices=ROWS)
    a.add_argument('--menus', default='1,2')
    a.add_argument('--png', action='store_true')
    a.add_argument('--rtl', action='store_true')
    a = a.parse_args()
    work, prog = os.path.abspath(a.work), os.path.abspath(a.prog)
    menus = [int(n) for n in a.menus.split(',')]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        runs = list(pool.map(lambda n: session(prog, n, a.rows, work), menus))
    failed = False
    cfg = (0, ROWS[a.rows], 0, 0)
    for menu, stops in zip(menus, runs):
        print('menu %d: %d prompts, %d bytes' % (menu, len(stops), len(stops[-1][0])))
        with open(os.path.join(work, 'vttest_%d.txt' % menu), 'w') as f:
            for i, (_, text) in enumerate(stops):
                f.write('=== %d\n%s\n' % (i, text))
        if a.png:
            from test_picture import expected, write_png
            for i, (stream, _) in enumerate(stops):
                m = Model()
                m.cfg = cfg
                m.reset()
                m.feed(stream)
                write_png(os.path.join(work, 'vttest_%d_%02d.png' % (menu, i)), expected(m, 7, True))
    if a.rtl:
        from test_core import run
        jobs = []
        for menu, stops in zip(menus, runs):
            # what each prompt added follows the whole stream before it, so replaying
            # every fourth prompt and the last checks all of the bytes
            picks = stops[::4] + stops[-1:]
            cases = [('menu %d, prompt %d' % (menu, i), s, dict(cfg=cfg, limit=20000))
                     for i, (s, _) in enumerate(picks)]
            jobs += [('vttest%d_%d' % (menu, k), cases[k::2]) for k in (0, 1)]
        with concurrent.futures.ProcessPoolExecutor(4) as pool:
            for (name, cases), (bad, slowest) in zip(jobs, pool.map(run, [work] * len(jobs), *zip(*jobs))):
                print('%s: %d screens, %d errors' % (name, len(cases), len(bad)))
                failed |= bool(bad)
                for b in bad[:10]:
                    print('   ', b)
    sys.exit(failed)


if __name__ == '__main__':
    main()
