#!/usr/bin/env python3
"""Run TEKDEMO.COM on real versions of CP/M, which RomWBW boots in the emulator (tools/wbwsim.py) from
copies of its disk images: 2.2, ZSDOS, NZCOM, CP/M 3, ZPM3, and Z3PLUS on the MrZ80 utilities disk.  The console is a 4014, the model of sim/tek4014/.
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
from check_cpm import ROMWBW, tool                                          # noqa: E402
import test_tekdemo as T                                                    # noqa: E402

MS = wbwsim.MS
SYSTEMS = (('CP/M 2.2', 'cpm22'), ('ZSDOS', 'zsdos'), ('NZCOM', 'nzcom'), ('CP/M 3', 'cpm3'), ('ZPM3', 'zpm3'),
           ('Z3PLUS', 'mrz80'))                                             # and its image


def image(name):
    return os.path.join(ROMWBW, 'Binary', name)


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
    name, slice_ = system
    with tempfile.TemporaryDirectory() as d:
        disk, part, tek = (os.path.join(d, n) for n in ('disk.img', 'slice.img', 'tek'))
        with open(image('hd1k_prefix.dat'), 'rb') as h:
            prefix = h.read()
        with open(image('hd1k_%s.img' % slice_), 'rb') as h, open(part, 'wb') as out:
            out.write(h.read())
        os.mkdir(tek)
        T.P['files'](tek)
        files = sorted(os.listdir(tek))
        tool('cpmcp', '-f', 'wbw_hd1k', part, os.path.join(HERE, 'tekdemo.com'), *(os.path.join(tek, f) for f in files), '0:')
        with open(part, 'rb') as h, open(disk, 'wb') as out:
            out.write(prefix + h.read())
        pictures = []
        for i, f in enumerate(files, 1):
            with open(os.path.join(tek, f), 'rb') as h:
                pictures.append(T.dots(T.caption(h.read(), f.encode(), i, len(files))))

        def need(ok, what):
            if not ok:
                raise SystemExit('%s: %s; %r' % (name, what, bytes(c.w.con.out[-200:])))
        c = Terminal(disk)
        c.w.boot()
        c.w.send('2.0')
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
        n, end = len(c.w.con.out), c.w.periph._ns() + 20000 * MS
        c.w.con.typed += b'DIR *.COM\r'                                     # some take their time for it
        while b'TEKDEMO' not in c.w.con.out[n:] and c.w.periph._ns() < end:
            c.run(50)
        need(b'TEKDEMO' in c.w.con.out[n:], 'CP/M does not go on')
    return '%s: ok; the BDOS begins at %04Xh' % (name, top)


def main():
    for f in [image('hd1k_prefix.dat'), wbwsim.ROM, os.path.join(HERE, 'tekdemo.com')] + [image('hd1k_%s.img' % s) for _, s in SYSTEMS]:
        if not os.path.exists(f):
            sys.exit('no ' + f)
    with ProcessPoolExecutor(int(os.environ.get('JOBS', 6))) as pool:
        for text in pool.map(one, SYSTEMS):
            print(text, flush=True)


if __name__ == '__main__':
    main()
