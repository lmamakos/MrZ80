#!/usr/bin/env python3
"""Run textmem.bin in the `z80` Python emulator, with the terminal model of sim/vt220/ on ports 80h and
81h, and check the screens it leaves.

    python3 testing/test_textmem.py [FILE]     (after make -C testing; a few seconds)

With FILE, what the program sends goes there, for a replay through the hardware's terminal.
Needs the emulator package (pip install --user z80).  Exits 1 on any failure.
"""
import os
import sys

import z80

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'sim', 'vt220'))
from vtmodel import Model                                                   # noqa: E402

failed = 0


def check(ok, what):
    global failed
    failed += not ok
    print('%s: %s' % ('ok' if ok else 'FAIL', what))


class Machine:
    def __init__(self):
        self.m, self.t, self.keys, self.sent, self.polls = z80.Z80Machine(), Model(False), [], bytearray(), 0
        self.t.cfg = (0, 0, 0, 0)
        self.t.reset()
        with open(os.path.join(HERE, 'textmem.bin'), 'rb') as f:
            self.m.set_memory_block(0, f.read())
        self.m.pc = 0
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)

    def _in(self, port):
        if port & 0xFF == 0x80:
            self.polls += 1
            return 2 | bool(self.keys)
        self.polls = 0
        return self.keys.pop(0)

    def _out(self, port, v):
        assert port & 0xFF == 0x81
        self.polls = 0
        self.sent.append(v)

    def run(self, keys=b'', most=10**9, patience=40):
        """until the program waits for a key (or has sent so many bytes)"""
        self.keys += keys
        self.polls, start = 0, len(self.sent)
        while self.polls < patience and len(self.sent) - start < most:
            self.m.ticks_to_stop = 20000
            self.m.run()
        self.t.feed(bytes(self.sent[start:]))
        return [''.join(chr(c & 1023) for c in row).rstrip() for row in self.t.shown]


def letters(first, n):
    return ''.join(chr(33 + (first + i) % 94) for i in range(n))


def screens(m, wide):
    w = 132 if wide else 80
    s = m.run(b'1')
    want = ['%04d %s' % (n, letters(n + 1, w - 5)) for n in range(477, 501)]
    check(s == want + ['Any key'], '%d columns: 500 lines' % w)
    check([m.t.shown[y][9] >> 10 & 255 for y in range(24)] == [n % 7 + 1 for n in range(477, 501)], '   their colors')
    m.t.key(5, 5, 'cs')                                 # Ctrl-Shift-Page Up: as the user guide says
    top = ''.join(chr(c & 1023) for c in m.t.shown[0]).rstrip()
    check((m.t.view, top) == (458, '0019 ' + letters(20, w - 5)), '   458 lines back: line 19')
    m.t.key(5, 6, 'cs')
    m.run(b' ')
    s = m.run(b'2')
    check(s[2:22] == ['>' + letters(r, w - 1) for r in range(3, 23)], '%d columns: the table' % w)
    m.run(b' ')
    s = m.run(b'3')
    bar, side = '#' * w, '#' + ' ' * (w - 2) + '#'
    check(s[2:22] == [bar] + [side] * 18 + [bar] and s[1] == '', '%d columns: the frame' % w)
    s = m.run(b' ')
    check(s[0] == 'Text memory test' and (m.t.cols, m.t.irm) == (w, False), 'the menu')


m = Machine()
s = m.run()
check(s[0] == 'Text memory test' and s[6].startswith('W  80'), 'the menu')
screens(m, False)
m.run(b'w')
screens(m, True)
m.run(b'W')
check(m.t.cols == 80, '80 columns again')
n = len(m.sent)
m.run(b'l', 800000)
widths = m.sent[n:].count(b'\x1b[?3h'), m.sent[n:].count(b'\x1b[?3l')
s = m.run(b'x')
check(widths[0] >= 1 and s[0] == 'Text memory test', 'all in turn (132 columns %d times, 80 %d), until a key' % widths)
alone = Machine()
alone.run(b'', 5000, 2000000)
check(b'0001 ' in alone.sent, 'starts by itself without a key')
if sys.argv[1:]:
    with open(sys.argv[1], 'wb') as f:
        f.write(m.sent[:n])
print('%d bytes' % len(m.sent))
sys.exit(failed != 0)
