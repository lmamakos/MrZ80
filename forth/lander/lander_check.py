#!/usr/bin/env python3
"""Emulator regression for LANDER (forth/lander) and the floating point words (forth/fpp).

    forth/lander/lander_check.py [-p DIR] [PART...]     (after make -C forth/blocks)

The parts, all at the same time unless named:
    float    the arithmetic, conversions and functions, against the host's
    physics  free fall and a burn, against the closed formulas
    land     the autopilot's flights on the standard kernel: every one must be a landing
    crash    somebody holds the stick to one side; then falls, and it must be a crash
    demo     the demonstration that flies while nobody plays
    speed    the kernel with the custom instructions: every picture in time
    cpm      a flight in the CP/M version, and back to the prompt
    romwbw   a flight under RomWBW, from the RAM disk (needs ~/RomWBW's ROM)

-p DIR writes pictures of the game there.  The emulator has no memory wait states.
"""
import argparse
import math
import multiprocessing
import os
import random
import re
import shutil
import struct
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'bench/life')]
from gamedev import GameDevices                                 # noqa: E402

FORTH = os.path.join(ROOT, 'forth')
BLK = os.path.join(FORTH, 'blocks/forth.blk')
G, THRUST, FLOW, DRY = 1.622, 45040.0, 14.7, 7000.0
PICTURES = None


def single(x):
    return struct.unpack('<f', struct.pack('<f', x))[0]


class Game:
    """One of the machines with the game loaded."""

    def __init__(self, where='bare', custom=False, skip=True, load='lander'):
        self.where, self.bad, self.adr = where, [], {}
        if where == 'bare':
            from z80sim import Z80Forth
            self.sim = Z80Forth(os.path.join(FORTH, 'camelf.bin' if custom else 'camel80.bin'),
                                blk=BLK, custom=custom)
            self.cmd = lambda line: self.sim.send(line, limit=20000)[0]
        elif where == 'cpm':
            from cpmsim import CPM
            self.dir = tempfile.mkdtemp(prefix='lander-')
            shutil.copy(BLK, os.path.join(self.dir, 'FORTH.BLK'))
            self.sim = CPM(os.path.join(FORTH, 'camelf.com' if custom else 'camel80cpm.com'),
                           drive=self.dir, block=True, custom=custom)
            self.sim.run()
            self.cmd = lambda line: (self.sim.type(line + '\n'), self.sim.run())[1]
        else:
            from wbwsim import Wbw
            self.sim = Wbw(ram=BLK)
            self.sim.boot()
            self.sim.send('f', until='ok')
            self.cmd = lambda line: self.sim.send(line)[0]
        self.g = GameDevices(self.sim, skip=skip)
        for line in {'bare': ['INIT'], 'cpm': ['INIT'], 'romwbw': []}[where]:
            self.cmd(line)
        if load:
            t = self.cmd('0 3 VOLUME 160 215 THRU' if where == 'romwbw' else load)
            if '?' in t or 'STOPPED' in t:
                sys.exit('%s: does not load: %r' % (where, t))

    def key(self, c):
        if self.where == 'bare':
            self.sim._queue().extend(c.encode())
        elif self.where == 'cpm':
            self.sim.type(c)
        else:
            self.sim.con.typed.extend(c.encode())

    def at(self, name):
        if name not in self.adr:
            self.adr[name] = int(self.cmd('DECIMAL %s U.' % name).split('U.')[1].split()[0])
        return self.adr[name]

    def bytes(self, a, n):
        if self.where == 'romwbw':
            return bytes(self.sim.m.memory[a:a + n])
        return bytes(self.sim.peek(a, n))

    def f(self, name):
        hi, lo = struct.unpack('<HH', self.bytes(self.at(name), 4))
        return struct.unpack('<f', struct.pack('<HH', lo, hi))[0]

    def n(self, name):
        return struct.unpack('<h', self.bytes(self.at(name), 2))[0]

    def learn(self, names):
        for name in names.split():
            self.at(name)

    def play(self):
        """To the title, then away: the first picture of a flight has been drawn."""
        self.learn('PX PY VX VY FUEL ANG AI NEAR SCORE LMS LEVEL TICKS THR')
        self.key('LANDER\r')
        if not self.until(lambda: self.g.reg[1] & 0x40, 30000):
            return self.fail('no title')
        self.g.run(1500)
        self.picture('title')
        self.key(' ')
        self.until(lambda: self.f('PY') > 1000 and self.n('TICKS') > 2, 5000)

    def until(self, what, ms):
        end = self.g.ms() + ms
        while not what():
            if self.g.ms() > end:
                return False
            self.g.run(40)
        return True

    def text(self):
        """What the picture says, green and red digits included."""
        t = bytes(self.g.vram[6144:6912])
        m = {**{i: 48 + i % 10 for i in range(20)}, 20: 45, 21: 45, 22: 46, 23: 46}
        return ''.join(chr(m.get(c, c if 32 <= c < 91 else 32)) for c in t)

    def verdict(self, ms=200000):
        end = lambda: re.search('LANDED|CRASH', self.text())    # noqa: E731
        return end()[0] if self.until(end, ms) else 'still flying'

    def picture(self, name):
        if PICTURES:
            self.g.png(os.path.join(PICTURES, '%s-%s.png' % (self.where, name)))

    def leave(self):
        """Quit twice: the prompt must be back, the picture and the sound off."""
        self.key('Q')
        self.until(lambda: 'HIGH SCORE' in self.text(), 20000)
        self.g.run(300)
        self.key('Q')
        self.g.run(400)
        self.check(self.g.reg[1] & 0x40 == 0, 'the picture is still on')
        self.check(all(self.g.psg[8 + i] == 0 for i in range(3)), 'the sound is still on')
        t = self.cmd('DEPTH . 6 7 * .')
        self.check(re.search(r'\b0 42\b', t), 'the prompt is not back: %r' % t)

    def check(self, ok, text):
        if not ok:
            self.fail(text)
        return ok

    def fail(self, text):
        self.bad.append('%s: %s' % (self.where, text))

    def close(self, a, b, limit, what):
        self.check(abs(a - b) <= limit, '%s: %.6g, not %.6g' % (what, a, b))


