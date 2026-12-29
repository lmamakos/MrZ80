#!/usr/bin/env python3
"""Run both builds of WASTE NOT in the `z80` Python emulator, with a model of the TMS9918A's
ports and the first sound chip's: by itself for several rounds, and with somebody at the keyboard.

    python3 testing/test_wastenot.py [DIR]     (after make -C testing; under half a minute)

DIR: a directory for pictures of every scene and for the sound, wastenot.wav.  Needs the emulator package (pip install
--user z80).  Exits 1 on any failure.
"""
import os
import re
import sys
import wave
from array import array
from multiprocessing import Pool

import test_tmsdemo
from test_tmsdemo import FAILS, HERE, Demo, check, png, render

T_FRAME = 25e6 / 59.97                          # T-states of a frame at 25 MHz
GRAPH1, GRAPH2, TEXT, MULTI = (0, 0xC2), (2, 0xC2), (0, 0xD0), (0, 0xCB)
BLACK = TEXT                                    # the same mode hides the changes, for a frame or two
LEFT, RIGHT = b'\x1b[D', b'\x1b[C'
FULL = 128


def symbols():
    """The addresses of the variables, from the source."""
    src = open(os.path.join(HERE, 'wastenot.azm')).read()
    base = int(re.search(r'^VARS\s+equ\s+(\w+)h', src, re.M)[1], 16)
    return {n: base + int(o) for n, o in re.findall(r'^(\w+)\s+equ\s+VARS\+(\d+)', src, re.M)}


VAR = symbols()
PORTS = 0xC0                                    # what register 7 of the sound chip has before


class Game(Demo):
    """A frame passes at every second read of the status.  KEYS: {frame: bytes}; Esc comes in
    frame LAST.  SHOTS: frames whose registers and video memory are kept."""

    def __init__(self, name, last, keys=None, shots=()):
        super().__init__(name)
        self.last, self.keys, self.shots = last, dict(keys or {}), set(shots)
        self.queue, self.pics, self.log, self.cost, self.t = b'', {}, [], [], None
        self.psg, self.sel, self.sound = bytearray(16), 0, []
        self.psg[7] = PORTS | 0x38

    def value(self, name, size=1):
        return int.from_bytes(self.m.memory[VAR[name]:VAR[name] + size], 'little')

    def _in(self, port):
        p = port & 0xFF
        if p == 0x99 and self.vdp:
            self.first = None
            self.reads += 1
            if self.reads % 2:
                return 0
            n = len(self.log) + 1
            if n in self.shots:
                self.pics[n] = bytes(self.reg), bytes(self.vram)
            self.log.append(dict(mode=(self.reg[0], self.reg[1]), human=self.value('human', 2),
                                 **{v: self.value(v) for v in ('used', 'saved', 'lost', 'px', 'washum')}))
            if self.t is not None:
                self.cost.append((self.log[-1]['mode'], self.t - self.m.ticks_to_stop))
            self.t = self.m.ticks_to_stop
            self.sound.append(bytes(self.psg))
            self.queue += self.keys.get(n, b'') + (b'\x1b' if n == self.last else b'')
            return 0x80
        if self.boot and p in (0x80, 0x82):
            return 2 | (p == 0x80 and bool(self.queue))
        if self.boot and p == 0x81:
            return self.key()
        if p in (0x50, 0x51):
            return self.psg[self.sel]
        return super()._in(port)

    def _out(self, port, v):
        p = port & 0xFF
        if p == 0x50 and v < 14:
            self.sel = v
        elif p == 0x51:
            self.psg[self.sel] = v
        else:
            super()._out(port, v)

    def key(self):
        c, self.queue = self.queue[:1], self.queue[1:]
        return c[0] if c else 0

    def _bdos(self):
        if self.m.c == 6:
            self.m.a = self.key()
        else:
            super()._bdos()

    def go(self):
        if not self.boot:
            return self.run()
        self.m.ticks_to_stop = 2**30            # not set again: the time is measured with it
        while b'\n' not in self.out and self.m.ticks_to_stop > 2**20:
            self.m.run()
        return self.out.decode('latin1').replace('\r', '')


def scenes(log):
    """The modes in their order, without the text mode that hides the changes."""
    out, last, n = [], None, 0
    for e in log + [dict(mode=None)]:
        if e['mode'] == last:
            n += 1
            continue
        if last and n > 20:
            out.append(last)
        last, n = e['mode'], 1
    return out


