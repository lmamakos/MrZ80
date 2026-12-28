#!/usr/bin/env python3
"""Boot a RomWBW ROM image in the `z80` Python emulator, with the MrZ80
hardware that RomWBW and its ROM applications use.

Modelled, besides what z80sim.py provides (disk devices, benchmark timers):
  B0h..B7h  MMU page registers: 16 KB frames of a 3 MB physical memory, the
            ROM image at 0 and RAM above it (more than ROMSIZE + RAMSIZE is
            not there), and the RAM disk at physical 07800000h
  B8h..BCh  MMU direct access
  80h..85h  the three consoles (video terminal, serial port, second serial port)
            as 6850 ACIAs, with master reset and receive interrupts
  D0h..D3h  the interval timer, whose interrupt is the HBIOS tick
  70h/71h   the clock/calendar, standing still
  D8h       the CPU speed (speed_port=False: a core without it); `speed` is
            the OSD's setting and `w.periph.set_osd(n)` changes it
Everything else reads as FFh.  Interrupts are taken between slices of 1000
T-states, and time follows the CPU speed.  There is no contention and no wait state, so times are lower
bounds.

Command line:
  tools/wbwsim.py [--rom FILE] [--ram forth.ram] [--img F] [--sd F]
                  [--console serial|video|serial2] [--speed 0|1|2] [-e LINE]...
    boots to the boot loader's prompt; each -e sends LINE and waits until the
    machine is waiting for input again (as seen from its HBIOS calls).  Prints everything on the console.
  e.g.  tools/wbwsim.py -e f -e '1 2 + .'

As a library:
  from wbwsim import Wbw
  w = Wbw('MRZ80_std.rom'); w.boot(); print(w.send('f'))
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from z80sim import BlockDev, CustomOps, Peripherals, TickTracker, RD_BASE, RD_SIZE, \
    TICKS_PER_FRAME  # noqa: E402

PAGE = 16384
PHYS = 3 << 20
SLICE = 1000
MS = 1_000_000                          # ns
CIOIN, CIOIST, CIODEVICE = 0, 2, 6
ROM = os.path.expanduser('~/RomWBW/Binary/MRZ80_std.rom')
KERNEL = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../forth/camel80wbw.bin')


class Acia:
    """One 6850: status/control at the even port, data at the next.  `typed`
    is what is still to be sent to it: a character per slice (about 100
    kbit/s), and none while the program holds RTS off."""

    def __init__(self):
        self.typed = bytearray()
        self.rts = True
        self.rx = bytearray()
        self.out = bytearray()
        self.in_reset = True
        self.rie = False

    def arrive(self):
        if self.typed and self.rts and not self.rx and not self.in_reset:
            self.rx.append(self.typed.pop(0))

    def irq(self):
        return self.rie and bool(self.rx) and not self.in_reset

    def status(self):
        if self.in_reset:
            return 0
        return (1 if self.rx else 0) | 2 | (0x80 if self.irq() else 0)

    def control(self, v):
        self.in_reset = v & 3 == 3
        self.rie = bool(v & 0x80)
        self.rts = v & 0x60 != 0x40


class Wbw:
    def __init__(self, rom=ROM, ram=None, img=None, sd=None, console='serial',
                 img_ro=False, speed=0, speed_port=True, ports=3):
        import z80
        self.m = z80.Z80Machine()
        self.phys = bytearray(PHYS)
        image = open(rom, 'rb').read()
        self.phys[:len(image)] = image
        self.rd = bytearray(open(ram, 'rb').read()) if ram else bytearray()
        self.rd.extend(bytes(RD_SIZE - len(self.rd)))
        self.page = [0, 1, 2, 3]
        self.m.set_memory_block(0, bytes(self.phys[:4 * PAGE]))
        self.ptr = 0
        # by port number; ports=2: a core without the second serial port
        self.video, self.serial, self.serial2 = Acia(), Acia(), Acia()
        self.acia = [self.video, self.serial, self.serial2][:ports]
        self.con = getattr(self, console)
        self.tracker = TickTracker(self.m)
        # CamelFORTH in this ROM uses the core's custom instructions, if it is the one
        # built here.  It runs at 0200h.
        self.custom = os.path.exists(KERNEL) and open(KERNEL, 'rb').read() in image
        if self.custom:
            self.tracker.custom = CustomOps(self.m, open(KERNEL, 'rb').read(), 0x200)
        self.periph = Peripherals(self.m, self.tracker)
        self.periph.set_osd(speed)
        self.speed_port = speed_port
        self.img = BlockDev(img, readonly=img_ro)
        self.sd = BlockDev(sd, sd=True)
        self.interval, self.trun, self.tie, self.expired = 0, False, False, False
        self.tnext = 0
        self.ints = 0                   # interrupts taken
        self.rtcreg = 0
        self.rtc = bytearray(128)
        # 12:34:56, Wednesday 2026-12-23 in BCD; register D: battery good
        for reg, v in ((0, 0x56), (2, 0x34), (4, 0x12), (6, 4), (7, 0x23),
                       (8, 0x12), (9, 0x26), (10, 0x20), (11, 0x02), (13, 0x80)):
            self.rtc[reg] = v
        self.idle = 0
        self.call = None                # function of the latest HBIOS call
        self.m.set_breakpoint(8)
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)

    # ---- memory ------------------------------------------------------
    def _map(self, frame, page):
        """Point a frame at another page; memory holds the live copy."""
        old, mem, a = self.page[frame], self.m.memory, frame * PAGE
        if page == old:
            return
        if (old + 1) * PAGE <= PHYS:
            self.phys[old * PAGE:(old + 1) * PAGE] = bytes(mem[a:a + PAGE])
        if page in self.page:           # in another frame too: copy that one
            b = self.page.index(page) * PAGE
            new = bytes(mem[b:b + PAGE])
        elif (page + 1) * PAGE <= PHYS:
            new = bytes(self.phys[page * PAGE:(page + 1) * PAGE])
        else:
            new = b'\xff' * PAGE
        self.page[frame] = page
        self.m.set_memory_block(a, new)

    def _where(self, addr):
        """Physical address -> (buffer, index), or None if nothing is there."""
        page, off = divmod(addr, PAGE)
        if page in self.page:
            return self.m.memory, self.page.index(page) * PAGE + off
        if addr < PHYS:
            return self.phys, addr
        if RD_BASE <= addr < RD_BASE + RD_SIZE:
            return self.rd, addr - RD_BASE
        return None

    # ---- ports -------------------------------------------------------
    def _in(self, port):
        p = port & 0xFF
        self.periph.p_ios[0] += 1
        if p == 0xD9:
            return self.periph.perf_read()
        if p == 0xBC:
            at = self._where(self.ptr)
            self.ptr = (self.ptr + 1) & 0xFFFFFFFF
            return at[0][at[1]] if at else 0xFF
        if 0x80 <= p < 0x80 + 2 * len(self.acia):
            a = self.acia[(p - 0x80) >> 1]
            if not p & 1:
                return a.status()
            return a.rx.pop(0) if a.rx else 0
        if 0xB0 <= p <= 0xB3:
            return self.page[p - 0xB0] & 0xFF
        if 0xB4 <= p <= 0xB7:
            return self.page[p - 0xB4] >> 8
        if p in (0xD0, 0xD1):
            return self.interval >> (8 * (p - 0xD0)) & 0xFF
        if p in (0xD2, 0xD3):
            return ((1 if self.expired else 0) | (4 if self.trun else 0)
                    | (8 if self.expired and self.tie else 0)
                    | (0x10 if self.tie else 0))
        if 0xC0 <= p <= 0xCF:
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if 0x90 <= p <= 0x97:
            return self.img.read(p - 0x90)
        if 0x88 <= p <= 0x8F:
            return self.sd.read(p - 0x88)
        if p == 0x71:
            return self.rtc[self.rtcreg]
        if p == 0xD8 and self.speed_port:
            return self.periph.speed
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        self.periph.p_ios[1] += 1
        if p == 0xD9:
            self.periph.perf_cmd(v)
        elif 0x80 <= p < 0x80 + 2 * len(self.acia):
            a = self.acia[(p - 0x80) >> 1]
            if p & 1:
                a.out.append(v)
                self.idle = 0
            else:
                a.control(v)
        elif p == 0xBC:
            at = self._where(self.ptr)
            self.ptr = (self.ptr + 1) & 0xFFFFFFFF
            if at:
                at[0][at[1]] = v
        elif 0xB8 <= p <= 0xBB:
            s = 8 * (p - 0xB8)
            self.ptr = self.ptr & ~(0xFF << s) | v << s
        elif 0xB0 <= p <= 0xB3:         # a write to the low byte clears the high
            self._map(p - 0xB0, v)
        elif 0xB4 <= p <= 0xB7:
            self._map(p - 0xB4, self.page[p - 0xB4] & 0xFF | v << 8)
        elif p in (0xD0, 0xD1):
            s = 8 * (p - 0xD0)
            self.interval = self.interval & ~(0xFF << s) | v << s
        elif p == 0xD2:
            if v & 1 and not self.trun:
                self.tnext = self.periph._ns() + max(1, self.interval) * MS
            self.trun, self.tie = bool(v & 1), bool(v & 2)
        elif p == 0xD3:
            if v & 2:
                self.expired = False
        elif 0xC0 <= p <= 0xCF:
            ch = (p - 0xC0) >> 2
            self.periph.tlatch[ch] = self.periph._now(ch)
        elif 0x90 <= p <= 0x97:
            self.img.write(p - 0x90, v)
            self.idle = 0
        elif 0x88 <= p <= 0x8F:
            self.sd.write(p - 0x88, v)
            self.idle = 0
        elif p == 0xD8 and self.speed_port:
            self.periph.set_speed(v)
        elif p == 0x70:
            self.rtcreg = v & 0x7F
        elif p == 0x71:
            self.rtc[self.rtcreg] = v

    # ---- running -----------------------------------------------------
    def step(self):
        """One slice, then an interrupt if one is due and enabled."""
        self.m.ticks_to_stop = SLICE
        while self.m.run() & self.m._BREAKPOINT_HIT:
            if self.m.pc == 8:
                self.call = self.m.b    # RST 08; else one of CustomOps, in another program
            t = self.m.frame_tick
            self.m.step_over_breakpoint()
            self.tracker.abs_ticks += (self.m.frame_tick - t) % TICKS_PER_FRAME
            self.m.ticks_to_stop = SLICE
        for a in self.acia:
            a.arrive()
        now = self.periph._ns()
        if self.trun and now >= self.tnext:
            self.tnext += max(1, self.interval) * MS
            self.expired = True
        if ((self.expired and self.tie) or any(a.irq() for a in self.acia)) \
                and self.m.iff1:
            self.ints += 1
            self.m.on_handle_active_int()

    def settle(self, ms=60, limit=60000):
        """Run until all input has been read and for `ms` the machine has done
        nothing but ask HBIOS for console input, its status or the console's
        type (the boot loader's prompt asks for all three); False if that has
        not happened after `limit` ms."""
        self.idle = 0                   # since when, 0 = busy
        end = self.periph._ns() + limit * MS
        while self.periph._ns() < end:
            self.step()
            busy = (self.con.typed or self.con.rx or
                    self.call not in (CIOIN, CIOIST, CIODEVICE))
            self.idle = 0 if busy else self.idle or self.periph._ns()
            if self.idle and self.periph._ns() - self.idle >= ms * MS:
                return True
        return False

    def wait(self, text, limit=60000):
        """Run until text is on the console (from now on); False if not."""
        start, want = len(self.con.out), text.encode()
        end, i = self.periph._ns() + limit * MS, 0
        while self.periph._ns() < end:
            self.step()
            i += 1
            if i % 50 == 0 and want in self.con.out[start:]:
                return True
        return False

    def boot(self):
        """To the boot loader's prompt; returns the console output."""
        ok = self.wait('Boot [')
        self.settle()
        text = self.text()
        if not ok:
            sys.exit('wbwsim: no boot loader prompt:\n' + text)
        return text

    def text(self, start=0):
        return bytes(self.con.out[start:]).decode('latin1').replace('\r', '')

    def send(self, line, limit=60000, until=None):
        """Type LINE + CR and wait for the text `until`, or for the machine to
        go quiet; returns (output, finished)."""
        n = len(self.con.out)
        self.con.typed.extend(line.encode('latin1') + b'\r')
        ok = self.wait(until, limit) if until else self.settle(limit=limit)
        if until:
            self.settle()
        return self.text(n), ok


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--rom', default=ROM)
    ap.add_argument('--ram', help='file for the RAM disk (forth.ram)')
    ap.add_argument('--img')
    ap.add_argument('--sd')
    ap.add_argument('--console', choices=('serial', 'video', 'serial2'), default='serial')
    ap.add_argument('--speed', type=int, choices=(0, 1, 2), default=0,
                    help="the OSD's CPU Speed: 10, 16.7, 25 MHz")
    ap.add_argument('-e', action='append', default=[], metavar='LINE')
    a = ap.parse_args()
    w = Wbw(a.rom, ram=a.ram, img=a.img, sd=a.sd, console=a.console, speed=a.speed)
    w.boot()
    ok = True
    for line in a.e:
        ok = w.send(line)[1] and ok
    print(w.text())
    sys.exit(0 if ok else 2)


if __name__ == '__main__':
    main()
