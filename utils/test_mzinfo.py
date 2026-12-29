#!/usr/bin/env python3
"""Run MZINFO.COM in the `z80` Python emulator against a model of the MrZ80
hardware (MMU frame registers, front-panel sense ports, PSG, timers, RTC) and
a stub HBIOS and BDOS, and check its output.

    python3 utils/test_mzinfo.py [path/to/mzinfo.com]

Needs the emulator package (pip install --user z80).  Exits 1 on any failure.
"""
import os, sys
import z80

HERE = os.path.dirname(os.path.abspath(__file__))
BDOS_ADDR = 0xFE00
HB_IDENT = 0xFE80          # 'W', ~'W' signature, pointed to by (FFFC)


class Sim:
    def __init__(self, com, platform=29, hbios=True, ver=0x3510, nrom=16,
                 nram=64, bios=0x80, user=0xBE, frames=(0x9C, 0x9D, 0x9E, 0x9F),
                 snd=1, sndch=3, hbfreq=50):
        self.m = m = z80.Z80Machine()
        self.platform, self.ver = platform, ver
        self.nrom, self.nram, self.bios, self.user = nrom, nram, bios, user
        self.frames = list(frames)
        self.out = bytearray()
        self.ports = {}                    # fixed read values
        self.psg = [[0] * 256, [0] * 256]  # two chips, register file
        self.psgsel = [0, 0]
        self.rtc = [0] * 128
        self.rtcix = 0
        self.ms = 0
        self.lat = 0
        self.tick = 0
        self.tickl = []
        self.tickp = 0
        self.writes = []
        self.osdspeed = 0
        self.files = {}                    # 'NAME    EXT' -> bytes
        self.fpos = 0
        self.dma = 0x80
        self.keys = None                   # polls before a key is 'pressed'
        self.polls = 0
        self.events = []                   # (ms, device, register, value)
        self.snd, self.sndch, self.hbfreq = snd, sndch, hbfreq
        self.hbt = 0                       # HBIOS ticks: one per timer call
        self.hbvol = self.hbper = 0
        self.hbresets = []                 # units reset
        self.hbplays = []                  # (tick, unit, channel, period, volume)
        com = open(com, 'rb').read()
        m.set_memory_block(0x100, com)
        m.set_memory_block(0x0005, bytes([0xC3, BDOS_ADDR & 255, BDOS_ADDR >> 8]))
        m.set_memory_block(0x0007, bytes([0xFE]))        # TPA top page marker
        m.set_memory_block(0x0008, bytes([0xC9]))        # RST 08 stub
        m.set_memory_block(BDOS_ADDR, bytes([0xC9]))
        if hbios:
            m.set_memory_block(HB_IDENT, bytes([ord('W'), 0xA8]))
        m.set_memory_block(0xFFFC, bytes([HB_IDENT & 255, HB_IDENT >> 8]))
        m.set_input_callback(self._in)
        m.set_output_callback(self._out)
        for a in (0x0000, 0x0008, BDOS_ADDR):
            m.set_breakpoint(a)
        m.sp = 0xF000
        m.set_memory_block(0xEFFE, bytes([0, 0]))        # return to 0000 = exit
        m.sp = 0xEFFE
        m.pc = 0x100

    def tail(self, text):
        t = (' ' + text).encode() if text else b''
        self.m.set_memory_block(0x80, bytes([len(t)]) + t)

    # ---- hardware model -------------------------------------------------
    def _in(self, port):
        p = port & 0xFF
        if 0xB0 <= p <= 0xB3:
            return self.frames[p - 0xB0] & 255
        if 0xB4 <= p <= 0xB7:
            return self.frames[p - 0xB4] >> 8
        if p in (0x50, 0x51):
            return self.psg[0][self.psgsel[0]] if self.psgsel[0] < 0x9A else 0xFF
        if p in (0x68, 0x60):
            return self.psg[1][self.psgsel[1]] if self.psgsel[1] < 16 else 0xFF
        if p == 0x71:
            return self.rtc[self.rtcix]
        if 0xC0 <= p <= 0xC3:
            return (self.lat >> (8 * (p - 0xC0))) & 255
        if p == 0xD4:
            v = (self.tick >> (8 * self.tickp)) & 255
            self.tickp = (self.tickp + 1) & 3
            return v
        return self.ports.get(p, 0)

    def _out(self, port, v):
        p = port & 0xFF
        self.writes.append((p, v))
        if p == 0x50:
            self.psgsel[0] = v
        elif p == 0x68:
            self.psgsel[1] = v
        elif p == 0x51:
            self.psg[0][self.psgsel[0]] = v
            self.events.append((self.ms, 1, self.psgsel[0], v))
        elif p == 0x60:
            self.psg[1][self.psgsel[1]] = v
            self.events.append((self.ms, 2, self.psgsel[1], v))
        elif p == 0xC0:
            self.lat = self.ms                # the snapshot read back at C0..C3
            self.ms += 1                      # one latch = one millisecond
        elif p == 0x70:
            self.rtcix = v & 0x7F
        elif p == 0xD4:
            self.tickp = 0
        elif p == 0xA0:
            self.ports[0xA0] = v
        elif p == 0xA4:
            self.ports[0xA4] = v & 0x0F       # mode: bits 7:4 read 0
        elif p == 0xA7:
            self.ports[0xA7] = v & 7          # 3-bit register
        elif p == 0xD8 and self.ports.get(0xD8, 0) != 0xFF:
            # CPU speed: bit 7 = software's choice, else the OSD's
            self.ports[0xD8] = (v & 0x83 if v & 0x80 else self.osdspeed) \
                | self.ports.get(0xD8, 0) & 0x40

    # ---- run ------------------------------------------------------------
    def _ret(self):
        m = self.m
        m.pc = m.memory[m.sp] | m.memory[m.sp + 1] << 8
        m.sp += 2

    def run(self, limit=200000):
        m = self.m
        for _ in range(limit):
            m.ticks_to_stop = 2000000
            m.run()
            if m.pc == 0x0000:
                return self.out.decode('latin1').replace('\r', '')
            if m.pc == BDOS_ADDR:
                self._bdos()
                self._ret()
            elif m.pc == 0x0008:
                self._hbios()
                self._ret()
            else:
                continue                       # tick limit, not a stub
            m.step_over_breakpoint()
        raise RuntimeError('did not finish')

    def _bdos(self):
        m = self.m
        c = m.c
        if c == 2:
            self.out.append(m.e)
        elif c == 26:
            self.dma = m.de
        elif c == 15:                                    # open
            name = bytes(m.memory[m.de + 1:m.de + 12]).decode('latin1')
            self.cur = self.files.get(name)
            self.fpos = 0
            m.a = 0 if self.cur is not None else 0xFF
        elif c == 20:                                    # read sequential
            rec = self.cur[self.fpos:self.fpos + 128]
            if not rec:
                m.a = 1
            else:
                m.set_memory_block(self.dma, rec.ljust(128, b'\x1a'))
                self.fpos += 128
                m.a = 0
        elif c == 16:
            m.a = 0
        elif c == 6 and m.e == 0xFF:                     # any key?
            self.polls += 1
            m.a = ord('x') if self.keys is not None and self.polls > self.keys else 0

    def _hbios(self):
        m = self.m
        b, c = m.b, m.c
        if b == 0xF1:                                    # SYSVER
            m.de, m.l, m.a = self.ver, self.platform, 0
        elif (b, c) == (0xF8, 0xF2):                     # BNKINFO
            m.d, m.e, m.a = self.bios, self.user, 0
        elif (b, c) == (0xF8, 0xF1):                     # MEMINFO
            m.d, m.e, m.a = self.nrom, self.nram, 0
        elif (b, c) == (0xF8, 0xF0):                     # CPUINFO
            m.h, m.l, m.de, m.a = 1, 10, 10000, 0
        elif (b, c) == (0xF8, 0xF5):                     # APPBNKS
            m.h, m.l, m.a = 0xB3, 11, 0
        elif (b, c) == (0xF8, 0xD0):                     # SYSGET TIMER
            self.hbt += 1
            m.de, m.hl, m.c, m.a = self.hbt >> 16, self.hbt & 0xFFFF, self.hbfreq, 0
        elif (b, c) == (0xF8, 0x50):                     # SYSGET SNDCNT
            m.e, m.a = self.snd, 0
        elif b == 0x55:                                  # SNDQUERY (CHCNT)
            m.b, m.a = self.sndch, 0 if c < self.snd else 0xFF
        elif b == 0x50:                                  # SNDRESET
            self.hbresets.append(c)
            m.a = 0
        elif b == 0x51:                                  # SNDVOL
            self.hbvol = m.l
            m.a = 0
        elif b == 0x52:                                  # SNDPRD
            self.hbper = m.hl
            m.a = 0
        elif b == 0x54:                                  # SNDPLAY
            self.hbplays.append((self.hbt, c, m.d, self.hbper, self.hbvol))
            m.a = 0
        else:
            raise RuntimeError('HBIOS call %02X %02X' % (b, c))


