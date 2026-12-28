#!/usr/bin/env python3
"""portable_check.py [ROM] -- test the CamelFORTH versions for other machines, which
`make -C forth portable` builds without the words for the MrZ80's hardware.

  - camelgen.com under bench/life/cpmsim.py, on a stock Z-80 without any of the MrZ80's
    ports, on CP/M with and without RomWBW's HBIOS;
  - camelgenwbw.bin and FORTHGEN.LIB in a copy of the ROM image (default: MRZ80_std.rom
    of the RomWBW tree), in place of the MrZ80's own, under tools/wbwsim.py.
In both, Forth itself must not use a single I/O port.  That says nothing about HBIOS on
other machines: the HBIOS here is the MrZ80's.
Needs: pip install --user z80; make -C forth portable; the ROM (make romwbw).
Exit status 1 if anything fails.
"""
import os
import re
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../..'))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'forth/storage/test'),
                os.path.join(ROOT, 'bench/life')]
import wbwsim                                     # noqa: E402
from check import normal                          # noqa: E402  forth/storage/test
from cpmsim import CPM                            # noqa: E402

ROM = sys.argv[1] if len(sys.argv) > 1 else wbwsim.ROM
KERNEL_MAX = 0x2800                               # the kernel's place in the ROM
GONE = ('MS@', 'US@', 'PHYS>MEM', 'MEM>PHYS', '>PHYS', 'RDSEC@', 'RDSEC!', 'RDSIZE', 'PERF-READ')


def read(name):
    with open(os.path.join(ROOT, 'forth', name), 'rb') as f:
        return f.read()


def common(expect):
    """What every portable version must do."""
    for word in GONE:
        expect("' %s DROP" % word, '?')
    expect('1 2 2>R 3 2R> . . .', '2 1 3')
    expect('16960 15 -3 7 M*/ D. 1 1 UD.', '-428571 65537')
    for tool in ('see', 'disasm', 'editor', 'screen'):
        expect(tool, re.compile(r'.*\d+ BYTES'))
    expect('SEE BOUNDS', ': BOUNDS OVER + SWAP ;')
    expect('DEPTH .', '0')


def expecter(send, bad):
    def expect(line, want):
        got = normal(send(line), line)
        if not (want.fullmatch(got) if hasattr(want, 'fullmatch') else got == want):
            bad.append('%s: %r, not %r' % (line, got, want))
    return expect


def cpm(hbios):
    bad = []
    with tempfile.TemporaryDirectory(prefix='portable.') as tmp:
        with open(os.path.join(tmp, 'FORTH.BLK'), 'wb') as f:
            f.write(read('blocks/forth.blk'))
        c = CPM(os.path.join(ROOT, 'forth/camelgen.com'), drive=tmp, block=True, mrz80=False,
                hbios=hbios)
        start = c.run()
        if 'v1.02, CP/M\n' not in start:
            bad.append('sign-on: %r' % start)

        def send(line):
            c.type(line + '\n')
            return c.run()
        expect = expecter(send, bad)
        expect('INIT', 'LOADING.. DONE')
        expect('PLATFORM .', '2')
        expect('.UNITS', '0 BLOCK FILE 256 BLOCKS')
        common(expect)
        expect('200 BUFFER 1024 66 FILL UPDATE FLUSH EMPTY-BUFFERS 200 BLOCK C@ .', '66')
        expect('HBIOS? .', '-1' if hbios else '0')
        expect('1 2 3 8 SVC' + (' DROP . . .' if hbios else ''),
               '6 4 2' if hbios else 'NO ROMWBW HBIOS HERE')
        if c.ports:
            bad.append('used ports ' + ' '.join('%02X' % p for p in sorted(c.ports)))
        c.ports.clear()
        expect('193 PC@ DROP', '')
        if c.ports != {193}:
            bad.append('this test does not see the ports that Forth uses')
    return bad


def rom():
    bad = []
    image = bytearray(open(ROM, 'rb').read())
    for old, new, room in ((read('camel80wbw.bin'), read('camelgenwbw.bin'), KERNEL_MAX),
                           (read('romwbw/FORTH.LIB'), read('romwbw/FORTHGEN.LIB'), 0)):
        room = room or len(old)
        at = image.find(old)
        if at < 0:
            return ['the ROM does not hold the versions built here; run make romwbw']
        if len(new) > room:
            return ['%d bytes do not fit in %d' % (len(new), room)]
        image[at:at + room] = new.ljust(room, b'\0')
    with tempfile.TemporaryDirectory(prefix='portable.') as tmp:
        path = os.path.join(tmp, 'gen.rom')
        with open(path, 'wb') as f:
            f.write(image)
        w = wbwsim.Wbw(path)
    used = {}                                     # (page in frame 0, port) by code below 8000h
    ports = w._in, w._out

    def note(port):
        if w.m.pc < 0x8000:
            used.setdefault(w.page[0], set()).add(port & 0xFF)

    def _in(port):
        note(port)
        return ports[0](port)

    def _out(port, v):
        note(port)
        ports[1](port, v)
    w.m.set_input_callback(_in)
    w.m.set_output_callback(_out)
    w.boot()
    start = w.send('f')[0]
    if 'v1.02, RomWBW\n' not in start or 'Loading FORTH.LIB .. done' not in start:
        bad.append('start: %r' % start)
    code = read('camelgenwbw.bin')[:64]
    user = [p for p in range(wbwsim.PHYS // wbwsim.PAGE)
            if bytes(w._where(p * wbwsim.PAGE + 0x200 + i)[0][w._where(p * wbwsim.PAGE + 0x200 + i)[1]]
                     for i in range(64)) == code]
    if len(user) != 1:
        bad.append('Forth found in the pages %r' % user)
    used.pop(user[0] if user else None, None)     # the boot loader ran there before
    expect = expecter(lambda line: w.send(line)[0], bad)
    expect('PLATFORM . HBIOS? .', '3 -1')
    expect('.UNITS', '0 ROM LIBRARY %d BLOCKS 1 CARD IMAGE NOT MOUNTED 2 SD CARD NOT MOUNTED'
           % (len(read('romwbw/FORTH.LIB')) // 1024))
    common(expect)
    for word in ('perf', 'mmu'):
        expect("' %s DROP" % word, '?')
    expect('timing', re.compile(r'TIMING\.\. \d+ BYTES'))
    # 100 ms by the CPU speed, 10 MHz, measured with HBIOS's ticks
    expect(": W 1300 0 DO 26 0 DO LOOP LOOP ; ' W timed D.", re.compile(r'\d*[1-9]\d*'))
    text = w.send('help')[0] + w.send('0 LISTT')[0]
    if '0 FORTH.LIB' not in text or 'timing.fth' not in text or re.search('RAM disk|perf|mmu', text):
        bad.append('help or the index: %r' % text)
    if user:
        if used.get(user[0]):
            bad.append('used ports ' + ' '.join('%02X' % p for p in sorted(used[user[0]])))
        expect('193 PC@ DROP', '')
        if used.get(user[0]) != {193}:
            bad.append('this test does not see the ports that Forth uses')
    return bad


def main():
    failed = 0
    with ProcessPoolExecutor() as pool:
        jobs = [('CP/M', pool.submit(cpm, False)), ('CP/M on RomWBW', pool.submit(cpm, True)),
                ('RomWBW ROM', pool.submit(rom))]
        for name, job in jobs:
            bad = job.result()
            print('%-16s %s' % (name, 'FAILED' if bad else 'ok'))
            for b in bad:
                print('  ' + b)
            failed += bool(bad)
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
