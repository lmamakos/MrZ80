#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run full-screen Linux programs on the terminal model (vtmodel.py) under
TERM=vt220, xterm-256color and mrz80 (terminfo/mrz80.ti), and compare every screen with the one tmux
shows for the same output.

  run_programs.py WORKDIR [--rtl]

  --rtl   replay the streams through vt_core as well (the bench must be compiled in
          WORKDIR, as run_vt220.sh does) and compare it with the model

Programs that are not installed are skipped.  tmux runs as a server of its own.
The screens are left in WORKDIR/programs.txt.
"""
import argparse
import bisect
import concurrent.futures
import fcntl
import os
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vtmodel import Model, GLYPHS, WIDTHS, GRAPHICS, vt_font                 # noqa: E402

SHOWN = vt_font.glyph_list()
SIZE = (24, 80)
CFG = (0, 1, 0, 0)                      # 80x24, PC ANSI
TEXT = ''.join('%3d  “quoted” — café naïve €%d  ┌─┬─┐ 漢字 e\u0301 Жук ☺ %s\n' % (n, n, 'x' * (n % 60))
               for n in range(1, 200))

# name, command, keys sent one at a time once the program is quiet
PROGRAMS = [
    ('vim', ['vim', '-u', 'NONE', '-N', '-i', 'NONE', '-n', '-c', 'syntax on|set number hlsearch ruler', 'text'],
     [b'\x06', b'10j', b'ddp', b'oinserted \xc3\xa9\x1b', b'/caf\r', b':split\r', b'\x02', b'5dd', b'u', b':q!\r']),
    ('less', ['less', 'text'], [b' ', b'b', b'10j', b'k', b'/naive\r', b'G', b'g', b'q']),
    ('man', ['man', 'ls'], [b' ', b' ', b'b', b'/sort\r', b'n', b'q']),
    ('top', ['top', '-d', '60'], [b'1', b'z', b'M', b'q']),
    ('dialog', ['dialog', '--colors', '--menu', 'Choose — a line', '15', '50', '5', 'a', 'First', 'b', 'Second',
                'c', 'Third'], [b'\t', b'b', b'\t', b'\r']),
    ('emacs', ['emacs', '-nw', '-Q', 'text'], [b'\x16', b'\x0e\x0e', b'\x182', b'\x1bx', b'\x07', b'\x181', b'\x18\x03']),
    ('tmux', ['tmux', '-S', '@SOCK@', '-f', '/dev/null', 'new', 'sh'],
     [b'ls /\r', b'\x02%', b'seq 40\r', b'\x02"', b'cat text\r', b'\x02o', b'exit\r', b'\x02o', b'exit\r', b'exit\r']),
]


def shown(m):
    return [''.join(SHOWN[c & 1023] for c in r).rstrip() for r in m.scr]


def session(name, argv, keys, term, work):
    """Returns the output up to each key"""
    argv = [a.replace('@SOCK@', os.path.join(work, 'sock-' + term)) for a in argv]
    m = Model()
    m.cfg = CFG
    m.reset()
    stream = b'\x1b%G'
    m.feed(stream)
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(work)
        for v in ('TMUX', 'COLORTERM', 'LESS', 'LINES', 'COLUMNS'):
            os.environ.pop(v, None)
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('4H', *SIZE, 0, 0))
        if term == 'mrz80':
            os.environ['TERMINFO'] = os.path.join(work, 'terminfo')
        os.environ.update(TERM=term, LC_ALL='C.utf8', PS1='$ ', ENV='')
        os.execvp(argv[0], argv)
    stops, keys = [], list(keys)
    last = start = time.time()
    while time.time() - start < 40:
        if select.select([fd], [], [], .1)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            stream += data
            m.feed(data)
            if m.out:
                os.write(fd, bytes(m.out))
                m.out = []
            last = time.time()
        elif time.time() - last > .7:
            stops.append(stream)
            if not keys:
                break
            os.write(fd, keys.pop(0))
            last = time.time()
    stops.append(stream)
    os.close(fd)
    try:
        os.kill(pid, signal.SIGHUP)
    except ProcessLookupError:
        pass
    os.waitpid(pid, 0)
    return stops


def as_terminal(line):
    """a line of tmux's screen as this terminal shows it"""
    out, graphics = '', False
    for ch in re.sub(r'\x1b\[[0-9;:]*m|\x1b\]8;.*?\x1b\\', '', line):
        if ch in '\x0e\x0f':
            graphics = ch == '\x0e'
            continue
        if graphics and ord(ch) < 128:
            out += SHOWN[GRAPHICS[ord(ch)]]
            continue
        width = WIDTHS[bisect.bisect_right(WIDTHS, (ord(ch), 9)) - 1][1] if ord(ch) >= 0x80 else 0
        if width != 1:
            out += '\ufffd ' if width == 2 else ch if ch in GLYPHS else '\ufffd'
    return out.rstrip()


