#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run vttest's "Tektronix 4014 features" (https://invisible-island.net/vttest/) against tekmodel.py, with
clicks of the mouse where it asks for them, and replay what it sent on the bench of test_tek.py: replies,
memory and pictures must be those of the model.

  run_vttest.py WORKDIR [VTTEST]        WORKDIR as for test_tek.py: PARTS=tek ONLY=streams sim/run_tek4014.sh

The pictures are WORKDIR/vttest_<test>_<n>.png, to be judged by eye.
"""
import concurrent.futures
import copy
import os
import pty
import select
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, '..', 'vt220')]
from tekmodel import Tek, picture, stored, write_png                        # noqa: E402
from test_tek import ENTER, ERASE, Both, Failed, check, read                # noqa: E402
from vtmodel import Model                                                   # noqa: E402

TESTS = {'1': 'clear', '2': 'fonts', '3': 'clicks', '4': 'lines', '5': 'grid'}
CLICKS = [(-250, 200, 1), (250, -100, 1), (100, -250, 2), (-256, 50, 4)]


def session(prog, choice):
    """what happens to the 4014: ('enter', ), ('bytes', b), ('click', (dx, dy, button)), ('left', )"""
    text, tek, events = Model(), Tek(), []
    text.cfg = (0, 1, 1, 0)
    text.reset()
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(TERM='vt220', LC_ALL='C')
        os.execv(prog, [prog, '24x80.132'])
    keys, clicks, last = ['11\r', '8\r', '6\r', choice + '\r'], list(CLICKS), time.time()
    while True:
        if select.select([fd], [], [], .02)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            last = time.time()
            while data:
                if tek.active:
                    n = tek.feed(data)
                    events.append(('bytes', data[:n]))
                    data = data[n:]
                    os.write(fd, bytes(tek.out))
                    tek.out = bytearray()
                    if not tek.active:
                        events.append(('left',))
                else:
                    before, found, data = data.partition(ENTER)
                    text.feed(before)
                    os.write(fd, bytes(text.out))
                    text.out = []
                    if found:
                        tek.enter()
                        events.append(('enter',))
        elif time.time() - last > .5:                   # it waits for something
            last = time.time()
            if tek.active and tek.gin and clicks:
                dx, dy, button = clicks.pop(0)
                events.append(('click', (dx, dy, button)))
                tek.move(dx, dy)
                tek.key(ord({1: 'l', 2: 'r', 4: 'm'}[button]))
                os.write(fd, bytes(tek.out))
                tek.out = bytearray()
            elif keys:
                os.write(fd, keys.pop(0).encode())
            else:
                break
    os.kill(pid, 9)
    os.close(fd)
    os.waitpid(pid, 0)
    return events


def replay(work, name, events):
    run, shots = Both(work, 'vttest_' + name), []
    run.host(ERASE)
    for what, *more in events + [('left',)]:
        if what == 'enter':
            run.send(ENTER)
            run.m.enter()
        elif what == 'bytes':
            run.host(more[0])
        elif what == 'click':
            run.mouse(*more[0])
            run.mouse(0, 0, 0)
        else:                                           # back to it, for a look
            run.look_back('the replies')
            if not run.m.active:
                run.send(ENTER)
                run.m.enter()
            shots.append((run.look(), bytes(run.m.mem), copy.copy(run.m)))
    run.compare()
    for i, (files, dots, m) in enumerate(shots):
        (px, now), (mem, _) = read(files[0]), read(files[1])
        check(stored(mem) == dots, 'picture %d: the memory' % i)
        check(px[20 * 2880:] == picture(mem, True, now, m.cursor(now))[20 * 2880:], 'picture %d' % i)
        write_png(os.path.join(work, 'vttest_%s_%d.png' % (name, i)), px)
    return '%d pictures, %d bytes, %d dots at the end' % (len(shots), sum(len(e[1]) for e in events if e[0] == 'bytes'),
                                                        sum(map(bool, dots)))


def main():
    work, prog = os.path.abspath(sys.argv[1]), (sys.argv[2:] or ['/usr/bin/vttest'])[0]
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        sessions = list(pool.map(lambda c: session(prog, c), TESTS))
        runs = [pool.submit(replay, work, name, events) for name, events in zip(TESTS.values(), sessions)]
        for name, run in zip(TESTS.values(), runs):
            try:
                print('PASS: vttest, %s: %s' % (name, run.result()))
            except Failed as e:
                failed = 1
                print('FAIL: vttest, %s: %s' % (name, e))
    sys.exit(failed)


if __name__ == '__main__':
    main()