def t_float():
    g, rng = Game(load='fp'), random.Random(7)
    n = 0

    def number():
        d = rng.randint(1, 7)
        s = str(rng.randrange(1, 10 ** d))
        k = rng.randint(0, len(s))
        return rng.choice(('', '-')) + (s[:k] or '0') + '.' + s[k:] if rng.random() < .8 else s

    def bits(expr, want):
        got = [int(x) for x in g.cmd(expr + ' U. U.').split('U. U.')[1].split()[:2]]
        got = struct.unpack('<f', struct.pack('<HH', got[1], got[0]))[0]
        g.check(got == single(want), '%s = %r, not %r' % (expr, got, single(want)))
    for i in range(60):
        a, b = number(), number()
        x, y = single(float(a)), single(float(b))
        bits('F# ' + a, x)
        op = '+-*/'[i % 4]
        if op != '/' or y:
            bits('F# %s F# %s F%s' % (a, b, op),
                 {'+': lambda: x + y, '-': lambda: x - y, '*': lambda: x * y, '/': lambda: x / y}[op]())
        t = g.cmd('F# %s F# %s 2OVER 2OVER F< . 2OVER 2OVER F> . 2OVER 2OVER FMIN F. FMAX F. '
                  'F# %s F.' % (a, b, a)).split('F.')[-1].split()
        want = [-(x < y), -(x > y), min(x, y), max(x, y), x]
        g.check(all(abs(float(p) - q) <= 1.1e-5 * abs(q) for p, q in zip(t, want)),
                '%s %s: %s, not %s' % (a, b, t, want))
        n += 3
    for i in range(30):
        x = single(float('%.5f' % rng.uniform(-20, 20)))
        t = g.cmd('F# %.5f 2DUP FSIN F. 2DUP FCOS F. FABS 2DUP FSQRT F. F>S .' % x)
        t = [float(v) for v in t.split('F>S .')[1].split()[:4]]
        for got, want, lim in zip(t, (math.sin(x), math.cos(x), math.sqrt(abs(x)), abs(x)),
                                  (3e-6, 3e-6, 1e-5, 0.500001)):
            g.close(got, want, lim, 'functions of %.5f' % x)
        n += 4
    for expr, want in (('F# 1 0 0 F/ F.', 'inf'), ('0 0 0 0 F/ F.', 'nan'), ('F# 1000000 F.', '1E6'),
                       ('F# 0.0000012 F.', '1.2E-6'), ('F# -0.5 F>S .', '0'), ('F# -1.7 FTRUNC>S .', '-1'),
                       ('0 0 F.', '0'), ('F# 999999 F.', '999999'), ('F# 0.00012 F.', '0.00012'),
                       (': T F# -2.5 ; T F.', '-2.5'), ('DEPTH .', '0')):
        t = g.cmd(expr)
        g.check(t.split(expr)[1].split()[:1] == [want], '%s: %r, not %s' % (expr, t, want))
    g.check('F# ?' in g.cmd('F# 12X'), 'F# 12X is taken as a number')
    return g.bad, '%d results' % n


