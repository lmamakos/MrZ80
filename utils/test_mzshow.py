#!/usr/bin/env python3
"""Run MZSHOW.COM in the `z80` Python emulator with a model of MMU frame 2, the
picture memory and the bitmap ports, and compare what it puts in the picture memory
with the PNG file as decoded here with Python's zlib.  Also damaged and unsuitable
files: the program must end with a message and leave everything as it was.

    python3 utils/test_mzshow.py [path/to/mzshow.com]

Needs the emulator package (pip install --user z80).  Exits 1 on any failure.
"""
import multiprocessing
import os
import random
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from test_mzinfo import Sim                                     # noqa: E402

PAGE = 16384
F2 = 0x8000
OWN = 0x9E                              # the page that belongs in frame 2
WORK = 0x6000                           # as in mzshow.asm


class Machine(Sim):
    def __init__(self, com, bitmap=True, **kw):
        super().__init__(com, **kw)
        self.bitmap = bitmap
        self.ctl = self.first = 0
        self.pic = bytearray(random.Random(1).randbytes(65536))
        self.own = random.Random(2).randbytes(PAGE)
        self.m.set_memory_block(F2, self.own)
        self.top = bytes(self.m.memory[0xC000:0xEF00])
        self.shown = []                 # (control, picture) each time a key is awaited
        self.keys = 3
        self.trouble = set()
        self.ticks = 0

    def fcb(self, name):
        base, _, ext = name.upper().partition('.')
        self.m.set_memory_block(0x5C, b'\0' + base.ljust(8).encode()
                                + ext.ljust(3).encode() + bytes(24))

    def _swap(self, new):
        old, self.frames[2] = self.frames[2], new
        now = bytes(self.m.memory[F2:F2 + PAGE])
        if old >> 8 == 0x20:
            self.pic[(old & 3) * PAGE:((old & 3) + 1) * PAGE] = now
        elif old == OWN:
            self.own_now = now
        if new >> 8 == 0x20:
            self.m.set_memory_block(F2, bytes(self.pic[(new & 3) * PAGE:][:PAGE]))
        elif new == OWN:
            self.m.set_memory_block(F2, self.own_now)

    def _in(self, port):
        p = port & 0xFF
        if 0xDC <= p <= 0xDF:
            return (self.ctl, 0, self.first, 0)[p - 0xDC] if self.bitmap else 0xFF
        return super()._in(port)

    def _out(self, port, v):
        p = port & 0xFF
        if p == 0xB2:
            self._swap(v)
        elif p == 0xB6:
            self._swap(self.frames[2] & 0xFF | v << 8)
        elif p == 0xDC:
            self.ctl = v & 0x81
        elif p == 0xDE:
            self.first = v
        else:
            self.trouble.add('wrote to port %02X' % p)

    def _bdos(self):
        if self.frames[2] != OWN:
            self.trouble.add('BDOS call with the picture in frame 2')
        if self.m.c == 6:
            self.shown.append((self.ctl, self.first, bytes(self.pic)))
        super()._bdos()

    def finish(self):
        text = self.run()
        if self.frames[2] != OWN or bytes(self.m.memory[F2:F2 + PAGE]) != self.own:
            self.trouble.add('frame 2 not as it was')
        if bytes(self.m.memory[0xC000:0xEF00]) != self.top:
            self.trouble.add('wrote above C000h')
        if self.ctl:
            self.trouble.add('the picture is still on')
        if self.m.sp != 0xF000:
            self.trouble.add('stack pointer')
        return text


# ---- PNG files ---------------------------------------------------------------

def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + \
        struct.pack('>I', zlib.crc32(kind + data))