def tunes():
    """In every tune the three channels take the same time."""
    code = open(os.path.join(HERE, 'wastenot.bin'), 'rb').read()     # linked at 0
    sym = dict((n, int(a, 16)) for a, n in re.findall(r'([0-9A-F]{4}) (\w+)', open(os.path.join(HERE, 'wastenot.sym')).read()))
    names = re.findall(r'^(u_\w+):', open(os.path.join(HERE, 'wastenot.azm')).read(), re.M)
    bad, pitches = [], {}
    for name in names:
        head, times = sym[name.upper()] - sym['START'] + 1, []
        for ch in range(3):
            at = int.from_bytes(code[head + 5 * ch:head + 5 * ch + 2], 'little')
            notes = []
            while code[at] < 0xFE:
                notes.append((code[at], code[at + 1]))
                at += 2
            times.append((sum(t for _, t in notes), code[at]))
            top = max((n & 63) + (10 if n > 63 else 0) for n, _ in notes)
            if top > 63 or min(t for _, t in notes) < 1 or (ch < 2 and max(n for n, _ in notes) > 63):
                bad.append((name, ch, 'pitch'))
        pitches[name] = times[0][0]
        if len(set(times)) != 1:
            bad.append((name, times))
    check('the channels of every tune take the same time: ' + ', '.join('%s %d' % (n[2:], t) for n, t in pitches.items()),
          len(names) == 9 and not bad, bad)


def wav(path, sound, rate=22050):
    """The sound chip's registers of every frame as a sound file; about as the MrZ80 mixes them."""
    level = [0] + [2 ** ((v - 15) / 2) for v in range(1, 16)]
    out, phase, lfsr, noise = array('h'), [0.0] * 3, 1, 0.0
    step, last, hp = 1789772 / 16 / rate, 0.0, 0.0
    for r in sound:
        per = [max(1, r[2 * c] | (r[2 * c + 1] & 15) << 8) for c in range(3)]
        amp, nper = [level[r[8 + c] & 15] for c in range(3)], max(1, r[6] & 31)
        for _ in range(int(rate / 59.97)):
            noise += step / nper
            while noise >= 1:
                noise -= 1
                lfsr = lfsr >> 1 | ((lfsr ^ lfsr >> 3) & 1) << 16
            x = 0
            for c in range(3):
                phase[c] = (phase[c] + step / per[c]) % 1
                if (phase[c] < .5 or r[7] >> c & 1) and (lfsr & 1 or r[7] >> (3 + c) & 1):
                    x += amp[c]
            hp = .995 * (hp + x - last)         # no direct current
            last = x
            out.append(int(max(-1, min(1, hp / 3)) * 32000))
    with wave.open(path, 'wb') as f:
        f.setparams((1, 2, rate, len(out), 'NONE', ''))
        f.writeframes(out.tobytes())


def texts():
    """Texts in Graphics I and II are 32 characters at most, a line of the review 38."""
    src = open(os.path.join(HERE, 'wastenot.azm')).read()
    data = src[src.index('tlines:'):src.index('mtexts:')]
    report = data[data.index('report:'):data.index('r_auto:')]
    values = data[data.index('r_auto:'):data.index('ctexts:')]
    data = data[:data.index('news:')] + data[data.index('hud1:'):data.index('report:')] + data[data.index('ctexts:'):]
    bad = [t for t in re.findall(r"'((?:[^']|'')+)'", data) if len(t.replace("''", "'")) > 32]
    for line in re.sub(r"\n\s+db\s+", ',', report).split(',10'):
        t = ''.join(re.findall(r"'((?:[^']|'')+)'", line)).replace("''", "'")
        if len(t) > 38:
            bad.append(t)
    # names and verdicts come behind a text of 19 and 9 characters; a second line has its own spaces
    bad += [t for t in re.findall(r"'([^']+)'", values) if len(t.strip()) > 29]
    check('every text fits on its line', not bad, bad)


def heard(sound):
    """How many different pitches channel B plays."""
    return len({r[2] | r[3] << 8 for r in sound if r[9]})