def t_physics():
    """The words of a flight step, with a set DT; the angle upright."""
    g = Game()
    g.learn('PX PY VX VY FUEL')
    g.cmd(': STEPS 0 DO PHYSICS LOOP ;  : SET 2DUP DT 2! 2DUP F* F1/2 F* DT2 2! ;  TRIG')
    for dt, n in ((0.0167, 1200), (0.05, 400), (0.5, 40)):
        g.cmd('F# %g SET F# 2000 PX 2! F# 1500 PY 2! F# 20 VX 2! F# 10 VY 2! F# 12 ANG 2! 12 AI !' % dt)
        g.cmd('0 0 RATE 2! 0 0 THR 2! F# 800 FUEL 2! %d STEPS' % n)
        t = dt * n
        g.close(g.f('PY'), 1500 + 10 * t - G * t * t / 2, 0.05, 'free fall, height, dt %g' % dt)
        g.close(g.f('VY'), 10 - G * t, 0.002, 'free fall, speed, dt %g' % dt)
        g.close(g.f('PX'), (2000 + 20 * t) % 2048, 0.05, 'round the Moon, dt %g' % dt)
    for dt, n in ((0.0167, 900), (0.05, 300)):              # the rocket equation
        g.cmd('F# %g SET F# 100 PX 2! F# 100 PY 2! 0 0 VX 2! 0 0 VY 2! F# 18 ANG 2! 18 AI !' % dt)
        g.cmd('F# 1 THR 2! F# 800 FUEL 2! %d STEPS' % n)
        t, a = dt * n, math.radians(45)
        dv = THRUST / FLOW * math.log((DRY + 800) / (DRY + 800 - FLOW * t))
        g.close(g.f('FUEL'), 800 - FLOW * t, 0.01, 'fuel')
        g.close(g.f('VX'), dv * math.sin(a), 0.02, 'burn, sideways')
        g.close(g.f('VY'), dv * math.cos(a) - G * t, 0.02, 'burn, up')
    g.cmd('F# 1 THR 2! F# 0.1 FUEL 2! 3 STEPS')
    g.check(g.f('FUEL') == 0, 'fuel below zero')
    # The real clock: 5 seconds of a flight that nobody touches
    g.play()
    t0, y0, v0 = g.g.ms(), g.f('PY'), g.f('VY')
    g.g.run(5000)
    y, v, t = g.f('PY'), g.f('VY'), (g.g.ms() - t0) / 1000
    g.close(y, y0 + v0 * t - G * t * t / 2, 1.2, 'height after %.1f s of real time' % t)
    g.close(v, v0 - G * t, 0.12, 'speed after %.1f s of real time' % t)
    return g.bad, 'formulas and clock agree'


def fly(g):
    g.play()
    g.key('P')
    t = g.g.ms()
    got = g.verdict()
    g.g.run(1500)
    g.picture(got.lower())
    g.check(got == 'LANDED', 'the autopilot: %s: %s' % (got, g.text()[160:256].strip()))
    g.check(got != 'LANDED' or g.n('SCORE') >= 100, 'no points: %d' % g.n('SCORE'))
    return '%.0f s, %d points' % ((g.g.ms() - t) / 1000, g.n('SCORE'))


def t_land(seed):
    g = Game()
    g.g.run(1000 * seed + 137)              # another Moon each time
    s = fly(g)
    if seed == 0:
        g.until(lambda: g.n('LEVEL') == 2 and g.f('PY') > 1000, 30000)
        g.check(g.n('LEVEL') == 2, 'no second level')
        g.leave()
    return g.bad, s


def t_crash():
    g = Game()
    g.play()
    g.g.stick(x=-127, buttons=1)
    g.g.run(1500)
    g.check(g.n('AI') == 0 and g.f('THR') == 1, 'the stick: angle %d, throttle %g' % (g.n('AI'), g.f('THR')))
    g.g.stick(y=64)
    g.g.run(200)
    g.close(g.f('THR'), 64 / 127, 0.001, 'half throttle')
    g.check(g.f('VX') < 36 and g.f('FUEL') < 800, 'the engine does nothing')
    g.g.stick()
    got = g.verdict()
    g.g.run(900)
    g.picture('crash')
    g.check(got == 'CRASH', 'falling freely: ' + got)
    g.until(lambda: g.n('LMS') == 2, 10000)
    g.check(g.n('LMS') == 2 and g.n('SCORE') == 0, 'the crash is not counted')
    g.g.run(1500)
    g.g.stick(buttons=8)
    g.g.run(400)
    g.g.stick()
    g.check(g.until(lambda: 'HIGH SCORE' in g.text(), 5000), 'button 4 does not end the game')
    return g.bad, 'stick, buttons and crash'


