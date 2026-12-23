#!/usr/bin/env python3
"""Test the bare-metal kernel's choice of console (forth/plat-boot.azm) under
tools/z80sim.py: SPACE or ENTER on either device, the ten-second default, a
device that takes no output, CONSOLE, COLD, bye, and Backspace.

Usage: forth/console_check.py     (from anywhere; exits 1 on a failure)
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'tools'))
from z80sim import Z80Forth, build_kernel   # noqa: E402

ASK = 'Press SPACE or ENTER'
BANNER = 'Z80 CamelForth v'
OTHER = {'serial': 'video', 'video': 'serial'}
CHOSEN = {'serial': 'The console is the serial port.',
          'video': 'The console is the video terminal.'}
HZ = 10_000_000                 # the emulator's CPU clock
fails = []


def check(name, ok):
    print('%-58s %s' % (name, 'ok' if ok else 'FAIL'))
    if not ok:
        fails.append(name)


class Machine(Z80Forth):
    """A kernel left at the console question."""

    def __init__(self, kernel, custom=False, txstall=()):
        super().__init__(kernel, custom=custom, console=None, txstall=txstall)

    def text(self, dev):
        out = self.out if dev == 'serial' else self.periph.vidout
        return bytes(out).decode('latin1')

    def type(self, dev, data):
        (self.inq if dev == 'serial' else self.vinq).extend(data)

    def run_ms(self, ms):
        end = self.tracker.now() + ms * HZ // 1000
        while self.tracker.now() < end:
            self.m.ticks_to_stop = 100000
            self.m.run()

    def works(self, dev):
        """dev answers a line, and the other device sees none of it."""
        before = self.text(OTHER[dev])
        self.type(dev, b'6 7 * .\r')
        self.run_ms(100)
        return '42 \r\nok' in self.text(dev) and self.text(OTHER[dev]) == before


def choose(kernel, custom, label):
    for dev in ('serial', 'video'):
        other = OTHER[dev]
        for key, kname in ((b' ', 'SPACE'), (b'\r', 'ENTER')):
            m = Machine(kernel, custom)
            asked = all(ASK in m.text(d) and 'Hello world' in m.text(d) and
                        BANNER not in m.text(d) for d in OTHER)
            m.type(other, b'x\n\x1b')           # none of these chooses
            m.type(dev, b'abc')
            m.run_ms(200)
            waiting = not any(BANNER in m.text(d) for d in OTHER)
            m.type(dev, key)
            m.run_ms(200)
            check('%s: %s on %s' % (label, kname, dev),
                  asked and waiting and BANNER in m.text(dev) and
                  BANNER not in m.text(other) and
                  m.text(other).rstrip().endswith(CHOSEN[dev]) and
                  CHOSEN[dev] not in m.text(dev) and m.works(dev))


stock = build_kernel()
choose(stock, False, 'camel80')
choose(build_kernel(custom=True), True, 'camelf')

# The default, and when it comes.
m = Machine(stock)
m.run_ms(9500)
early = BANNER in m.text('serial')
m.run_ms(700)
check('no answer: the serial port after ten seconds',
      not early and BANNER in m.text('serial') and
      CHOSEN['serial'] in m.text('video') and m.works('serial'))

# Output that is not taken must not hold up the start.
for dead in ('serial', 'video'):
    dev = OTHER[dead]
    m = Machine(stock, txstall=(dead,))
    m.run_ms(500)
    asked = ASK in m.text(dev)
    m.type(dev, b' ')
    m.run_ms(200)
    check('%s takes no output: %s still works' % (dead, dev),
          asked and m.text(dead) == '' and m.works(dev))
m = Machine(stock, txstall=('serial',))
m.run_ms(500)
m.type('serial', b' ')          # its input still counts
m.run_ms(200)
m.txstall.clear()
m.run_ms(200)
check('a stalled serial port can be chosen, and resumes',
      BANNER in m.text('serial') and m.works('serial'))

# Flow control during a session: EMIT waits, and loses nothing.
m.txstall.add('serial')
n = len(m.text('serial'))
m.type('serial', b': X 65 EMIT 66 EMIT 67 EMIT ; X\r')
m.run_ms(300)
quiet = len(m.text('serial')) == n
m.txstall.clear()
m.run_ms(300)
check('EMIT waits for CTS', quiet and '; X ABC' in m.text('serial')[n:])

# Input of the device not chosen, and changing over.
m.type('video', b'999 .\r')
m.run_ms(100)
check('the other device is ignored', '999' not in m.text('serial') + m.text('video'))
m.type('serial', b'1 CONSOLE\r')
m.run_ms(100)
check('1 CONSOLE: video, without its old input',
      m.works('video') and '999' not in m.text('video'))
m.type('video', b'0 CONSOLE\r')
m.run_ms(100)
n = len(m.text('serial'))
m.type('serial', b'5 .\r')
m.run_ms(100)
check('0 CONSOLE: serial', '5 \r\nok' in m.text('serial')[n:])

# COLD keeps the console; bye asks again.
m.type('serial', b'1 CONSOLE\r')
m.run_ms(100)
n = len(m.text('video'))
m.type('video', b'COLD\r')
m.run_ms(200)
check('COLD keeps the console', BANNER in m.text('video')[n:] and
      ASK not in m.text('video')[n:] and m.works('video'))
s, v = len(m.text('serial')), len(m.text('video'))
m.type('video', b'bye\r')
m.run_ms(200)
check('bye asks again', ASK in m.text('serial')[s:] and ASK in m.text('video')[v:])
m.type('serial', b' ')
m.run_ms(200)

# Backspace, with either code.
for bs in (b'\x08', b'\x7f'):
    n = len(m.text('serial'))
    m.type('serial', b'12' + bs + b'3 .\r')
    m.run_ms(100)
    check('Backspace as %02X' % bs[0], '13 \r\nok' in m.text('serial')[n:])

print('%d failed' % len(fails))
sys.exit(1 if fails else 0)