def build(name):
    d = Game(name, 5600, shots=range(5, 5600, 23))
    text = d.go()
    check(name + ': ends at Esc', 'Back to work.' in text, repr(text))
    check(name + ': display off at the end', d.reg[1] == 0x80, hex(d.reg[1]))
    order = scenes(d.log)
    check(name + ': the scenes in their order, and again from the start',
          order[:6] == [GRAPH2, GRAPH1, TEXT, GRAPH1, MULTI, GRAPH2], order)
    on = [e['mode'][1] & 0x40 for e in d.log]
    check(name + ': the terminal never appears in between', all(on[on.index(0x40):]))
    crowded = [n for n, (reg, vram) in d.pics.items()
               if not reg[1] & 0x10 and render(reg, vram)[1] is not None]
    check(name + ': never a fifth sprite on a line', not crowded, crowded[:5])
    begin = [n for n in range(1, len(d.log)) if d.log[n]['mode'] != d.log[n - 1]['mode']
             and d.log[n]['mode'][1] & 0x42 and d.log[n]['mode'] != BLACK] + [len(d.log)]
    check(name + ': a tune in every scene', len(begin) > 5
          and all(heard(d.sound[a:b]) > 4 for a, b in zip(begin, begin[1:]) if b - a > 300),
          [heard(d.sound[a:b]) for a, b in zip(begin, begin[1:])])
    check(name + ': silence at the end, the mixer as before', not any(d.psg[8:11]) and d.psg[7] == PORTS | 0x38,
          d.psg.hex())
    check(name + ': the port bits of the mixer never change', all(r[7] & 0xC0 == PORTS for r in d.sound))
    events = [n for n in range(1, len(d.log) - 2) if d.log[n]['mode'] == GRAPH1 and any(
        d.log[n][v] > d.log[n - 1][v] for v in ('saved', 'lost'))]
    plain = [n for n in events if d.sound[n + 1][10] not in (13, 15)]
    check(name + ': a sound for every gate, %d of them' % len(events), len(events) > 20 and not plain, plain)
    first = [e['used'] for e in d.log if e['mode'] == GRAPH1][0]
    check(name + ': 61 percent at the start', (first * 25 + 16) // 32 == 61, first)
    if d.boot:
        for mode, what in ((GRAPH2, 'title'), (GRAPH1, 'game'), (MULTI, 'multicolor')):
            t = sorted(c for m, c in d.cost if m == mode)
            t = t[int(len(t) * .95)] / T_FRAME
            check('%s: %s: a step in less than 9/10 of a frame at 25 MHz' % (name, what), t < .9, t)
    if sys.argv[1:] and not d.boot:
        for n, (reg, vram) in d.pics.items():
            if n % 115 == 5:
                png(os.path.join(sys.argv[1], 'f%05d.png' % n), render(reg, vram)[0])
        wav(os.path.join(sys.argv[1], 'wastenot.wav'), d.sound)

    d = Game(name, 700, {100: b' ', 150: LEFT, 260: RIGHT, 300: b's', 320: b'A', 330: b' '})
    d.go()
    at = lambda n: d.log[n - 1]
    check(name + ': a key on the title page begins a game for a human',
          at(105)['mode'] == GRAPH1 and at(105)['washum'] and at(105)['human'] > 0, at(105))
    check(name + ': arrows and letters steer, s and the space bar stop',
          at(150)['px'] == 112 and at(200)['px'] == 0 and 90 < at(299)['px'] == at(301)['px'] - 3
          and at(310)['px'] == at(319)['px'] and at(329)['px'] < at(319)['px'] and at(340)['px'] == at(400)['px'],
          [(n, at(n)['px']) for n in (150, 200, 299, 301, 310, 319, 329, 340, 400)])
    d = Game(name, 500, {100: b' '})
    d.go()
    check(name + ': after five seconds without a key the program takes over',
          at(395)['human'] > 0 and len({e['px'] for e in d.log[110:395]}) == 1
          and at(410)['human'] == 0 and len({e['px'] for e in d.log[410:495]}) > 5, (at(395), at(410)))
    d = Game(name, 400, {50: b'm', 200: b'M'})
    d.go()
    loud = [n for n, r in enumerate(d.sound) if any(r[8:11])]
    check(name + ': M turns the sound off and on, and does not begin a game',
          not [n for n in loud if 52 < n < 199] and len(loud) > 200 and at(399)['mode'] == GRAPH2, len(loud))
    d = Game(name, 60)
    d.vdp = False
    check(name + ': no TMS9918A', 'There is no TMS9918A.' in Demo.go(d))


def rounds(_):
    d = Game('wastenot.com', 60000)             # about 14 rounds
    d.go()
    ends = [('won' if b['used'] >= FULL else 'lost') for a, b in zip(d.log, d.log[1:])
            if (a['used'] < FULL <= b['used']) or (a['lost'] < 10 <= b['lost'])]
    check('by itself it wins more rounds than it loses, but not all: %d of %d' % (ends.count('won'), len(ends)),
          len(ends) > 8 and ends.count('won') > ends.count('lost') > 0, ends)


def part(job):
    """One part, in a process of its own: what failed in it."""
    f, arg = job
    f(arg)
    sys.stdout.flush()
    return FAILS


def main():
    texts()
    tunes()
    sys.stdout.flush()
    with Pool(3) as pool:
        for bad in pool.map(part, [(rounds, 0), (build, 'wastenot.com'), (build, 'wastenot.bin')], 1):
            FAILS.extend(bad)
    print('%d failed' % len(FAILS) if FAILS else 'all passed')
    return bool(FAILS)


if __name__ == '__main__':
    sys.exit(main())