def reference(sock, stream, work):
    """the screen tmux shows after this output"""
    env = {k: v for k, v in os.environ.items() if k != 'TMUX'}
    env.update(LC_ALL='C.utf8', TERM='xterm-256color')

    def tmux(*args):
        return subprocess.run(['tmux', '-S', sock, '-f', '/dev/null', *args], env=env, check=True,
                              capture_output=True).stdout.decode()
    with tempfile.NamedTemporaryFile(dir=work) as f:
        f.write(stream)
        f.flush()
        name = os.path.basename(f.name)
        done = f.name + '.done'
        tmux('new-session', '-d', '-s', name, '-x', str(SIZE[1]), '-y', str(SIZE[0]), ';', 'set', 'status', 'off',
             ';', 'resize-window', '-x', str(SIZE[1]), '-y', str(SIZE[0]), ';', 'respawn-pane', '-k',
             'stty raw -echo; cat "%s"; touch "%s"; exec sleep 60' % (f.name, done))
        for _ in range(100):
            if os.path.exists(done):
                break
            time.sleep(.05)
        time.sleep(.2)
        out = tmux('capture-pane', '-p', '-e', '-t', name)
        x, y = tmux('display', '-p', '-t', name, '#{cursor_x} #{cursor_y}').split()
        tmux('kill-session', '-t', name)
        os.unlink(done)
    lines = [as_terminal(x) for x in out.split('\n')[:SIZE[0]]]
    return lines + [''] * (SIZE[0] - len(lines)), (min(int(x), SIZE[1] - 1), int(y))     # 80: waiting to wrap


def main():
    a = argparse.ArgumentParser(usage=__doc__)
    a.add_argument('work')
    a.add_argument('--rtl', action='store_true')
    a = a.parse_args()
    work = os.path.abspath(a.work)
    subprocess.run(['tic', '-x', '-o', os.path.join(work, 'terminfo'),
                    os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'terminfo', 'mrz80.ti')],
                   check=True)
    with open(os.path.join(work, 'text'), 'w', encoding='utf-8') as f:
        f.write(TEXT)
    jobs = [(n, argv, keys, term, work) for n, argv, keys in PROGRAMS if shutil.which(argv[0])
            for term in ('vt220', 'xterm-256color', 'mrz80')]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        runs = list(pool.map(lambda j: session(*j), jobs))
    failed = False
    sock = os.path.join(work, 'sock-ref')
    # keeps the server alive between sessions
    subprocess.run(['tmux', '-S', sock, '-f', '/dev/null', 'new-session', '-d', 'sleep 600'], check=True,
                   env={k: v for k, v in os.environ.items() if k != 'TMUX'})
    try:
        with concurrent.futures.ThreadPoolExecutor(4) as pool, \
                open(os.path.join(work, 'programs.txt'), 'w', encoding='utf-8') as log:
            for (name, _, _, term, _), stops in zip(jobs, runs):
                refs = list(pool.map(lambda s: reference(sock, s, work), stops))
                bad = 0
                for i, (stream, (want, cur)) in enumerate(zip(stops, refs)):
                    m = Model()
                    m.cfg = CFG
                    m.reset()
                    m.feed(stream)
                    got = shown(m)
                    log.write('=== %s, %s, screen %d\n%s\n' % (name, term, i, '\n'.join(got)))
                    rows = [r for r in range(SIZE[0]) if got[r] != want[r]]
                    if rows or (m.x, m.y) != cur:
                        bad += 1
                        if bad == 1:
                            print('    screen %d: cursor %s, tmux %s' % (i, (m.x, m.y), cur))
                            for r in rows[:3]:
                                print('    row %d: %r\n     tmux: %r' % (r + 1, got[r], want[r]))
                print('%-7s %-15s %6d bytes, %2d screens, %d differ from tmux'
                      % (name, term, len(stops[-1]), len(stops), bad))
                failed |= bool(bad)
    finally:
        subprocess.run(['tmux', '-S', sock, 'kill-server'], capture_output=True)
    if a.rtl:
        from test_core import run
        batches = []
        for (name, _, _, term, _), stops in zip(jobs, runs):
            picks = stops[1:-1:4] + stops[-1:]
            batches.append(('%s-%s' % (name, term),
                            [('%s %s %d' % (name, term, i), s, dict(cfg=CFG, limit=20000))
                             for i, s in enumerate(picks)]))
        with concurrent.futures.ProcessPoolExecutor(5) as pool:
            for (name, cases), (bad, _) in zip(batches, pool.map(run, [work] * len(batches), *zip(*batches))):
                print('%-24s RTL: %d screens, %d errors' % (name, len(cases), len(bad)))
                failed |= bool(bad)
                for b in bad[:5]:
                    print('   ', b)
    sys.exit(failed)


if __name__ == '__main__':
    main()
