#!/usr/bin/env python3
"""Run TEKDEMO.COM on real versions of CP/M: 2.2, ZSDOS and CP/M 3, which RomWBW boots in the emulator
(tools/wbwsim.py) from a copy of its combined disk image.  The console is a 4014, the model of sim/tek4014/.
Is there enough memory, does it find and read its files, and is CP/M as it was afterwards?

    python3 testing/test_tekdemo_cpm.py        (after make -C testing; about half a minute)

Needs RomWBW (`make romwbw`) and its cpmtools.  ROMWBW= names another RomWBW tree.  test_tekdemo.py tests all the rest.
"""
import os
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
for d in ('tools', 'nsbasic'):
    sys.path.insert(0, os.path.join(HERE, '..', d))
import wbwsim                                                               # noqa: E402
from check_cpm import COMBO, SLICE, SYSTEMS, tool                           # noqa: E402
import test_tekdemo as T                                                    # noqa: E402

MS = wbwsim.MS


class Terminal:
    """the machine, and a 4014 at its console"""
    def __init__(self, disk):
        self.w, self.t, self.fpu, self.seen = wbwsim.Wbw(img=disk), T.Tek(), T.Fpp(), 0
        self.w.m.set_input_callback(lambda p: self.fpu.read(p & 255) if p & 254 == 0xDA else self.w._in(p))
        self.w.m.set_output_callback(lambda p, v: self.fpu.write(p & 255, v) if p & 254 == 0xDA else self.w._out(p, v))

    def run(self, ms, until=None):
        """-> True as soon as this picture is there"""
        con, end = self.w.con, self.w.periph._ns() + ms * MS
        while self.w.periph._ns() < end:
            for _ in range(20):
                self.w.step()
            for b in con.out[self.seen:]:
                self.seen += 1
                if self.t.active:
                    self.t.feed(bytes([b]))
                elif con.out[:self.seen].endswith(T.ENTER):
                    self.t.enter()
            con.typed += self.t.out
            self.t.out = bytearray()
            if until and bytes(self.t.mem) == until:
                return True
        return False

    def key(self, k, ms, until):
        self.w.con.typed += k.encode()
        return self.run(ms, until)


def one(system):
    number, name = system
    with tempfile.TemporaryDirectory() as d:
        disk, part, tek = (os.path.join(d, n) for n in ('disk.img', 'slice.img', 'tek'))
        with open(COMBO, 'rb') as h:
            image = bytearray(h.read())
        at = (1 << 20) + number * SLICE
        with open(part, 'wb') as h:
            h.write(image[at:at + SLICE])
        os.mkdir(tek)
        T.P['files'](tek)
        files = sorted(os.listdir(tek))
        tool('cpmcp', '-f', 'wbw_hd1k', part, os.path.join(HERE, 'tekdemo.com'), *(os.path.join(tek, f) for f in files), '0:')
        with open(part, 'rb') as h:
            image[at:at + SLICE] = h.read()
        with open(disk, 'wb') as h:
            h.write(image)
        del image
        pictures = []
        for i, f in enumerate(files, 1):
            with open(os.path.join(tek, f), 'rb') as h:
                pictures.append(T.dots(T.caption(h.read(), f.encode(), i, len(files))))

        def need(ok, what):
            if not ok:
                raise SystemExit('%s: %s; %r' % (name, what, bytes(c.w.con.out[-200:])))
        c = Terminal(disk)
        c.w.boot()
        c.w.send('2.%d' % number)
        c.seen = len(c.w.con.out)
        c.w.con.typed += b'TEKDEMO\r'
        need(c.run(8000, T.MENU), 'no menu')
        while not c.w.m.memory[0] == c.w.m.memory[5] == 0xC3:               # HBIOS has other memory there
            c.w.step()
        top = c.w.m.memory[6] | c.w.m.memory[7] << 8
        for i, f in enumerate(files):
            c.key('7' if i == 0 else 'x', 300, None)
            need(c.key('x', 30000, pictures[i]), 'not the picture of ' + f)
        need(c.key('x', 3000, T.MENU), 'no menu after the files')
        c.key('6', 300, None)                                               # the rose, and the next one
        need(c.key('x', 8000, None) or T.near(bytes(c.t.mem), T.rose(*T.P['ROSES'][0])) < 12, 'not the rose')
        c.key('x', 300, None)
        need(c.key('x', 60000, T.equation(b'Lorenz attractor', [T.lorenz(True)])), 'not the Lorenz attractor')
        need(c.key('\x1b', 3000, T.MENU), 'no menu after Esc')
        c.key('\x1b', 1000, None)
        need(not c.t.active, 'it does not end')
        out, ok = c.w.send('DIR TEKDEMO.COM')
        need(ok and 'TEKDEMO' in out.split('\n', 1)[1], 'CP/M does not go on')
    return '%s: ok; the BDOS begins at %04Xh' % (name, top)


def main():
    for f in (COMBO, wbwsim.ROM, os.path.join(HERE, 'tekdemo.com')):
        if not os.path.exists(f):
            sys.exit('no ' + f)
    with ProcessPoolExecutor(3) as pool:
        for text in pool.map(one, SYSTEMS):
            print(text, flush=True)


if __name__ == '__main__':
    main()
