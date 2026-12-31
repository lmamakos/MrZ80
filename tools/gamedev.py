#!/usr/bin/env python3
"""Models of the MrZ80's game devices for the Z-80 emulators in this directory: the
TMS9918A ($98/$99), the Cromemco D+7A joystick ports ($18-$1F), the floating point unit
($DA/$DB) and the first sound chip ($50/$51).

    from z80sim import Z80Forth
    from gamedev import GameDevices
    f = Z80Forth('forth/camelf.bin', blk='forth/blocks/forth.blk', custom=True)
    g = GameDevices(f)              # also a Wbw of wbwsim, or a CPM of bench/life/cpmsim
    g.stick(x=127, y=-40, buttons=1)
    g.png('picture.png')            # the TMS9918A's picture now, or False if it is off

The TMS9918A's end-of-picture flag comes 59.97 times a second of the machine's own time, as
its timers at $C0 show it.  The machine runs at the 25 MHz of the OSD's first choice; memory
wait states are not modelled, so a program is a little slower on the board.  With skip=True
a program that waits for the next picture gets it at once, and the clock is moved on: the
same flight in less of your time.
"""
import os
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path[:0] = [os.path.join(ROOT, 'sim'), os.path.join(ROOT, 'Components', 'FPP')]
import fpu_model                                                # noqa: E402
from tms9918_check import PALETTE, render                       # noqa: E402

FRAME = 1e9 / 59.97                         # ns
PORTS = {0x50, 0x51, 0x98, 0x99, 0xDA, 0xDB} | set(range(0x18, 0x20))


class Fpp:
    """fpu_port.sv behind fpp_io.vhd.  It is finished at once: no program sees it busy."""
    IDLE, COMMAND, DATA, STATUS, RESULT = range(5)

    def __init__(self):
        self.state, self.data, self.out, self.ops = self.IDLE, b'', b'', 0

    def write(self, port, v):
        if port == 0xDB:
            self.state = self.COMMAND
        elif self.state == self.COMMAND:
            self.cmd, self.data, self.state = v, b'', self.DATA
            op, p, n = v & 15, v >> 4, 1 + (v >> 5)
            if p == 0 and 1 <= op <= 8:
                self.want = 8 if op <= 5 else 4
            elif p > 1 and op in (5, 6):
                self.want = n if op == 5 else 4
            else:
                self.want = 2 * n
        elif self.state == self.DATA:
            self.data += bytes([v])
            if len(self.data) == self.want:
                self.state = self.STATUS
                self.ops += 1
                self.status, self.out = self.compute(self.cmd, self.data)

    def compute(self, cmd, data):
        if 1 <= cmd <= 3:                   # most of them, quickly: rounded once more, from a double
            b, a = struct.unpack('<II', data)
            if all(0 < u >> 23 & 255 < 255 for u in (a, b)):
                x, y = struct.unpack('<ff', struct.pack('<II', a, b))
                r = x + y if cmd == 1 else x - y if cmd == 2 else x * y
                if 1e-37 < abs(r) < 3e38:
                    out = struct.pack('<f', r)
                    return 0x80 | (struct.unpack('<f', out)[0] != r), out
        return fpu_model.operate(cmd, data)

    def read(self, port):
        if port == 0xDB:
            return {self.COMMAND: 1, self.DATA: 1, self.STATUS: 0x80}.get(self.state, 0)
        if self.state == self.STATUS:
            self.state = self.RESULT
            return self.status
        if self.state == self.RESULT:
            v, self.out = self.out[0], self.out[1:]
            if not self.out:
                self.state = self.IDLE
            return v
        return 0


