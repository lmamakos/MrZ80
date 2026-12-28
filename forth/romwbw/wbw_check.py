#!/usr/bin/env python3
"""wbw_check.py [ROM] -- test the RomWBW version of CamelFORTH in the real ROM.

Boots the ROM image (default: MRZ80_std.rom of the RomWBW tree) in
tools/wbwsim.py, starts Forth from the boot loader's menu and checks:
  - the start: the kernel and library in the ROM are the ones built here, on
    both consoles, also without FORTH.LIB, with an error in it, and with the
    disk's directory entries moved around;
  - every word of the bare-metal version's utility and block words is there;
  - each package, the words from RomWBW's own Forth, and the timers;
  - HBIOS and the CPU speed port: the speed it reports, sets and follows, its
    delays and timeouts, and a core without the port;
  - the units, with and without media, read-only media, and BYE;
  - the storage scenario of forth/storage/test on the image and the SD card,
    which must give the same transcript as the bare-metal kernel.
Needs: pip install --user z80; make -C forth; the ROM (make romwbw).
Exit status 1 if anything fails.  -v prints all output.
"""
import os
import re
import shutil
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../..'))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'forth/storage/test')]
import wbwsim                                     # noqa: E402
import check as storage                           # noqa: E402  forth/storage/test


ARGS = [a for a in sys.argv[1:] if a != '-v']
VERBOSE = '-v' in sys.argv
ROM = ARGS[0] if ARGS else wbwsim.ROM
BLK = os.path.join(ROOT, 'forth/blocks/forth.blk')
LIBSECS = -(-os.path.getsize(os.path.join(HERE, 'FORTH.LIB')) // 512)
DISK = 128 * 1024                                 # the ROM disk in the image


class Forth:
    """A session: the ROM booted, F pressed."""

    def __init__(self, rom=ROM, **kw):
        self.w = wbwsim.Wbw(rom, **kw)
        self.w.boot()
        self.bad = []
        self.log = []
        self.start = self.send('f')

    def send(self, line):
        text, ok = self.w.send(line)
        self.log.append(text)
        if not ok:
            self.bad.append('%r: still busy: %r' % (line, text[-200:]))
        return text

    def out(self, line):
        """The output of a line, without its echo and the ok."""
        return storage.normal(self.send(line), line)

    def expect(self, line, want):
        got = self.out(line)
        if (not want.fullmatch(got)) if hasattr(want, 'fullmatch') else got != want.upper():
            self.bad.append('%s: %r, not %r' % (line, got, want))

    def started(self, text='Loading FORTH.LIB .. done (help lists what is in it)\n'):
        if text not in self.start:
            self.bad.append('start: %r' % self.start)


def patched(tmp, name, change):
    """A copy of the ROM with its ROM disk changed by change(bytearray)."""
    rom = bytearray(open(ROM, 'rb').read())
    disk = rom[DISK:]
    change(disk)
    path = os.path.join(tmp, name)
    open(path, 'wb').write(rom[:DISK] + disk)
    return path


def entries(disk):
    return [i for i in range(0, 256 * 32, 32) if disk[i] == 0 and
            bytes(c & 0x7F for c in disk[i + 1:i + 12]) == b'FORTH   LIB']


# ---- the tests: each returns (list of failures, log) ----------------------

def t_image(tmp):
    """The ROM holds what is built here."""
    rom = open(ROM, 'rb').read()
    bad = []
    kernel = open(os.path.join(ROOT, 'forth/camel80wbw.bin'), 'rb').read()
    at = rom.find(kernel)
    if not 3 * 32768 <= at < 4 * 32768 - len(kernel):
        bad.append('kernel: not in ROM bank 3 (%d); run make romwbw' % at)
    lib = open(os.path.join(HERE, 'FORTH.LIB'), 'rb').read()
    if rom.find(lib) < DISK:
        bad.append('FORTH.LIB: not on the ROM disk; run make romwbw')
    return bad, []


def t_words(tmp):
    f = Forth(ram=BLK)
    f.started()
    if not f.w.custom or 'MrZ80 RomWBW, custom instructions' not in f.start:
        f.bad.append('not built with the custom instructions: %r' % f.start)
    # Every word the bare-metal version has after `blocks`, but for the ones
    # that load its blocks
    names = set()
    for n in [0, 1, 8] + list(range(64, 99)):
        text = open(BLK, 'rb').read()[n * 1024:n * 1024 + 1024]
        for i in range(0, 1024, 64):
            line = text[i:i + 64].decode('latin1')
            line = re.split(r'(?:^|\s)\\\s', line)[0]
            names.update(re.findall(r'(?:^|\s)(?::|VARIABLE|CONSTANT|CREATE|DEFER)\s+(\S+)', line))
    names -= {'blocks', '\\', '('}
    listed = set(f.send('WORDS').split())
    for name in sorted(names - listed):
        if re.search(re.escape(name) + r'\?\s*$', f.send("' " + name + ' DROP')):
            f.bad.append('missing word ' + name)
    if len(names) < 100:
        f.bad.append('only %d names found in the blocks' % len(names))
    return f.bad, f.log


def t_packages(tmp):
    f = Forth(ram=BLK)
    f.started()
    f.expect('DEPTH .', '0')
    f.expect('HERE INIT HERE - .', 'THE LIBRARY IS ALREADY LOADED. 0')
    size = re.compile(r'\w+\.\. \d+ BYTES')
    for name in ('see', 'disasm', 'editor', 'screen', 'timing', 'perf', 'mmu'):
        f.expect(name, size)
    f.expect('DEPTH .', '0')
    f.expect('BASE @ DECIMAL .', '10')
    f.expect('SEE BOUNDS', ': BOUNDS OVER + SWAP ;')
    f.expect('HEX 200 1 DISASM DECIMAL', re.compile('0200: JP [0-9A-F]+H'))
    f.expect('help', re.compile('.*PREPARING A DISK.*'))
    f.expect('0 LISTT', re.compile('.*CORE.FTH.*HELP.FTH.*'))
    f.expect('PERF? .', '-1')
    f.expect(': T PERF-START PERF-DELTA 4 PERF@ 1000 0 D- NIP 0< . ;', '')
    f.expect('T', '-1')
    f.expect('PERF-START PERF-STOP', re.compile('.*CACHE READ HITS.*T-STATES.*INTERRUPTS.*'))
    f.expect('mmu.', re.compile('.*FRAME 3 X[0-9A-F]+'))
    # Words of RomWBW's own Forth
    f.expect('0 0 63520 8 API DROP DROP 2DROP', '')
    f.expect('PLATFORM . HBIOS? .', '195 -1')
    f.expect('0 0 61696 8 SVC DROP DROP . DROP 0 0 61696 8 API DROP DROP . DROP',
             re.compile(r'(\d+) \1'))                 # the HBIOS version
    f.expect('1 2 2>R 3 2R> . . .', '2 1 3')
    f.expect('70000 0 D. -5 -1 D. 1 1 D.', '4464 -5 65537')
    f.expect('16960 15 3 7 M*/ D.', '428571')
    f.expect('16960 15 -3 7 M*/ D.', '-428571')
    f.expect('-7 -1 5 2 M*/ D.', '-17')
    f.expect('-1 32767 30000 30000 M*/ D.', '2147483647')
    f.expect('200 P@ DROP 7 255 P!', '')
    # 100 ms by both clocks
    f.expect(': W US@ BEGIN US@ 2OVER D- 34464 1 D- NIP 0< 0= UNTIL 2DROP ;', '')
    f.expect("' W utimed 1 1000 M*/ D.", re.compile(r'10\d'))
    f.expect("' W timed D.", re.compile(r'10\d'))
    f.expect('CREATE B 300 ALLOT B 300 65 FILL 3000 >PHYS B 300 MEM>PHYS '
             'B 300 ERASE 3000 >PHYS B 300 PHYS>MEM B C@ . B 299 + C@ .', '65 65')
    # Errors come back to the prompt, on the volume that was current
    f.expect('0 3 VOLUME', '')
    f.expect('NOSUCH', 'NOSUCH?')
    f.expect('see VOL.', re.compile(r'SEE\.\. \d+ BYTES SLICE 0 UNIT 3'))
    f.expect('help VOL.', re.compile('.*SLICE 0 UNIT 3'))
    return f.bad, f.log


def t_speed(tmp):
    """HBIOS follows the CPU speed, reports it and sets it."""
    bad, log = [], []
    mhz, khz = (10, 17, 25), (10000, 16667, 25000)
    waits = []

    def hcb(f):
        """What HBIOS believes, from its bank: MHz, kHz and the delay scaler."""
        def b(a):
            mem, i = f.w._where(0x80000 + a)
            return mem[i]
        # DELAY: LD A,(CPUSCL) / DEC A / JR NZ,$-1 / RET
        for a in range(0x200, 0x7FF0):
            if b(a) == 0x3A and [b(a + i) for i in range(3, 7)] == [0x3D, 0x20, 0xFD, 0xC9]:
                scale = b(b(a + 1) | b(a + 2) << 8)
                break
        else:
            scale = None
        return b(0x108), b(0x109) | b(0x10A) << 8, scale

    def follows(f, n, what):
        if hcb(f) != (mhz[n], khz[n], mhz[n] - 2):
            f.bad.append('%s: HBIOS believes %r' % (what, hcb(f)))

    info = '0 0 63728 8 API DROP DROP U. 255 AND .'
    get = '0 0 63731 8 API 8 RSHIFT . DROP DROP 255 AND .'
    put = '%d 0 63987 8 API 8 RSHIFT . DROP 2DROP'
    for n in range(3):
        f = Forth(speed=n)
        f.started()
        if '@ %d.%03dMHz' % divmod(khz[n], 1000) not in f.w.text():
            f.bad.append('speed %d: the banner says something else' % n)
        follows(f, n, 'start at %d' % n)
        f.expect(info, '%d %d' % (khz[n], mhz[n]))
        f.expect(get, '0 %d' % n)
        # No SD card: HBIOS waits a set time for it
        f.expect("CREATE B1 512 ALLOT : W 0 0 B1 SDSEC@ DROP ;", '')
        f.send('timing')
        ms = f.out("' W utimed 1 1000 M*/ D.")
        waits.append(int(ms) if ms.isdigit() else 0)
        bad += f.bad
        log += f.log
    if max(waits) > 1.25 * min(waits) or min(waits) < 50:
        bad.append('waiting for an SD card: %r ms at the three speeds' % waits)
    # Changes while it runs; between OSD and calls the latest counts
    f = Forth()
    for n in (2, 0, 1, 2, 1, 0):
        f.w.periph.set_osd(n)
        f.w.settle(ms=45)
        follows(f, n, 'OSD to %d' % n)
        f.expect(get, '0 %d' % n)
        f.expect(put % ((n + 1) % 3), '0')
        follows(f, (n + 1) % 3, 'set from %d' % n)
        f.expect(info, '%d %d' % (khz[(n + 1) % 3], mhz[(n + 1) % 3]))
        if f.w.periph.speed != 0x80 | (n + 1) % 3:
            f.bad.append('set from %d: the port reads %02X' % (n, f.w.periph.speed))
    f.expect(put % 255, '0')                      # no change
    f.expect(put % 3, '255')                       # there is no quad speed
    f.expect(get, '0 1')
    f.expect('0 216 P!', '')                      # a program gives the speed back
    f.w.settle(ms=45)
    follows(f, 0, 'back to the OSD')
    bad += f.bad
    log += f.log
    f = Forth(speed_port=False)
    follows(f, 0, 'no port')
    f.expect(info, '10000 10')
    f.expect('0 0 63731 8 API 8 RSHIFT . 2DROP DROP', '255')
    f.expect(put % 2, '255')
    follows(f, 0, 'no port, after a set')
    return bad + f.bad, log + f.log


def t_units(tmp):
    """No media, then the RAM disk, the ROM disk and BYE."""
    f = Forth()
    f.started()
    f.expect('1 MOUNT', re.compile('.*'))
    f.expect('2 MOUNT', re.compile('.*'))
    f.expect('3 MOUNT', '')
    f.expect('.UNITS', '0 ROM LIBRARY %d BLOCKS 1 CARD IMAGE 0 SLICES ' % (LIBSECS // 2) +
             '2 SD CARD 0 SLICES 3 RAM DISK 8192 BLOCKS')
    f.expect('CREATE B1 512 ALLOT CREATE B2 512 ALLOT', '')
    f.expect('0 0 B1 IMGSEC@ .', '-1')
    f.expect('0 0 B1 SDSEC@ .', '-1')
    f.expect('0 0 B1 LIBSEC! .', '-1')
    f.expect('0 0 B1 LIBSEC@ . %d 0 B1 LIBSEC@ . %d 0 B1 LIBSEC@ . 0 1 B1 LIBSEC@ .'
             % (LIBSECS - 1, LIBSECS),
             '0 0 -1 -1')
    f.expect('B1 512 165 FILL 16383 0 B1 RDSEC! . 16383 0 B2 RDSEC@ . B2 511 + C@ .',
             '0 0 165')
    f.expect('16384 0 B1 RDSEC@ .', '-1')
    if f.w.rd[-512:] != b'\xa5' * 512:
        f.bad.append('RAM disk: the last sector was not written')
    f.expect('0 3 VOLUME 5 BUFFER 1024 66 FILL UPDATE FLUSH EMPTY-BUFFERS 5 BLOCK C@ .', '66')
    if f.w.rd[5 * 1024:6 * 1024] != b'B' * 1024:
        f.bad.append('RAM disk: block 5 was not written')
    f.expect('0 0 VOLUME 5 BLOCK DROP UPDATE FLUSH', re.compile('.+'))
    f.expect('EMPTY-BUFFERS 1 2 + .', '3')
    again = f.send('bye')
    if 'Boot [' not in again:
        f.bad.append('bye: %r' % again)
    f.start = f.send('f')
    f.started()
    f.expect('1 2 + .', '3')
    return f.bad, f.log


def t_readonly(tmp):
    """A read-only image; an image that appears later."""
    img = os.path.join(tmp, 'ro.img')
    storage.make_image(img)
    f = Forth()
    f.started()
    f.expect('CREATE B1 512 ALLOT IMGSIZE D.', '0')
    f.w.img = wbwsim.BlockDev(img, readonly=True)
    f.expect('1 MOUNT IMGSIZE D.', str(storage.D1_SECTORS))
    f.expect('1 1 VOLUME VOL.', 'SLICE 1 UNIT 1')
    # HBIOS reports a failed disk access itself (at its default message level)
    f.expect('5000 0 B1 IMGSEC@ . 5000 0 B1 IMGSEC! .',
             '0 MRZ80SD0: READ-ONLY [WRITE @ LBA=0x00001388]-1')
    f.w.img = wbwsim.BlockDev(None)
    f.expect('IMGSIZE D. 0 0 B1 IMGSEC@ .', '0 -1')
    return f.bad, f.log


def t_consoles(tmp):
    """The three consoles as HBIOS units; the video terminal and the second serial
    port chosen by typing at them in the boot loader; a core without the latter."""
    bad, log = [], []
    unit = re.compile(r'ACIA(\d): IO=0x(\w\w) ACIA MODE=9600,8,N,1')
    for ports in (3, 2):
        w = wbwsim.Wbw(ROM, ports=ports)
        w.boot()
        found = unit.findall(w.text())
        if found != [('0', '82'), ('1', '80'), ('2', '84')][:ports]:
            bad.append('%d ports: HBIOS found %r' % (ports, found))
    for name in ('video', 'serial2'):
        f = Forth.__new__(Forth)
        f.w, f.bad, f.log = wbwsim.Wbw(ROM), [], []
        f.w.boot()
        f.w.con = getattr(f.w, name)
        # Two spaces on another console make it the boot loader's console
        f.w.con.typed.extend(b'  ')
        f.w.settle()
        f.start = f.send('f')
        f.started()
        others = [a for a in f.w.acia if a is not f.w.con]
        n = [len(a.out) for a in others]
        f.expect('1 2 + .', '3')
        if [len(a.out) for a in others] != n:
            f.bad.append(name + ': output on another console too')
        # The other serial port through HBIOS: unit 2, or 0 if that is the console
        u, port = (2, f.w.serial2) if name == 'video' else (0, f.w.serial)
        f.expect('0 65 %d 8 API 2DROP 2DROP' % (0x100 + u), '')    # BF_CIOOUT
        if port.out[-1:] != b'A':
            f.bad.append('unit %d: sent %r' % (u, bytes(port.out[-9:])))
        port.typed.extend(b'Z')
        f.expect('0 0 %d 8 API DROP DROP . DROP' % u, '90')        # BF_CIOIN
        bad += f.bad
        log += f.log
    return bad, log


def t_library(tmp):
    """Without the library, with an error in it, and moved in the directory."""
    bad, log = [], []

    def gone(disk):
        for i in entries(disk):
            disk[i] = 0xE5

    def broken(disk):
        at = disk.index(b': BOUNDS ')
        disk[at:at + 9] = b'NO-SUCH X'

    def moved(disk):                # to the end of the directory, last part first
        for k, i in enumerate(entries(disk)):
            e = bytes(disk[i:i + 32])
            disk[i] = 0xE5
            j = 255 * 32 - k * 32
            disk[j:j + 32] = e
    f = Forth(patched(tmp, 'gone.rom', gone))
    f.started('FORTH.LIB is not on the ROM disk.')
    f.expect('1 2 + .', '3')
    f.expect(': T 5 0 DO I . LOOP ; T', '0 1 2 3 4')
    bad, log = bad + f.bad, log + f.log
    f = Forth(patched(tmp, 'broken.rom', broken))
    f.started('NO-SUCH?')
    f.started('in line 2')
    f.expect('1 2 + .', '3')
    bad, log = bad + f.bad, log + f.log
    f = Forth(patched(tmp, 'moved.rom', moved))
    f.started()
    f.expect('LIBSIZE D.', str(LIBSECS))
    return bad + f.bad, log + f.log


def t_storage(tmp):
    """forth/storage/test/scenario.fth, against the bare-metal kernel."""
    files = []
    for who in ('camel', 'wbw'):
        img, sd = (os.path.join(tmp, '%s.%s' % (who, x)) for x in ('img', 'sd'))
        if files:
            shutil.copy(blank, img)
        else:
            storage.make_image(img)
            blank = img + '.orig'
            shutil.copy(img, blank)
        with open(sd, 'wb') as h:
            h.truncate(storage.D2_SECTORS * 512)
        files.append((img, sd))
    want = storage.run_camel(*files[0])
    f = Forth(img=files[1][0], sd=files[1][1])
    f.started()
    lines = list(storage.scenario())
    for line, w in zip(lines, want):
        # The bare-metal kernel's unit 0, the RAM disk, is unit 3 here
        if line.startswith('300 BLOCK 1024'):
            f.send('0 3 VOLUME')
        got = f.out(line)
        if line == '300 BLOCK 20 TYPE':
            f.send('0 0 VOLUME')
        if line == '.UNITS':
            cut = lambda t: re.sub('^.*?(?=1 CARD)| 3 RAM.*', '', t)
            got, w = cut(got), cut(w)
        if got != w:
            f.bad.append('%s\n    bare metal %r\n    RomWBW     %r' % (line, w, got))
    for a, b in zip(*files):
        if open(a, 'rb').read() != open(b, 'rb').read():
            f.bad.append('the disks differ: ' + os.path.basename(b))
    f.bad += storage.check_sd(files[1][1])
    print('storage scenario: %d lines' % len(lines))
    return f.bad, f.log


TESTS = [t_image, t_words, t_packages, t_speed, t_units, t_readonly, t_consoles, t_library, t_storage]


def run(test):
    with tempfile.TemporaryDirectory(prefix='wbwcheck-') as tmp:
        return test(tmp)


def main():
    failed = 0
    with ProcessPoolExecutor() as pool:
        for test, (bad, log) in zip(TESTS, pool.map(run, TESTS)):
            print('%-12s %s' % (test.__name__[2:], 'FAILED' if bad else 'ok'))
            for b in bad:
                print('  ' + b)
            if VERBOSE:
                print(''.join(log))
            failed += bool(bad)
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
