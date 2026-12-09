"""A small CP/M machine for the Life benchmark checkers.

Runs a .COM in the `z80` Python emulator with the console served from Python
(BDOS calls and the BIOS CONST/CONIN/CONOUT entries) and the MrZ80 I/O
ports (BenchTimer, front panel, Dazzler registers) modelled by tools/z80sim.
There is no disk: programs are typed in at the console.
"""
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(_HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import Peripherals, TickTracker   # noqa: E402
import z80                                    # noqa: E402

BDOS = 0xE400          # also the top of the TPA
BIOS = 0xF200          # jump table; entry i jumps to STUB+i
STUB = 0xF300
ENTRIES = 17


class CPM:
    def __init__(self, comfile):
        self.m = m = z80.Z80Machine()
        with open(comfile, 'rb') as f:
            m.set_memory_block(0x100, f.read())
        m.set_memory_block(0, bytes([0xC3, (BIOS + 3) & 255, BIOS >> 8]))
        m.set_memory_block(5, bytes([0xC3, BDOS & 255, BDOS >> 8]))
        for i in range(ENTRIES):
            m.set_memory_block(BIOS + 3 * i, bytes([0xC3, i, STUB >> 8]))
            m.set_memory_block(STUB + i, bytes([0xC9]))
            m.set_breakpoint(STUB + i)
        m.set_breakpoint(BDOS)
        m.set_breakpoint(0)                        # warm boot = program exit
        self.tracker = TickTracker(m)
        self.periph = Peripherals(m, self.tracker)
        m.set_input_callback(self._in)
        m.set_output_callback(self._out)
        m.pc = 0x100
        m.sp = BDOS - 4
        m.set_memory_block(BDOS - 4, b'\0\0')      # RET from the .COM -> 0
        self.inq = bytearray()
        self.out = bytearray()
        self.idle = 0
        self.exited = False

    def _in(self, port):
        p = port & 0xFF
        if 0xC0 <= p <= 0xCF:
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if 0xA0 <= p <= 0xA7:
            return self.periph.fp_read(p - 0xA0)
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        if 0xC0 <= p <= 0xCF:
            ch = (p - 0xC0) >> 2
            self.periph.tlatch[ch] = self.periph._now(ch)
        elif 0xA0 <= p <= 0xA7:
            self.periph.fp_write(p - 0xA0, v)
        elif p == 0x0E:
            self.periph.dz_en = v >> 7
            self.periph.dz_base = (v & 0x7F) << 9
        elif p == 0x0F:
            self.periph.dz_mode = v

    def _ret(self, a=None):
        m = self.m
        if a is not None:
            m.a = m.l = a
            m.h = 0
        sp = m.sp
        m.pc = m.memory[sp] | m.memory[(sp + 1) & 0xFFFF] << 8
        m.sp = (sp + 2) & 0xFFFF

    def _get(self):
        if self.inq:
            self.idle = 0
            return self.inq.pop(0)
        self.idle += 1
        return 0

    def _bdos(self):
        m, f = self.m, self.m.c
        if f == 0:
            self.exited = True
        elif f == 2:
            self.out.append(m.e)
            self._ret()
        elif f == 9:
            a = m.de
            while m.memory[a] != ord('$'):
                self.out.append(m.memory[a])
                a += 1
            self._ret()
        elif f == 6 and m.e < 0xFE:
            self.out.append(m.e)
            self._ret()
        elif f == 6:
            if m.e == 0xFE:
                self._ret(0xFF if self.inq else 0)
            else:
                self._ret(self._get())
        elif f == 1:
            self._ret(self._get() or 13)
        elif f == 11:
            self._ret(0xFF if self.inq else 0)
        else:
            self._ret(0x22 if f == 12 else 0)

    def _bios(self, i):
        if i < 2:                                   # BOOT, WBOOT
            self.exited = True
        elif i == 2:
            self._ret(0xFF if self.inq else 0)
        elif i == 3:
            self._ret(self._get() or 13)
        elif i == 4:
            self.out.append(self.m.c)
            self._ret()
        else:
            self._ret(0)

    def type(self, text):
        """Queue console input; newlines become CR."""
        self.inq += text.replace('\n', '\r').encode('latin1')

    def run(self, until=None, limit=10**12):
        """Run until `until` (text) appears in new output, the program exits,
        or (with until=None) it is idle waiting for input.  Returns the new
        output.  Raises RuntimeError after `limit` T-states."""
        start, first = self.tracker.now(), len(self.out)
        want = until.encode() if until else None
        self.idle = 0
        while not self.exited:
            self.m.ticks_to_stop = 100000
            self.m.run()
            pc = self.m.pc
            if pc == BDOS:
                self._bdos()
            elif STUB <= pc < STUB + ENTRIES:
                self._bios(pc - STUB)
            elif pc == 0:
                self.exited = True
            if want and self.out.find(want, first) >= 0:
                break
            if not want and not self.inq and self.idle > 200:
                break
            if self.tracker.now() - start > limit:
                raise RuntimeError('no %r after %d T-states: %r'
                                   % (until, limit, bytes(self.out[-200:])))
        return bytes(self.out[first:]).decode('latin1').replace('\r', '')

    def peek(self, addr, n):
        return list(self.m.memory[addr:addr + n])