def filtered(pixels, height, kinds):
    """kinds(row) -> filter type"""
    out, prev = bytearray(), bytes(320)
    for y in range(height):
        row, k = pixels[y * 320:(y + 1) * 320], kinds(y)
        out.append(k)
        for x in range(320):
            a = row[x - 1] if x else 0
            b = prev[x]
            c = prev[x - 1] if x else 0
            p = a + b - c
            paeth = min((abs(p - a), 0, a), (abs(p - b), 1, b), (abs(p - c), 2, c))[2]
            out.append((row[x] - (0, a, b, (a + b) // 2, paeth)[k]) & 255)
        prev = row
    return bytes(out)


def make(pixels, palette, height=200, kinds=lambda y: 0, level=9, wbits=15,
         strategy=0, split=None, extra=b'', ihdr=None, flush=0):
    raw = filtered(pixels, height, kinds)
    z = zlib.compressobj(level, 8, wbits, 9, strategy)
    data = b''
    if flush:                           # several blocks, with empty stored ones between
        for i in range(0, len(raw), flush):
            data += z.compress(raw[i:i + flush]) + z.flush(zlib.Z_FULL_FLUSH)
    else:
        data = z.compress(raw)
    data += z.flush()
    idat = b''
    while data:
        n = split() if split else len(data)
        idat += chunk(b'IDAT', data[:n])
        data = data[n:]
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', ihdr or struct.pack('>IIBBBBB', 320, height, 8, 3, 0, 0, 0))
            + extra + (chunk(b'PLTE', palette) if palette else b'')
            + idat + chunk(b'IEND', b''))


def wanted(pixels, palette, height):
    """The rows of the picture memory; each color as the nearest level of each gun."""
    def near(v, top):
        return min(range(top + 1), key=lambda n: abs(v - n * 255 / top))
    color = [near(palette[i], 7) << 5 | near(palette[i + 1], 7) << 2 | near(palette[i + 2], 3)
             for i in range(0, len(palette), 3)]
    color += [0] * (256 - len(color))
    return [bytes(color[p] for p in pixels[y * 320:(y + 1) * 320]) for y in range(height)]


def in_memory(pic, y):
    at = y // 51 * PAGE + y % 51 * 320
    return pic[at:at + 320]


# ---- checks ------------------------------------------------------------------

# Each check returns (name, set of problems); they run in several processes.

def show(com, name, rows, file=None, height=200):
    s = Machine(com)
    if file is not None:
        s.files['PICTURE PNG'] = file
        s.fcb('PICTURE')                # the type is added
    else:
        s.fcb('')
    text = s.finish()
    bad = set(s.trouble)
    if text:
        bad.add('message: ' + text.strip())
    if not s.shown:
        bad.add('no picture')
    else:
        ctl, first, pic = s.shown[0]
        if (ctl, first) != (0x81 if height == 180 else 0x80, 0):
            bad.add('control %02X, first row %d' % (ctl, first))
        wrong = [y for y in range(height) if in_memory(pic, y) != rows[y]]
        if wrong:
            bad.add('%d wrong rows, the first is %d' % (len(wrong), wrong[0]))
    return name, bad


def refuse(com, name, message, file=None, arg='PICTURE.PNG', **kw):
    s = Machine(com, **kw)
    if file is not None:
        s.files['PICTURE PNG'] = file
    s.fcb(arg)
    text = s.finish()
    bad = set(s.trouble)
    if message not in text:
        bad.add('message: ' + text.strip())
    if s.shown:
        bad.add('showed a picture')
    return name, bad


def survive(com, name, files, cut):
    """Any outcome but a hang or a trespass; a file cut short makes no picture."""
    bad = set()
    for i, file in enumerate(files):
        s = Machine(com)
        s.files['PICTURE PNG'] = file
        s.fcb('PICTURE')
        text = s.finish()
        if s.trouble or bool(text) == bool(s.shown) or cut and s.shown:
            bad.add('file %d: %s %s' % (i, s.trouble, text))
    return name, bad


def main():
    com = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'mzshow.com')
    rnd = random.Random(320200)
    end = 0x100 + os.path.getsize(com)
    jobs = []

    def show(*a):
        jobs.append((globals()['show'], a, {}))

    def refuse(*a, **kw):
        jobs.append((globals()['refuse'], a, kw))

    # the splash screens, against the memory images made with them
    def image(n):
        pic = open(os.path.join(HERE, 'splash', f'mrz80-{n}.bin'), 'rb').read()
        return [in_memory(pic, y) for y in range(200)]
    show(com, 'built-in picture', image('panel'))
    for file, n in (('chip', 'splash'), ('stripes',) * 2, ('die',) * 2, ('panel',) * 2):
        show(com, file + '.png', image(n),
             open(os.path.join(HERE, 'splash', 'cpm', file + '.png'), 'rb').read())

    # every way of packing
    pal = rnd.randbytes(768)
    noise = rnd.randbytes(64000)
    smooth = bytes((x * x // 700 + y * 3 // 4 + (x * y >> 9)) & 255
                   for y in range(200) for x in range(320))
    far = noise[:32000] * 2             # copies from 32,100 bytes back
    few = bytes(rnd.choice((0, 1, 2, 9)) for _ in range(64000))
    for name, px, kw in (
            ('stored blocks', noise, dict(level=0)),
            ('noise', noise, {}),
            ('fixed codes', smooth, dict(strategy=zlib.Z_FIXED)),
            ('run lengths only', smooth, dict(strategy=zlib.Z_RLE)),
            ('no copies at all', few, dict(strategy=zlib.Z_HUFFMAN_ONLY)),
            ('one color', bytes(64000), {}),
            ('distances near 32K', far, {}),
            ('512-byte window', smooth, dict(wbits=9)),
            ('many blocks', smooth, dict(flush=777)),
            ('filter 1', smooth, dict(kinds=lambda y: 1)),
            ('filter 2', smooth, dict(kinds=lambda y: 2)),
            ('filter 3', smooth, dict(kinds=lambda y: 3)),
            ('filter 4', smooth, dict(kinds=lambda y: 4)),
            ('filter 3 on noise', noise, dict(kinds=lambda y: 3)),
            ('filter 4 on noise', noise, dict(kinds=lambda y: 4)),
            ('mixed filters', noise, dict(kinds=lambda y: (y * 7 + y // 5) % 5)),
            ('IDAT chunks of 0 to 9 bytes', smooth, dict(split=lambda: rnd.randint(0, 9))),
            ('IDAT chunks of 256 bytes', smooth, dict(split=lambda: 256)),
            ('other chunks', few, dict(extra=chunk(b'gAMA', bytes(4)) +
                                       chunk(b'tEXt', b'Title\0' + b'x' * 700)))):
        show(com, name, wanted(px, pal, 200), make(px, pal, **kw))
    show(com, '320x180', wanted(smooth, pal, 180), make(smooth, pal, 180), 180)
    show(com, '320x180, filter 4', wanted(noise, pal, 180),
         make(noise, pal, 180, kinds=lambda y: 4), 180)
    for lo in (0, 85, 170):             # every level of every gun
        p = bytes(v for i in range(256) for v in (i, (i + lo) & 255, (i + 2 * lo) & 255))
        show(com, 'palette levels %d' % lo, wanted(noise, p, 200), make(noise, p))
    show(com, 'palette of 4 colors', wanted(bytes(b & 3 for b in noise), pal[:12], 200),
         make(bytes(b & 3 for b in noise), pal[:12]))

    # what it must refuse
    good = make(smooth, pal)
    kind = 'must be 320x200'
    refuse(com, 'no such file', 'File not found')
    refuse(com, 'wildcard', 'Usage: MZSHOW', arg='????????.???')
    refuse(com, 'not a PNG file', 'Not a PNG', b'BM' + good)
    refuse(com, 'empty file', 'incomplete', b'')
    for name, fields in (('640x200', (640, 200, 8, 3, 0, 0, 0)), ('320x199', (320, 199, 8, 3, 0, 0, 0)),
                         ('height 65736', (320, 65736, 8, 3, 0, 0, 0)),
                         ('4 bits', (320, 200, 4, 3, 0, 0, 0)), ('RGB', (320, 200, 8, 2, 0, 0, 0)),
                         ('interlaced', (320, 200, 8, 3, 0, 0, 1))):
        refuse(com, name, kind, make(smooth, pal, ihdr=struct.pack('>IIBBBBB', *fields)))
    refuse(com, 'no palette', 'damaged', make(smooth, b''))
    refuse(com, 'filter 5', 'damaged', bad_filter(smooth, pal))
    refuse(com, 'one row too many', 'damaged', rows_off(smooth, pal, 1))
    refuse(com, 'one row too few', 'damaged', rows_off(smooth, pal, -1))
    refuse(com, 'no bitmap page', 'no bitmap graphics page', good, bitmap=False)
    refuse(com, 'another computer', 'not a MrZ80', good, platform=1)

    # cut short, and with wrong bytes
    for part in range(3):
        jobs.append((survive, (com, '20 files cut short, part %d' % (part + 1),
                               [good[:rnd.randrange(len(good) - 200)] for _ in range(20)], True), {}))
    for part in range(15):
        files = []
        for _ in range(20):
            b = bytearray(good)
            for _ in range(rnd.choice((1, 1, 3))):
                b[rnd.randrange(8, len(b))] = rnd.randrange(256)
            files.append(bytes(b))
        jobs.append((survive, (com, '20 damaged files, part %d' % (part + 1), files, False), {}))

    results = [('program ends below its work area', {hex(end)} if end > WORK else set())]
    with multiprocessing.Pool(min(3, os.cpu_count() or 1)) as pool:
        waiting = [pool.apply_async(f, a, kw) for f, a, kw in jobs]
        results += [w.get() for w in waiting]
    failed = 0
    for name, problems in results:
        failed += bool(problems)
        print('FAIL' if problems else 'PASS', name)
        for p in sorted(problems):
            print('   ', p)
    print('%d failed' % failed if failed else 'all %d passed' % len(results))
    sys.exit(1 if failed else 0)


def pack(raw, pal):
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 320, 200, 8, 3, 0, 0, 0))
            + chunk(b'PLTE', pal) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def bad_filter(px, pal):
    raw = bytearray(filtered(px, 200, lambda y: 0))
    raw[321 * 90] = 5
    return pack(bytes(raw), pal)


def rows_off(px, pal, n):
    raw = filtered(px, 200, lambda y: 0)
    return pack(raw + bytes(321) if n > 0 else raw[:-321], pal)


if __name__ == '__main__':
    main()
