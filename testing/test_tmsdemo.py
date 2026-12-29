#!/usr/bin/env python3
"""Run both builds of tmsdemo in the `z80` Python emulator, with a model of the TMS9918A's
ports, and compare the pictures (drawn by sim/tms9918_check.py) with what they should be.

    python3 testing/test_tmsdemo.py [PNG]     (after make -C testing; a few seconds)

PNG: a file for the 100th frame.  Needs the emulator package (pip install --user z80).
Exits 1 on any failure.
"""
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, '..', 'utils'), os.path.join(HERE, '..', 'sim')]
from test_mzinfo import Sim                                     # noqa: E402
from tms9918_check import PALETTE, render                       # noqa: E402

FAILS = []


class Demo(Sim):
    """A frame passes at every fourth read of the status.  A key comes in frame LAST."""
    LAST = 400

    def __init__(self, name, vdp=True):
        path = os.path.join(HERE, name)
        super().__init__(path)
        self.boot, self.vdp = name.endswith('.bin'), vdp
        self.vram, self.reg = bytearray(b'\xA5' * 16384), [0] * 8
        self.first, self.addr, self.reads, self.frames_seen = None, 0, 0, []
        self.was_on = False
        if self.boot:
            self.m.set_memory_block(0, open(path, 'rb').read())
            for a in (0, 8, 0xFE00):
                self.m.clear_breakpoint(a)
            self.m.pc = 0

    def pressed(self):
        return len(self.frames_seen) >= self.LAST

    def _in(self, port):
        p = port & 0xFF
        if p == 0x99:
            if not self.vdp:
                return 0xFF
            self.first = None
            self.reads += 1
            if self.reads % 4:
                return 0
            if self.reg[1] & 0x40:
                self.frames_seen.append((bytes(self.reg), bytes(self.vram)))
            return 0x80
        if self.boot and p in (0x80, 0x82):
            return 2 | (p == 0x80 and self.pressed() and self.reg[1] >> 6 & 1)
        return super()._in(port)

    def _out(self, port, v):
        p = port & 0xFF
        if p == 0x98 and self.vdp:
            self.vram[self.addr] = v
            self.addr, self.first = (self.addr + 1) & 0x3FFF, None
        elif p == 0x99 and self.vdp:
            if self.first is None:
                self.first = v
                return
            if v & 0x80:
                self.reg[v & 7] = self.first
            else:
                self.addr = (v & 0x3F) << 8 | self.first
            self.first = None
        elif self.boot and p == 0x81:
            self.out.append(v)
        elif self.boot and p == 0x83:
            pass
        else:
            FAILS.append('port %02X' % p)
            print('FAIL wrote to port %02X' % p)

    def _bdos(self):
        if self.m.c == 6:
            self.m.a = 27 if self.pressed() else 0
        elif self.m.c == 9:
            text = bytes(self.m.memory[self.m.de:self.m.de + 200])
            self.out += text[:text.index(b'$')]
        else:
            super()._bdos()

    def go(self):
        if not self.boot:
            return self.run()
        for _ in range(3000):                   # it ends in a loop
            self.m.ticks_to_stop = 100000
            self.m.run()
            if b'\n' in self.out:
                break
        return self.out.decode('latin1').replace('\r', '')


def check(name, ok, info=''):
    print('PASS' if ok else 'FAIL', name, '' if ok else info)
    if not ok:
        FAILS.append(name)


def png(path, lines):
    rgb = [bytes((c >> 16, c >> 8 & 255, c & 255)) for c in PALETTE]
    raw = b''.join(b'\0' + b''.join(rgb[c] * 2 for c in line) for line in lines for _ in (0, 1))
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>2I5B', 512, 384, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def main():
    for name in ('tmsdemo.com', 'tmsdemo.bin'):
        d = Demo(name)
        text = d.go()
        check(name + ': ends at a key', 'End of the TMS9918A demo.' in text, repr(text))
        check(name + ': display off at the end', d.reg[1] == 0x80, hex(d.reg[1]))
        seen = d.frames_seen
        check(name + ': frames', len(seen) == d.LAST, len(seen))
        balls, limits, where = [], [255, 0, 255, 0], None
        for n, (reg, vram) in enumerate(seen):
            sat = [vram[0x3B00 + 4 * i:0x3B04 + 4 * i] for i in range(9)]
            balls.append([((s[0] + 1) & 255, s[1]) for s in sat[:8]])
            for y, x in balls[-1]:
                limits = [min(limits[0], y), max(limits[1], y), min(limits[2], x), max(limits[3], x)]
            if sat[8][0] != 208 or [s[3] for s in sat[:8]] != list(range(15, 7, -1)):
                where = where or n
        check(name + ': sprite table', where is None, where)
        check(name + ': inside the picture, up to the edges',
              limits[0] >= 0 and limits[1] <= 176 and limits[2] >= 0 and limits[3] <= 240
              and limits[0] < 4 and limits[1] > 172 and limits[2] < 4 and limits[3] > 236, limits)
        check(name + ': every ball moves in every pair of frames',
              all(a != b for m in range(len(balls) - 2) for a, b in zip(balls[m], balls[m + 2])))
        reg, vram = seen[99]
        lines, _, _ = render(reg, vram)
        under = [[b if y < 128 or (x + y) % 2 == 0 else 1 for x in range(256) for b in (x // 16 or 1,)]
                 for y in range(192)]
        near = {(y, x) for by, bx in balls[99] for y in range(by, by + 16) for x in range(bx, bx + 16)}
        bad = [(y, x) for y in range(192) for x in range(256)
               if (y, x) not in near and (lines[y][x] or 1) != under[y][x]]
        check(name + ': bars', not bad, bad[:3])
        if sys.argv[1:]:
            png(sys.argv[1], lines)
        d = Demo(name, vdp=False)
        check(name + ': no TMS9918A', 'There is no TMS9918A.' in d.go())
    print('%d failed' % len(FAILS) if FAILS else 'all passed')
    return bool(FAILS)


if __name__ == '__main__':
    sys.exit(main())