def t_demo():
    """Nobody plays: a flight by itself, until somebody touches something."""
    g = Game()
    g.learn('AUTO LEVEL PY AI NEAR')
    g.key('LANDER\r')
    g.check(g.until(lambda: g.n('AUTO') == 1, 40000), 'no demonstration')
    g.g.run(4000)
    g.check(g.n('LEVEL') == 1 and 900 < g.f('PY') < 1190, 'it does not fly')
    g.g.stick(buttons=1)
    g.g.run(200)
    g.g.stick()
    g.check(g.until(lambda: 'HIGH SCORE' in g.text(), 3000), 'a button does not end it')
    g.g.log = []
    g.g.run(3000)
    notes = [v for _, r, v in g.g.log if r == 2]            # 3 a second, G# C# E
    g.check(7 <= len(notes) <= 10 and len(set(notes)) == 3, 'the music: %s' % notes)
    return g.bad, 'demonstration and music'


def t_speed():
    g = Game(custom=True)
    g.play()
    work = []
    for part in ('stick', 'autopilot'):
        if part == 'autopilot':
            g.g.stick()
            g.key('P')
        else:
            g.g.stick(x=20, y=90)
        for _ in range(60):
            g.g.run(17)
            work.append(g.g.busy / 1e6)
    g.check(max(work[2:]) < 16.6, 'a picture took %.1f ms' % max(work))
    return g.bad, 'at most %.1f of 16.7 ms a picture, %.1f as a rule' % (
        max(work[2:]), sorted(work)[len(work) // 2])


def t_cpm():
    g = Game('cpm')
    s = fly(g)
    g.until(lambda: g.n('LEVEL') == 2 and g.f('PY') > 1000, 30000)
    g.leave()
    shutil.rmtree(g.dir)
    return g.bad, s


def t_romwbw():
    if not os.path.exists(os.path.expanduser('~/RomWBW/Binary/MRZ80_std.rom')):
        return [], 'no ROM here: NOT TESTED'
    g = Game('romwbw')
    g.play()
    n, y = g.n('TICKS'), g.f('PY')
    g.key('P')
    g.g.run(4000)
    g.check(g.n('TICKS') - n > 60 and g.f('PY') < y - 20, 'it does not fly')
    g.picture('flight')
    g.leave()
    return g.bad, '%d pictures in 4 s' % (g.n('TICKS') - n)


PARTS = {'float': (t_float,), 'physics': (t_physics,), 'land': (t_land, 0), 'land2': (t_land, 1),
         'land3': (t_land, 2), 'crash': (t_crash,), 'demo': (t_demo,),
         'speed': (t_speed,), 'cpm': (t_cpm,),
         'romwbw': (t_romwbw,)}


def run(name, pictures):
    global PICTURES
    PICTURES = pictures
    start = time.time()
    try:
        bad, text = PARTS[name][0](*PARTS[name][1:])
    except SystemExit as e:
        bad, text = [str(e)], ''
    except Exception as e:
        bad, text = ['%s: %r' % (type(e).__name__, e)], ''
    return name, bad, text, time.time() - start


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('-p', metavar='DIR', help='write pictures there')
    ap.add_argument('-j', type=int, default=5, help='parts at the same time')
    ap.add_argument('part', nargs='*')
    a = ap.parse_args()
    names = [n for n in PARTS if not a.part or n.rstrip('23') in a.part]
    failed = False
    with multiprocessing.Pool(a.j) as pool:
        jobs = [pool.apply_async(run, (n, a.p)) for n in names]
        for name, bad, text, t in (j.get() for j in jobs):
            print('%-8s %s  %s (%.0f s)' % (name, 'FAIL' if bad else 'ok  ', text, t), flush=True)
            for b in bad[:8]:
                print('         ' + b)
            failed |= bool(bad)
    print('FAIL: LANDER' if failed else 'PASS: LANDER')
    sys.exit(failed)


if __name__ == '__main__':
    main()