class GameDevices:
    def __init__(self, sim, vdp=True, fpp=True, skip=False):
        self.sim, self.periph = sim, sim.periph
        self.periph.osd = 2                 # 25 MHz: the time per T-state of this model
        self.periph.set_speed(0)
        self.vdp, self.fpp = vdp, Fpp() if fpp else None
        self.vram, self.reg = bytearray(16384), [0] * 8
        self.first, self.addr, self.flag_at, self.frames = None, 0, 0, 0
        self.skip, self.waited, self.busy = skip, 0, 0
        self.joy = [0xFF, 0, 0, 0, 0, 0, 0, 0]
        self.psg, self.sel, self.log = bytearray(16), 0, None
        self.other_in, self.other_out = sim._in, sim._out
        sim.m.set_input_callback(self._in)
        sim.m.set_output_callback(self._out)

    def ms(self):
        return self.periph._ns() / 1e6

    def stick(self, x=0, y=0, buttons=0, console=0):
        """Move a stick (-127 to 127) and press buttons (bit 0 = button 1)."""
        self.joy[1 + 2 * console], self.joy[2 + 2 * console] = x & 255, y & 255
        s = 4 * console
        self.joy[0] = self.joy[0] & ~(15 << s) | (~buttons & 15) << s

    def run(self, ms):
        """Let the machine run for some milliseconds of its own time."""
        end = self.ms() + ms
        while self.ms() < end:
            if hasattr(self.sim, 'step'):   # with system calls or interrupts
                now = self.periph._ns()
                self.sim.step()
                if self.periph._ns() == now:
                    self.periph.ns += 100000        # cpmsim waits for a key: no T-states
            else:
                self.sim.m.ticks_to_stop = 100000
                self.sim.m.run()

    def _in(self, port):
        p = port & 0xFF
        if p not in PORTS:
            return self.other_in(port)
        if 0x18 <= p <= 0x1F:
            return self.joy[p - 0x18]
        if p >= 0xDA:
            return self.fpp.read(p) if self.fpp else 0xFF
        if p <= 0x51:
            return self.psg[self.sel]
        if not self.vdp:
            return 0xFF
        self.first = None
        if p == 0x98:
            self.addr = (self.addr + 1) & 0x3FFF
            return self.vram[self.addr - 1]
        n = int(self.periph._ns() / FRAME)
        self.busy = self.periph._ns() - self.waited         # this picture's work
        if n == self.flag_at:
            if not self.skip:
                return 0
            n += 1                          # let the time pass at once
            self.periph.ns += int(n * FRAME - self.periph._ns()) + 1
        self.waited = self.periph._ns()
        self.flag_at, self.frames = n, self.frames + 1
        return 0x80

    def _out(self, port, v):
        p = port & 0xFF
        if p not in PORTS:
            self.other_out(port, v)
        elif p >= 0xDA:
            if self.fpp:
                self.fpp.write(p, v)
        elif p == 0x50:
            self.sel = v & 15
        elif p == 0x51:
            self.psg[self.sel] = v
            if self.log is not None:
                self.log.append((self.ms(), self.sel, v))
        elif p == 0x98 and self.vdp:
            self.vram[self.addr] = v
            self.addr, self.first = (self.addr + 1) & 0x3FFF, None
        elif p == 0x99 and self.vdp:
            if self.first is None:
                self.first = v
            else:
                if v & 0x80:
                    self.reg[v & 7] = self.first
                else:
                    self.addr = (v & 0x3F) << 8 | self.first
                self.first = None

    def picture(self):
        """192 lines of color numbers, or None if the display is off."""
        return render(bytes(self.reg), bytes(self.vram))[0] if self.reg[1] & 0x40 else None

    def png(self, path, scale=2):
        lines = self.picture()
        if not lines:
            return False
        rgb = [bytes((c >> 16, c >> 8 & 255, c & 255)) for c in PALETTE]
        raw = b''.join((b'\0' + b''.join(rgb[c] * scale for c in line)) * scale for line in lines)

        def chunk(t, d):
            return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
        with open(path, 'wb') as f:
            f.write(b'\x89PNG\r\n\x1a\n'
                    + chunk(b'IHDR', struct.pack('>2I5B', 256 * scale, 192 * scale, 8, 2, 0, 0, 0))
                    + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
        return True