def run(com, args='', **kw):
    s = Sim(com, **kw)
    s.tail(args)
    return s, s.run()


FAILS = []


def check(name, text, *needles, absent=()):
    bad = [n for n in needles if n not in text] + \
          ['(absent) ' + n for n in absent if n in text]
    if bad:
        FAILS.append(name)
        print('FAIL', name)
        for n in bad:
            print('   missing:', n)
        print(text)
    else:
        print('PASS', name)


def main():
    com = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'mzinfo.com')

    s, t = run(com)
    check('where', t,
          'MZINFO 1.2', 'HBIOS bank 80h, user bank BEh',
          '0000-3FFF  009C  0270000   RAM bank BEh +0000h  (user bank)',
          '4000-7FFF  009D  0274000   RAM bank BEh +4000h  (user bank)',
          '8000-BFFF  009E  0278000   RAM bank BFh +0000h  (common)',
          'C000-FFFF  009F  027C000   RAM bank BFh +4000h  (common)',
          'physical 0270100', '  B 0 0270100 X')

    s, t = run(com, 'WHERE', frames=(0x9C, 0x9D, 0x9E, 0x9F), bios=0xBE, user=0xBD)
    check('where, bank is the HBIOS bank', t, 'RAM bank BEh +0000h  (HBIOS bank)')

    s, t = run(com, 'ADDR 0100')
    check('addr 0100', t, 'frame 0', 'page 009C', 'physical 0270100', 'RAM bank BEh +0100h')
    s, t = run(com, 'addr c123')
    check('addr C123 (lower case)', t, 'frame 3', 'page 009F', 'physical 027C123', 'RAM bank BFh +4123h')
    s, t = run(com, 'A 4000', frames=(0x9C, 0x1E00, 0x9E, 0x9F))
    check('addr via prefix, RAM-disk page', t, 'physical 7800000', 'SDRAM RAM-disk image area')
    s, t = run(com, 'ADDR 8000', frames=(0x9C, 0x9D, 0x2000, 0x9F))
    check('addr in block RAM', t, 'physical 8000000', 'block RAM (FPGA)')
    s, t = run(com, 'ADDR', )
    check('addr without argument', t, 'Missing address')

    s, t = run(com, 'BANK BE 0100')
    check('bank BE 0100', t, 'physical 0270100', 'B 0 0270100 X')
    s, t = run(com, 'BANK 80 1234')
    check('bank 80 1234', t, 'physical 0081234')
    s, t = run(com, 'BANK 02 4000')
    check('bank 02 4000 (ROM)', t, 'physical 0014000')
    s, t = run(com, 'BANK 90 7FFF')
    check('bank 90 7FFF', t, 'page 0041', 'physical 0107FFF')
    s, t = run(com, 'BANK C0 0')
    check('bank out of range', t, 'No such bank')
    s, t = run(com, 'BANK BE 8000')
    check('offset out of range', t, 'No such bank')

    s = Sim(com)
    s.ports.update({0xFF: 0x80, 0xFE: 0x01, 0xFD: 0x00, 0xFC: 0xA5, 0xFB: 0x07,
                    0xA0: 0xFF, 0xA4: 0x03, 0xA7: 0x02})
    s.tail('PANEL')
    t = s.run()
    check('panel', t, '(FFh) = 80h  1000 0000', '(FEh) = 01h  0000 0001',
          '(FCh) = A5h  1010 0101', 'S31..S0 = 800100A5h', 'cursor (FBh) = 07h',
          'PHYS switch (S31)    = on', 'brightness A0h = FFh', 'framebuffer, lamps SNAPSHOT',
          'profile A7h = 2')
    s, t = run(com, 'P')
    check('panel with nothing connected', t, 'S31..S0 = 00000000h', 'PHYS switch (S31)    = off',
          'mirror, lamps SNAPSHOT')
    for a4, lab in [(0x06, 'mode A4h = 06h (mirror, lamps LED)'),
                    (0x0B, 'mode A4h = 0Bh (framebuffer, lamps INCANDESCENT)'),
                    (0x0E, 'lamps reserved (as LED)')]:
        s = Sim(com)
        s.ports[0xA4] = a4
        s.tail('PANEL')
        t = s.run()
        check('panel shows lamp model of A4 = %02X' % a4, t, lab)

    # SPEED: port D8h
    for arg, was, osd, want, wr in [
            ('SPEED', 0x00, 0, 'CPU speed (D8h): 10 MHz (OSD)\n', None),
            ('SP', 0x82, 0, 'CPU speed (D8h): 25 MHz (software)\n', None),
            ('SPEED', 0xC1, 0, '16.7 MHz (software), held at 10 MHz by an SSP data breakpoint', None),
            ('SPEED 25', 0x00, 0, '10 MHz (OSD) -> 25 MHz (software)', 0x82),
            ('speed 16.7', 0x82, 0, '25 MHz (software) -> 16.7 MHz (software)', 0x81),
            ('SP 16', 0x02, 2, '25 MHz (OSD) -> 16.7 MHz (software)', 0x81),
            ('SP 10', 0x01, 1, '16.7 MHz (OSD) -> 10 MHz (software)', 0x80),
            ('SP OSD', 0x80, 2, '10 MHz (software) -> 25 MHz (OSD)', 0x00),
            ('SP o', 0x82, 1, '25 MHz (software) -> 16.7 MHz (OSD)', 0x00),
            ('SP +', 0x00, 0, '-> 16.7 MHz (software)', 0x81), ('SP +', 0x81, 0, '-> 25 MHz', 0x82),
            ('SP +', 0x82, 0, '-> 25 MHz', 0x82), ('SP -', 0x02, 2, '-> 16.7 MHz', 0x81),
            ('SP -', 0x80, 0, '-> 10 MHz', 0x80)]:
        s = Sim(com)
        s.ports[0xD8], s.osdspeed = was, osd
        s.tail(arg)
        t = s.run()
        check('%s from %02X' % (arg, was), t, want)
        check('  writes D8 = %s' % wr, str([v for p, v in s.writes if p == 0xD8]),
              str([] if wr is None else [wr]))
    for arg in ['SP 1', 'SP 2', 'SP 0', 'SP 50', 'SP 25 1', 'SP 255', 'SP x']:
        s, t = run(com, arg)
        check('%s rejected' % arg, t, 'Give 10, 16.7 or 25')
        check('  writes nothing', str([w for w in s.writes if w[0] == 0xD8]), '[]')
    for arg in ['SPEED 25', 'SYS']:
        s = Sim(com)
        s.ports[0xD8] = 0xFF
        s.tail(arg)
        t = s.run()
        check('%s on a core without the port' % arg, t,
              *(['no CPU speed port'] if arg != 'SYS' else ['Memory:']), absent=('running at', '->'))
        check('  writes nothing', str([w for w in s.writes if w[0] == 0xD8]), '[]')
    s = Sim(com)
    s.ports[0xD8] = 0x82
    s.tail('SYS')
    check('SYS shows the real speed', s.run(), 'HBIOS believes 10000 kHz', 'running at 25 MHz (software)')

    def panel(arg, ports=None):
        s = Sim(com)
        s.ports.update(ports or {})
        s.tail('PANEL ' + arg)
        t = s.run()
        return t, [(p, v) for p, v in s.writes if p in (0xA0, 0xA4, 0xA7)]

    for arg, a0, want, wr in [
            ('BRIGHTNESS 100', 50, '50 -> 100', 100), ('bri 0', 50, '50 -> 0', 0),
            ('B 255', 50, '50 -> 255', 255), ('B +', 50, '50 -> 70', 70),
            ('B +', 250, '250 -> 255', 255), ('B +', 255, '255 -> 255', 255),
            ('B -', 100, '100 -> 80', 80), ('B -', 10, '10 -> 0', 0),
            ('B -', 0, '0 -> 0', 0)]:
        t, w = panel(arg, {0xA0: a0})
        check('panel %s from %d' % (arg, a0), t, 'Brightness (A0h): ' + want)
        check('  writes A0 = %d' % wr, str(w), str([(0xA0, wr)]))
    for arg, a7, want, wr in [
            ('PROFILE 5', 2, '2 -> 5', 5), ('PRO 0', 7, '7 -> 0', 0), ('P 7', 0, '0 -> 7', 7),
            ('P +', 3, '3 -> 4', 4), ('P +', 7, '7 -> 7', 7), ('P -', 3, '3 -> 2', 2),
            ('P -', 0, '0 -> 0', 0), ('P +', 0x0A, '2 -> 3', 3)]:
        t, w = panel(arg, {0xA7: a7})
        check('panel %s from %d' % (arg, a7), t, 'Profile (A7h): ' + want)
        check('  writes A7 = %d' % wr, str(w), str([(0xA7, wr)]))
    for arg in ['BRIGHTNESS 256', 'B 1000', 'B x', 'B -5', 'B 12x', 'B ++', 'P +1', 'PROFILE 8',
                'P 99', 'P q']:
        t, w = panel(arg)
        lim = '7' if arg.upper().startswith('P') else '255'
        check('panel %s rejected' % arg, t, 'Give a number from 0 to ' + lim)
        check('  writes nothing', str(w), '[]')
    for arg, port, v, lab in [('BRIGHTNESS', 0xA0, 173, 'Brightness (A0h): 173'), ('B', 0xA0, 0, 'Brightness (A0h): 0'),
                              ('PROFILE', 0xA7, 5, 'Profile (A7h): 5'), ('P', 0xA7, 0x0D, 'Profile (A7h): 5')]:
        t, w = panel(arg, {port: v})
        check('panel %s alone reports the value' % arg, t, lab, absent=('->', 'Give a number'))
        check('  and writes nothing', str(w), '[]')
    # PANEL LAMP: names (any prefix), 0-2, +/-; bits 1:0 of A4 survive
    for arg, a4, want, wr in [
            ('LAMP SNAPSHOT', 0x06, 'LED -> SNAPSHOT', 0x02),
            ('LAMP LED', 0x02, 'SNAPSHOT -> LED', 0x06),
            ('LAMP INCANDESCENT', 0x06, 'LED -> INCANDESCENT', 0x0A),
            ('L S', 0x07, 'LED -> SNAPSHOT', 0x03), ('L LE', 0x01, 'SNAPSHOT -> LED', 0x05),
            ('L INC', 0x04, 'LED -> INCANDESCENT', 0x08), ('lamp i', 0x00, 'SNAPSHOT -> INCANDESCENT', 0x08),
            ('L 0', 0x0A, 'INCANDESCENT -> SNAPSHOT', 0x02), ('L 1', 0x00, 'SNAPSHOT -> LED', 0x04),
            ('L 2', 0x06, 'LED -> INCANDESCENT', 0x0A),
            ('L +', 0x02, 'SNAPSHOT -> LED', 0x06), ('L +', 0x06, 'LED -> INCANDESCENT', 0x0A),
            ('L +', 0x0A, 'INCANDESCENT -> INCANDESCENT', 0x0A), ('L -', 0x0A, 'INCANDESCENT -> LED', 0x06),
            ('L -', 0x06, 'LED -> SNAPSHOT', 0x02), ('L -', 0x02, 'SNAPSHOT -> SNAPSHOT', 0x02),
            ('L +', 0x0E, 'reserved (as LED) -> INCANDESCENT', 0x0A),
            ('L -', 0x0E, 'reserved (as LED) -> SNAPSHOT', 0x02),
            ('L LED', 0xF2, 'SNAPSHOT -> LED', 0x06)]:
        t, w = panel(arg, {0xA4: a4})
        check('panel %s from %02X' % (arg, a4), t, 'Lamp model (A4h bits 3:2): ' + want)
        check('  writes A4 = %02X' % wr, str(w), str([(0xA4, wr)]))
    for arg in ['LAMP 3', 'L 9', 'L LEDX', 'L X', 'L SNAPSHOTS', 'L ++', 'L LED 1', 'L +1', 'L 01']:
        t, w = panel(arg, {0xA4: 0x06})
        check('panel %s rejected' % arg, t, 'Give SNAPSHOT, LED or INCANDESCENT')
        check('  writes nothing', str(w), '[]')
    for arg, a4, lab in [('LAMP', 0x06, 'LED'), ('L', 0x0B, 'INCANDESCENT'), ('LA', 0x01, 'SNAPSHOT'),
                         ('L', 0x0C, 'reserved (as LED)')]:
        t, w = panel(arg, {0xA4: a4})
        check('panel %s alone reports the model' % arg, t, 'Lamp model (A4h bits 3:2): ' + lab,
              absent=('->', 'Give'))
        check('  and writes nothing', str(w), '[]')
    t, w = panel('FROB')
    check('panel unknown subcommand', t, 'unknown subcommand', 'LAMP')
    t, w = panel('')
    check('panel plain still shows', t, 'Front panel sense ports')

    s, t = run(com, 'SYS')
    check('sys', t, 'RomWBW 3.5.1, platform 29', '10000 kHz (10 MHz)',
          '16 banks (512K) ROM, 64 banks (2048K) RAM',
          'HBIOS 80h, user BEh, apps B3h x 11',
          'RAM bank 80h = 0080000')

    s = Sim(com)
    for i, v in enumerate([0xFE, 0x00, 0xFD, 0x01, 0x00, 0x00, 0x1F, 0x31, 0x0F, 0x10, 0x00, 0x34, 0x12, 0x0A]):
        s.psg[0][i] = v
    s.psg[0][0x80:0x8A] = list(range(1, 11))
    s.psg[0][0x90:0x9A] = list(range(0x11, 0x1B))
    s.psg[1][0] = 0x55
    s.tail('PSG')
    t = s.run()
    check('psg', t, 'PSG 1 (select 50h, data 51h)', 'PSG 2 (select 68h, data 60h)',
          'R0-R15: FE 00 FD 01', 'A=0FE  B=1FD  C=000', 'noise=1F',
          'Tone on: -BC  noise on: A--', 'volume A/B/C=0F/10/00',
          'Envelope period=1234  shape=0A',
          'Stereo mixer L (80h-89h): 01 02 03 04 05 06 07 08 09 0A',
          'Stereo mixer R (90h-99h): 11 12 13 14 15 16 17 18 19 1A',
          'R0-R15: 55 00')
    sel = [v for p, v in s.writes if p == 0x50]
    check('psg select sequence', ' '.join('%02X' % v for v in sel),
          '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F 80 81', '99 00')

    def psg(arg, init=None):
        s = Sim(com)
        for (d, r), v in (init or {}).items():
            s.psg[d][r] = v
        s.tail('PSG ' + arg)
        return s.run(), s

    def regs(s, d, *rs):
        return [s.psg[d][r] for r in rs]

    t, s = psg('TONE 1 A 440')
    check('tone 1 A 440', t, '1 channel A: 440 Hz (period 254), volume 12')
    check('  regs', str(regs(s, 0, 0, 1, 8, 7)), str([254, 0, 12, 0x08]))
    t, s = psg('TONE 1 A 440', {(0, 7): 0x3F})
    check('  R7 keeps the other bits', str(regs(s, 0, 7)), str([0x3E]))
    t, s = psg('TONE 1 A 440', {(0, 7): 0xFF})
    check('  R7 keeps the I/O direction bits', str(regs(s, 0, 7)), str([0xFE]))
    t, s = psg('tone 2 c 1000 15')
    check('tone 2 C 1000 15', t, '2 channel C: 1000 Hz (period 112), volume 15')
    check('  regs on device 2', str(regs(s, 1, 4, 5, 10, 7)), str([112, 0, 15, 0x20]))
    check('  device 1 untouched', str(regs(s, 0, 4, 10, 7)), str([0, 0, 0]))
    check('  only device 2 ports used', str(sorted({p for p, v in s.writes})), str([0x60, 0x68]))
    t, s = psg('T 1 B 28 0')
    check('tone at the lowest frequency, volume 0', t, 'Hz (period 3995), volume 0')
    check('  period split over R2/R3', str(regs(s, 0, 2, 3, 9)), str([0x9B, 0x0F, 0]))
    t, s = psg('TONE 1 B 20000')
    check('tone at the highest frequency', t, 'period 6)')
    for a in ['TONE 1 A 27', 'TONE 1 A 20001', 'TONE 1 A 0']:
        t, s = psg(a)
        check('%s rejected' % a, t, 'Frequency must be 28 to 20000 Hz')
        check('  no register written', str(s.writes), '[]')
    for a in ['TONE', 'TONE 1', 'TONE 1 A', 'TONE 3 A 440', 'TONE 0 A 440', 'TONE 1 D 440',
              'TONE 1 AB 440', 'TONE 1 A abc', 'TONE 1 A 440 16', 'TONE 1 A 440 5 6',
              'TONE 1 A 99999', 'TONE 1 A 440x', 'FROB', '?']:
        t, s = psg(a)
        check('"PSG %s" shows usage' % a, t, 'PSG usage')
        check('  no register written', str(s.writes), '[]')

    init = {(d, r): 9 for d in (0, 1) for r in (8, 9, 10)}
    init.update({(0, 7): 0, (1, 7): 0})
    t, s = psg('OFF', init)
    check('off all', t, 'Silenced')
    check('  both chips silent', str(regs(s, 0, 8, 9, 10, 7) + regs(s, 1, 8, 9, 10, 7)),
          str([0, 0, 0, 0x3F, 0, 0, 0, 0x3F]))
    t, s = psg('OFF 2', init)
    check('off device 2', str(regs(s, 0, 8, 7) + regs(s, 1, 8, 9, 10, 7)), str([9, 0, 0, 0, 0, 0x3F]))
    t, s = psg('OFF 1 B', init)
    check('off 1 B', str(regs(s, 0, 8, 9, 10, 7) + regs(s, 1, 9)), str([9, 0, 9, 0x12, 9]))

    for mode, want, txt in [('TONE', 0x3D, 'tone on, noise off'), ('NOISE', 0x2F, 'tone off, noise on'),
                            ('BOTH', 0x2D, 'tone on, noise on'), ('OFF', 0x3F, 'tone off, noise off')]:
        t, s = psg('MIX 1 B ' + mode, {(0, 7): 0x3F, (0, 9): 7})
        check('mix 1 B ' + mode, t, txt, '(volume register 07h')
        check('  R7', str(regs(s, 0, 7)), str([want]))
    t, s = psg('MIX 2 C both', {(1, 7): 0xC0})
    check('mix keeps R7 bits 6-7', str(regs(s, 1, 7)), str([0xC0 | 0x00]))
    t, s = psg('MIX 2 A NO', {(1, 7): 0})
    check('mix, prefix of NOISE', str(regs(s, 1, 7)), str([0x01]))
    for a in ['MIX', 'MIX 1', 'MIX 1 A', 'MIX 1 A SOUND', 'MIX 1 A TONES', 'MIX 1 A TONE X']:
        t, s = psg(a)
        check('"PSG %s" shows usage' % a, t, 'PSG usage')
        check('  no register written', str(s.writes), '[]')

    t, s = psg('PAN 1 A LEFT')
    check('pan 1 A left', t, '1 channel A: left gain 96, right gain 32')
    check('  mixer regs', str(regs(s, 0, 0x80, 0x90)), str([96, 32]))
    t, s = psg('PAN 2 C RIGHT')
    check('  pan 2 C right: input 5 (F)', str(regs(s, 0, 0x85, 0x95)), str([32, 96]))
    check('  through device 1 ports', str(sorted({p for p, v in s.writes})), str([0x50, 0x51]))
    t, s = psg('PAN 2 B C')
    check('  pan centre (prefix)', str(regs(s, 0, 0x84, 0x94)), str([64, 64]))
    t, s = psg('PAN 1 B 10 200')
    check('pan with gains', t + str(regs(s, 0, 0x81, 0x91)), 'left gain 10, right gain 200', str([10, 200]))
    for a in ['PAN', 'PAN 1 A', 'PAN 1 A MIDDLE', 'PAN 1 A 5', 'PAN 1 A 256 1', 'PAN 1 A 1 256',
              'PAN 1 A LEFT 5', 'PAN 1 A 1 2 3']:
        t, s = psg(a)
        check('"PSG %s" shows usage' % a, t, 'PSG usage')
        check('  no register written', str(s.writes), '[]')

    t, s = psg('MASTER 100')
    check('master both', t, 'left 100, right 100')
    check('  regs', str(regs(s, 0, 0x86, 0x96)), str([100, 100]))
    t, s = psg('MASTER 50 255')
    check('master L R', str(regs(s, 0, 0x86, 0x96)), str([50, 255]))
    for a in ['MASTER', 'MASTER 256', 'MASTER x', 'MASTER 1 2 3']:
        t, s = psg(a)
        check('"PSG %s" shows usage' % a, t, 'PSG usage')
        check('  no register written', str(s.writes), '[]')
    t, s = psg('SHOW')
    check('psg show dumps', t, 'PSG 1 (select 50h', 'PSG 2 (select 68h')

    s = Sim(com)
    s.ms = 90061001
    s.tick = 123456
    s.ports.update({0xD0: 0x0A, 0xD1: 0x00, 0xD2: 0x3D})
    s.tail('TIMER')
    t = s.run()
    check('timer', t, '90061001 ms  =  1 d 01:01:01', 'interval 10 ms', 'status D2h = 3Dh',
          'EXPIRED RUNNING INTREQ IE AUTO', 'tick count (since the interval was programmed) 123456',
          absent=('OVERFLOW',))

    s = Sim(com)
    for i, v in {0: 0x07, 2: 0x45, 4: 0x13, 6: 4, 7: 0x02, 8: 0x12, 9: 0x26,
                 0x0A: 0x20, 0x0B: 0x02, 0x0D: 0x80}.items():
        s.rtc[i] = v
    s.tail('RTC')
    t = s.run()
    check('rtc (BCD)', t, '2026-12-02 13:45:07', 'A=20h  B=02h  D=80h', 'BCD')
    s = Sim(com)
    for i, v in {0: 7, 2: 45, 4: 13, 6: 4, 7: 2, 8: 12, 9: 26, 0x0B: 0x06, 0x0D: 0x80}.items():
        s.rtc[i] = v
    s.tail('R')
    t = s.run()
    check('rtc (binary)', t, '2026-12-02 13:45:07', 'binary')

    rt = os.path.join(os.path.dirname(com), 'rtttl.com')
    TAB = [27364, 25828, 24378, 23010, 21719, 20500, 19349, 18263, 17238, 16271, 15357, 14496]
    SEMI = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}

    def per(note, oct):            # the player's integer arithmetic
        n = SEMI[note[0]] + (1 if '#' in note else 0)
        return ((TAB[n] >> (oct + 1)) + 1) >> 1

    def hz(note, oct):
        n = SEMI[note[0]] + (1 if '#' in note else 0) + 12 * (oct - 4) - 9
        return 440 * 2 ** (n / 12)

    for note, oct in [('C', 4), ('A', 4), ('C', 5), ('G', 5), ('C#', 6), ('E', 6), ('B', 7), ('A', 7)]:
        ideal = 111860.75 / hz(note, oct)
        check('pitch table %s%d' % (note, oct), str(abs(per(note, oct) - ideal) <= 0.51 + ideal * 0.0004), 'True')

    def play(args, prog=rt, files=None, keys=None, **kw):
        s = Sim(prog, **kw)
        s.files = files or {}
        s.keys = keys
        s.tail(args)
        t = s.run()
        return t, s

    def notes(s, dev=1, ch=0):
        # (time, period) of each note start, from the period-low writes
        return [(ms, v) for ms, d, r, v in s.events if d == dev and r == 2 * ch]

    def vols(s, dev=1, ch=0):
        return [(ms, v) for ms, d, r, v in s.events if d == dev and r == 8 + ch]

    for prog, pre in [(rt, ''), (com, 'PSG PLAY ')]:
        nm = 'rtttl' if prog == rt else 'mzinfo'
        t, s = play(pre + 'test:d=4,o=5,b=120:8c,4e,p,4g.', prog)
        check(nm + ': plays', t, 'Playing TEST (chip 1 channel A, volume 12, 120 bpm; any key stops)', 'Done.')
        n = notes(s)
        check(nm + ': periods', str([v for _, v in n]), str([per('C', 5), per('E', 5), per('G', 5)]))
        d = [n[1][0] - n[0][0], n[2][0] - n[1][0]]
        # 8th = 250 ms, quarter = 500 ms, then a 500 ms rest before the next note
        check(nm + ': timing', str(abs(d[0] - 250) <= 3 and abs(d[1] - 1000) <= 3), 'True')
        v = vols(s)
        check(nm + ': volume 12 on, 0 for the last eighth', str([x for _, x in v[:3]]), str([12, 0, 12]))
        check(nm + ': gap starts at 7/8 of the note',
              str(abs((v[1][0] - v[0][0]) - 219) <= 3), 'True')
        tot = s.ms
        check(nm + ': dotted last note lasts 750 ms (total)', str(abs(tot - (250 + 500 + 500 + 750)) <= 12), 'True')
        check(nm + ': silenced at the end', str([regs(s, 0, 8)[0], regs(s, 0, 7)[0] & 9]), str([0, 8]))
        check(nm + ': R7 tone on during the tune', str([x for ms, d_, r, x in s.events if r == 7][0] & 9), str(8))

    t, s = play('2 C /9 t:d=4,o=4,b=240:c')
    check('chip 2 channel C, volume 9', t, 'chip 2 channel C, volume 9, 240 bpm')
    check('  device 2 registers', str([(r, v) for ms, d, r, v in s.events if d == 2 and r in (4, 5, 10)][:3]),
          str([(4, per('C', 4) & 255), (5, per('C', 4) >> 8), (10, 9)]))
    check('  device 1 untouched', str([e for e in s.events if e[1] == 1]), '[]')
    t, s = play('/3 t:d=8,o=5,b=240:c#,4d.6,d7.,e.5,f#4.')
    check('sharps, dots and octaves', str([v for _, v in notes(s)]),
          str([p & 255 for p in (per('C#', 5), per('D', 6), per('D', 7), per('E', 5), per('F#', 4))]))
    t, s = play('t:o=7,b=240:c')
    check('default duration is 4', str(abs(s.ms - 250) <= 8), 'True')
    t, s = play('T:B=240,D=8:C,D')
    check('settings in any order, upper case', t, '240 bpm', 'Done.')
    t, s = play('t:d=16,o=6,b=100:c')
    check('defaults are used when omitted', str(len(notes(s))), '1')
    t, s = play('Name With Space:d=4,o=5,b=240:c')
    check('a name with spaces', t, 'Playing NAME WITH SPACE')
    t, s = play('t: d = 4 , o = 5 , b = 240 : c , d , e')
    check('blanks inside the tune are skipped', t + str(len(notes(s))), 'Done.', '3')

    files = {'TEST    RTX': b'\r\n  Sample:d=4,o=5,b=240:c,d\r\n\r\n\x1a',
             'LOWER   TXT': b'low:d=4,o=5,b=240:e\r\n',
             'EMPTY   RTX': b'\r\n\r\n\x1a',
             'BIG     RTX': (b'Big:d=32,o=7,b=900:' + b'c,' * 400 + b'c\r\n')}
    t, s = play('TEST', files=files)
    check('file, default type', t, 'Playing SAMPLE', 'Done.')
    check('  both notes played', str(len(notes(s))), '2')
    t, s = play('a:test.rtx', files=files)
    check('file with drive and type', t, 'Playing SAMPLE')
    t, s = play('2 B test', files=files)
    check('file with chip and channel', str(len(notes(s, 2, 1))), '2')
    t, s = play('lower.txt', files=files)
    check('file with another type', t, 'Playing LOW')
    t, s = play('nosuch', files=files)
    check('missing file', t, 'File not found: NOSUCH  .RTX')
    check('  nothing played', str(s.events), '[]')
    t, s = play('empty', files=files)
    check('empty file', t, 'The file holds no tune.')
    t, s = play('big', files=files)
    check('file longer than the buffer is truncated, then fails or plays', t, 'Playing BIG')

    t, s = play('t:d=4,o=5,b=240:c,d,e,f,g,a,b,c6,d6,e6', keys=30)
    check('a key stops the tune', t, 'Stopped.')
    check('  silent afterwards', str([regs(s, 0, 8)[0], regs(s, 0, 7)[0] & 9]), str([0, 8]))
    check('  fewer than all notes played', str(len(notes(s)) < 10), 'True')

    for bad, pos in [('x:d=4,o=5,b=120:8z', 19), ('x:d=3:c', 6), ('x:d=4,o=9:c', 11), ('x:o=1:c', 7),
                     ('x:b=3:c', 6), ('x:b=1024:c', 9), ('x:b=0:c', 6), ('x:d=4:b#', 9), ('x:d=4:8', 8),
                     ('x:d=4:c,,d', 9), ('x:d=4:c x', 9), ('x:d=4,q=1:c', 8), ('x:d=4,o:c', 9),
                     ('x:d=4:c#9', 8), ('x:d=4:p#', 8), ('x:d=4,d=65536:c', 15)]:
        t, s = play(bad)
        check('syntax error "%s"' % bad, t, 'RTTTL syntax error at character')
        check('  silent', str(regs(s, 0, 8)), str([0]))
    t, s = play('x:d=4,o=5,b=120:8z')
    check('error position', t, 'at character 19')

    for a in ['', '1', '/', '/16 x', '3 A t:d=4:c', '/x t:d=4:c']:
        t, s = play(a)
        check('"%s": usage or file error' % a, t, 'Usage: RTTTL' if a in ('', '/', '/16 x', '/x t:d=4:c') else 'RTTTL')
    t, s = play('')
    check('usage text', t, 'Usage: RTTTL [d] [ch] [/vol] [/H] source', 'Any key stops the tune.')
    t, s = play('', com)
    s = Sim(com)
    s.tail('PSG PLAY')
    t = s.run()
    check('PSG PLAY without arguments', t, 'Usage: MZINFO PSG PLAY [d] [ch] [/vol] [/H] source')
    check('  PSG usage lists PLAY', play('PSG ?', com)[0], 'PSG PLAY [d] [ch] [/vol] [/H] source')

    t, s = play('t:d=4:c', platform=1)
    check('rtttl refuses another platform', t, 'not a MrZ80', absent=('Playing',))
    check('  no port touched', str(s.writes), '[]')
    t, s = play('t:d=4:c', hbios=False)
    check('rtttl without HBIOS', t, 'HBIOS not found')

    # ---- /H: the HBIOS-only mode -------------------------------------------
    TUNE = 'test:d=4,o=5,b=120:8c,4e,p,4g.'
    for prog, pre in [(rt, ''), (com, 'PSG PLAY ')]:
        nm = 'rtttl' if prog == rt else 'mzinfo'
        t, s = play(pre + '/H ' + TUNE, prog)
        check(nm + ' /H: banner', t, 'Playing TEST (HBIOS sound unit 1 channel A, volume 12, 120 bpm, 50 Hz timer; any key stops)', 'Done.')
        check(nm + ' /H: no port written, no PSG register touched', str((s.writes, s.events)), '([], [])')
        pl = s.hbplays
        check(nm + ' /H: note, gap, note, gap, rest, note, gap (volumes x17)',
              str([v for *_, v in pl]), str([204, 0, 204, 0, 0, 204, 0, 0]))
        check(nm + ' /H: periods', str([p for _, _, _, p, v in pl if v][:3]),
              str([per('C', 5), per('E', 5), per('G', 5)]))
        check(nm + ' /H: unit 0, channel 0 (A)', str({(u, c) for _, u, c, _, _ in pl}), str({(0, 0)}))
        t0 = pl[0][0]
        st = [pl[i][0] - t0 for i in (0, 2, 5)]
        # 8th = 12.5 ticks, then the quarter after it, a quarter rest: G starts at 62.5
        check(nm + ' /H: note starts at 0, 12.5, 62.5 ticks', str(abs(st[1] - 12.5) <= 1.6 and abs(st[2] - 62.5) <= 1.6), 'True')
        end = pl[-1][0] - t0
        check(nm + ' /H: whole tune is 100 ticks, no drift', str(abs(end - 100) <= 3), 'True')

    t, s = play('2 /H ' + TUNE, snd=2)
    check('/H resets the sound unit before playing (so R7 has the tones on)', str(s.hbresets), str([1]))
    t, s = play('/H 1 B /8 ' + TUNE)
    check('/H: channel B, volume 8', t, 'unit 1 channel B, volume 8')
    check('  volume 8 -> 136, channel 1', str({(c, v) for _, _, c, _, v in s.hbplays}), str({(1, 136), (1, 0)}))
    t, s = play('2 /H ' + TUNE, snd=2)
    check('/H: d is the sound unit (2 -> unit 1)', str({u for _, u, _, _, _ in s.hbplays}), str({1}))
    t, s = play('/H ' + TUNE, platform=1)
    check('/H plays on any RomWBW platform', t, 'Playing TEST', 'Done.', absent=('not a MrZ80',))
    t, s = play(TUNE, platform=1)
    check('without /H another platform is refused, with a hint', t, 'not a MrZ80 (HBIOS platform 1', 'use /H', absent=('Playing',))
    check('  and sounds nothing', str((s.writes, s.events, s.hbplays)), '([], [], [])')
    t, s = play('2 /H ' + TUNE)
    check('/H: no such unit', t, 'No such HBIOS sound unit', absent=('Playing TEST (',))
    check('  nothing played', str(s.hbplays), '[]')
    t, s = play('C /H ' + TUNE, sndch=2)
    check('/H: no such channel', t, 'no such channel', absent=('Done.',))
    t, s = play('/H ' + TUNE, hbios=False)
    check('/H without HBIOS', t, 'HBIOS not found')
    t, s = play('/H' + TUNE)
    check('/H must stand alone', t, 'Usage: RTTTL')
    t, s = play('/H', )
    check('/H alone is a usage error', t, 'Usage: RTTTL', '/H = use only HBIOS')
    t, s = play('/H ' + TUNE, keys=30)
    check('/H: a key stops the tune and silences the channel', t, 'Stopped.')
    check('  last SNDPLAY has volume 0', str(s.hbplays[-1][4]), '0')
    s = Sim(rt)
    s.files = {'SCALE   RTX': b'scale:d=8,o=5,b=100:c,d,e,f,g,a,b\r\n'}
    s.tail('/H SCALE')
    t = s.run()
    check('/H: tune from a file', t, 'Playing SCALE', 'Done.')
    check('  seven notes', str(len([1 for *_, v in s.hbplays if v])), '7')
    t, s = play('/H ' + TUNE, hbfreq=60)
    check('/H at 60 Hz timer: banner and total', t, '60 Hz timer')
    check('  whole tune is 120 ticks', str(abs((s.hbplays[-1][0] - s.hbplays[0][0]) - 120) <= 3), 'True')

    # ---- several voices ---------------------------------------------------
    VA = 'a:d=4,o=5,b=120:c,e'
    VB = 'b:d=4,o=5,b=120:g,g'
    for prog, pre in [(rt, ''), (com, 'PSG PLAY ')]:
        nm = 'rtttl' if prog == rt else 'mzinfo'
        t, s = play(pre + VA + '|' + VB, prog)
        check(nm + ' 2 voices: both banners', t, 'Playing A (chip 1 channel A', 'Playing B (chip 1 channel B', 'Done.')
        na, nb = notes(s, 1, 0), notes(s, 1, 1)
        check(nm + ' 2 voices: A and B periods', str(([v for _, v in na], [v for _, v in nb])),
              str(([per('C', 5), per('E', 5)], [per('G', 5), per('G', 5)])))
        check(nm + ' 2 voices: in step', str(all(abs(a[0] - b[0]) <= 3 for a, b in zip(na, nb)) and abs(na[1][0] - na[0][0] - 500) <= 3), 'True')
        check(nm + ' 2 voices: both silenced at the end', str(regs(s, 0, 8, 9)), str([0, 0]))
    # different tempos interleave: B has four notes while A has two
    t, s = play('a:d=4,o=5,b=120:c,e|b:d=8,o=5,b=120:g,g,g,g')
    nb = notes(s, 1, 1)
    check('voices at their own note lengths', str([abs(nb[i][0] - nb[0][0] - 250 * i) <= 3 for i in range(4)]), str([True] * 4))
    check('  A unaffected', str(abs(notes(s, 1, 0)[1][0] - notes(s, 1, 0)[0][0] - 500) <= 3), 'True')
    # starting channel, files with one voice per line
    t, s = play('B ' + VA + '|' + VB)
    check('channel B start: voices on B and C', str(([v for _, v in notes(s, 1, 1)], [v for _, v in notes(s, 1, 2)])),
          str(([per('C', 5), per('E', 5)], [per('G', 5), per('G', 5)])))
    t, s = play('C ' + VA + '|' + VB)
    check('too many voices for the channels', t, 'Not enough channels', absent=('Playing',))
    check('  nothing sounded', str(s.events), '[]')
    s = Sim(rt)
    s.files = {'TRIO    RTX': b'one:d=4,o=5,b=120:c,d\r\n\r\ntwo:d=4,o=5,b=120:e,f\r\nthree:d=4,o=5,b=120:g,a\r\n\x1a'}
    s.tail('TRIO')
    t = s.run()
    check('file: three lines, three voices', t, 'Playing ONE (chip 1 channel A', 'Playing TWO (chip 1 channel B',
          'Playing THREE (chip 1 channel C', 'Done.')
    check('  each on its channel', str([len(notes(s, 1, c)) for c in range(3)]), str([2, 2, 2]))
    s.files = {'FOUR    RTX': b'a:d=4:c\r\nb:d=4:c\r\nc:d=4:c\r\nd:d=4:c\r\n'}
    s = Sim(rt)
    s.files = {'FOUR    RTX': b'a:d=4:c\r\nb:d=4:c\r\nc:d=4:c\r\nd:d=4:c\r\n'}
    s.tail('FOUR')
    check('four voices refused', s.run(), 'At most three voices', absent=('Playing',))
    t, s = play(VA + '|b:d=4,o=5,b=120:g,zz')
    check('error names the voice and silences all', t, 'syntax error at character', 'of voice 2')
    check('  both channels silent', str(regs(s, 0, 8, 9)), str([0, 0]))
    t, s = play(VA + '|' + VB, keys=60)
    check('key stops all voices', t, 'Stopped.')
    check('  both silent', str(regs(s, 0, 8, 9)), str([0, 0]))
    # HBIOS mode, two voices
    t, s = play('/H ' + VA + '|' + VB)
    check('/H 2 voices: banners', t, 'Playing A (HBIOS sound unit 1 channel A', 'Playing B (HBIOS sound unit 1 channel B', 'Done.')
    pl = s.hbplays
    check('/H 2 voices: channels A and B', str(sorted({c for _, _, c, _, _ in pl})), str([0, 1]))
    sa = [t_ for t_, u, c, p, v in pl if c == 0 and v]
    sb = [t_ for t_, u, c, p, v in pl if c == 1 and v]
    check('/H 2 voices: in step', str(len(sa) == 2 == len(sb) and abs(sa[0] - sb[0]) <= 1 and abs(sa[1] - sb[1]) <= 1 and abs(sa[1] - sa[0] - 25) <= 1.6), 'True')
    t, s = play('/H C ' + VA + '|' + VB)
    check('/H too many voices', t, 'Not enough channels')
    t, s = play('/H B ' + VA + '|' + VB, sndch=2)
    check('/H: the last voice channel is range-checked', t, 'no such channel')

    s, t = run(com, 'ALL')
    check('all', t, 'MMU frames', 'RomWBW 3.5.1', 'Front panel sense', 'PSG 1', 'PSG 2',
          'Uptime counter', 'Real-time clock')
    check('all leaves the graphics alone', str([w for w in s.writes if w[0] in (0x0E, 0x0F, 0x98, 0x99, 0xDC, 0xDE)]), '[]')

    for arg in ('DZOFF', 'dzoff'):
        s, t = run(com, arg)
        check(arg, t, 'MZINFO 1.2', 'Dazzler, bitmap graphics and TMS9918A off.')
        check(arg + ': ports 0E and DC = 0, VDP register 1 = 80h, no other', str(s.writes),
              '[(14, 0), (220, 0), (153, 128), (153, 129)]')

    s, t = run(com, 'HELP')
    check('help', t, 'Usage: MZINFO', 'BANK bb oooo', 'DZOFF')
    s, t = run(com, 'FROB')
    check('unknown command', t, 'Unknown command.', 'Usage: MZINFO')
    s, t = run(com, 'PANELX')
    check('overlong keyword is unknown', t, 'Unknown command.')

    s, t = run(com, platform=1)
    check('not a MrZ80', t, 'not a MrZ80 (HBIOS platform 1', absent=('MMU frames',))
    check('no hardware touched when not a MrZ80', str(s.writes), '[]')
    s, t = run(com, hbios=False)
    check('no HBIOS', t, 'HBIOS not found')

    print('\n%d failed' % len(FAILS) if FAILS else '\nall passed')
    return 1 if FAILS else 0


if __name__ == '__main__':
    sys.exit(main())
