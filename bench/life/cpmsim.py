"""A small CP/M machine for the Life benchmark checkers.

Runs a .COM in the `z80` Python emulator with the console served from Python
(BDOS calls and the BIOS CONST/CONIN/CONOUT entries) and the MrZ80 I/O
ports (BenchTimer, performance counters, front panel, Dazzler registers, the RAM
disk through the MMU's direct access) modelled by tools/z80sim.
Files: with drive=DIR, the BDOS file calls a .COM needs for random
access (open, close, make, delete, rename, search, set DMA, read/write sequential
and random, file size) work on the files in host directory DIR, whatever drive the FCB names.
A file that the host does not let us write is read only, and `ro_drives` is the
answer of function 29.
tail= sets the command tail at 80h and its first name in the FCB at 5Ch,
as the CCP does.  With block=True the BIOS CONIN waits for input (run()
returns once the program is idle there) instead of returning CR.  custom=True carries
out the core's custom Forth instructions, for camelf.com.  mrz80=False is another
machine, where every port reads FFh; `ports` has the ports a program used.
hbios=True puts RomWBW's signature and an HBIOS there that answers every call with
A = B, BC + 3, DE + 2, HL + 1; `calls` has the registers it was called with.
"""
import os
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(_HERE))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from z80sim import CustomOps, Peripherals, RD_BASE, RD_SIZE, TickTracker   # noqa: E402
import z80                                    # noqa: E402

BDOS = 0xE400          # also the top of the TPA
BIOS = 0xF200          # jump table; entry i jumps to STUB+i
STUB = 0xF300
IDENT = 0xF400          # HBIOS signature
ENTRIES = 17


def fcb_name(text):
    """'B:FORTH.BLK' -> FCB bytes 0-11 (drive, 8-byte name, 3-byte type)."""
    drive = 0
    if len(text) > 1 and text[1] == ':':
        drive, text = ord(text[0].upper()) - 64, text[2:]
    name, _, ext = text.upper().partition('.')
    return bytes([drive]) + name[:8].ljust(8).encode() + ext[:3].ljust(3).encode()


class CPM:
    def __init__(self, comfile, drive=None, tail='', block=False, custom=False,
                 mrz80=True, hbios=False):
        self.m = m = z80.Z80Machine()
        with open(comfile, 'rb') as f:
            image = f.read()
        m.set_memory_block(0x100, image)
        m.set_memory_block(0, bytes([0xC3, (BIOS + 3) & 255, BIOS >> 8]))
        m.set_memory_block(5, bytes([0xC3, BDOS & 255, BDOS >> 8]))
        for i in range(ENTRIES):
            m.set_memory_block(BIOS + 3 * i, bytes([0xC3, i, STUB >> 8]))
            m.set_memory_block(STUB + i, bytes([0xC9]))
            m.set_breakpoint(STUB + i)
        m.set_breakpoint(BDOS)
        m.set_breakpoint(0)                        # warm boot = program exit
        self.tracker = TickTracker(m)
        if custom:
            self.tracker.custom = CustomOps(m, image, 0x100)
        self.periph = Peripherals(m, self.tracker)
        self.mrz80, self.ports = mrz80, set()
        self.ptr, self.rd = 0, bytearray(RD_SIZE)  # MMU direct access, RAM disk
        self.hbios, self.calls = hbios, []
        if hbios:
            m.set_memory_block(IDENT, bytes([ord('W'), ord('W') ^ 0xFF]))
            m.set_memory_block(0xFFFC, bytes([IDENT & 255, IDENT >> 8]))
            m.set_memory_block(8, bytes([0xC9]))
            m.set_breakpoint(8)
        m.set_input_callback(self._in)
        m.set_output_callback(self._out)
        self.drive = drive
        self.block = block          # CONIN waits, instead of returning CR
        self.dma = 0x80
        self.ro_drives = 0
        self.found = []             # what search next is still to give
        fcb = fcb_name(tail.split()[0]) if tail.split() else bytes([0]) + b' ' * 11
        m.set_memory_block(0x5C, fcb + bytes(24))
        t = (' ' + tail.upper()).encode() if tail else b''
        m.set_memory_block(0x80, bytes([len(t)]) + t + b'\0')
        m.pc = 0x100
        m.sp = BDOS - 4
        m.set_memory_block(BDOS - 4, b'\0\0')      # RET from the .COM -> 0
        self.inq = bytearray()
        self.out = bytearray()
        self.idle = 0
        self.exited = False

    def _in(self, port):
        p = port & 0xFF
        self.ports.add(p)
        if not self.mrz80:
            return 0xFF
        if p == 0xBC:
            a, self.ptr = self.ptr - RD_BASE, self.ptr + 1 & 0xFFFFFFFF
            return self.rd[a] if 0 <= a < RD_SIZE else 0xFF
        if p == 0xD9:
            return self.periph.perf_read()
        if 0xC0 <= p <= 0xCF:
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if 0xA0 <= p <= 0xA7:
            return self.periph.fp_read(p - 0xA0)
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        self.ports.add(p)
        if not self.mrz80:
            return
        if p == 0xBC:
            a, self.ptr = self.ptr - RD_BASE, self.ptr + 1 & 0xFFFFFFFF
            if 0 <= a < RD_SIZE:
                self.rd[a] = v
        elif 0xB8 <= p <= 0xBB:
            n = 8 * (p - 0xB8)
            self.ptr = self.ptr & ~(0xFF << n) | v << n
        elif p == 0xD9:
            self.periph.perf_cmd(v)
        elif 0xC0 <= p <= 0xCF:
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
        elif f == 26:
            self.dma = m.de
            self._ret()
        elif f == 29:
            self._ret(self.ro_drives & 255)
            m.hl = self.ro_drives
        elif f in (15, 16, 17, 18, 19, 20, 21, 22, 23, 33, 34, 35) and self.drive:
            self._ret(self._file(f, m.de))
        else:
            self._ret(0x22 if f == 12 else 0)

    def _path(self, fcb):
        mem = self.m.memory
        text = bytes(c & 127 for c in mem[fcb + 1:fcb + 12]).decode()   # bit 7: attributes
        name, ext = text[:8].strip(), text[8:].strip()
        want = (name + ('.' + ext if ext else '')).upper()
        for f in os.listdir(self.drive):
            if f.upper() == want:
                return os.path.join(self.drive, f)
        return os.path.join(self.drive, want)

    def _file(self, f, fcb):
        """The file BDOS functions; returns the A register."""
        mem = self.m.memory
        if f in (17, 18):                           # search: the directory entries, one at a time
            if f == 17:
                self._search(bytes(mem[fcb:fcb + 16]))
            if not self.found:
                return 0xFF
            self.m.set_memory_block(self.dma, bytes([0xE5]) * 32 + self.found.pop(0) + bytes([0xE5]) * 64)
            return 1
        path = self._path(fcb)
        if f in (15, 16):                           # open, close
            if not os.path.exists(path):
                return 0xFF
            if f == 15 and not os.access(path, os.W_OK):
                self.m.set_memory_block(fcb + 9, bytes([mem[fcb + 9] | 0x80]))
            return 0
        if f == 19:                                 # delete
            if not os.path.exists(path):
                return 0xFF
            os.unlink(path)
            return 0
        if f == 23:                                 # rename
            if not os.path.exists(path):
                return 0xFF
            os.rename(path, self._path(fcb + 16))
            return 0
        if f == 22:                                 # make
            open(path, 'wb').close()
            return 0
        if not os.path.exists(path):
            return 0xFF if f == 35 else 1
        size = os.path.getsize(path)
        rec = mem[fcb + 33] | mem[fcb + 34] << 8 | mem[fcb + 35] << 16
        if f in (20, 21):                           # sequential: extent, S2, CR
            rec = (mem[fcb + 14] & 63) << 12 | (mem[fcb + 12] & 31) << 7 | mem[fcb + 32]
            n = rec + 1
            self.m.set_memory_block(fcb + 12, bytes([n >> 7 & 31, 0, n >> 12]))
            self.m.set_memory_block(fcb + 32, bytes([n & 127]))
            f += 13                                 # the same as random, from here on
        if f == 35:                                 # file size, in records
            n = (size + 127) // 128
            self.m.set_memory_block(fcb + 33, bytes([n & 255, n >> 8 & 255, n >> 16 & 255]))
            return 0
        if rec >= 1 << 18:
            return 6                                # seek past the end
        if f == 33:                                 # read random
            if rec * 128 >= size:
                return 1                            # unwritten data
            with open(path, 'rb') as h:
                h.seek(rec * 128)
                data = h.read(128).ljust(128, b'\x1a')
            self.m.set_memory_block(self.dma, data)
            return 0
        with open(path, 'r+b') as h:                # write random
            h.seek(rec * 128)
            h.write(bytes(mem[self.dma:self.dma + 128]))
        return 0

    def _search(self, want):
        """The entries for an FCB: all extents of 16 KB if it has ? for them, or the first."""
        self.found = []
        for name in os.listdir(self.drive):
            path = os.path.join(self.drive, name)
            n = (os.path.getsize(path) + 127) // 128
            fcb = fcb_name(name)[1:]
            if not os.path.isfile(path) or any(w not in (63, c) for w, c in zip(want[1:12], fcb)):
                continue
            for x in range(max(1, (n + 127) // 128) if want[12] == 63 else 1):
                self.found.append(bytes([0]) + fcb + bytes([x & 31, 0, x >> 5, min(128, n - 128 * x)]) + bytes(16))

    def _bios(self, i):
        if i < 2:                                   # BOOT, WBOOT
            self.exited = True
        elif i == 2:
            self._ret(0xFF if self.inq else 0)
        elif i == 3:                                # CONIN waits for input
            if self.inq or not self.block:
                self._ret(self._get() or 13)
            else:
                self.idle += 1
        elif i == 4:
            self.out.append(self.m.c)
            self._ret()
        else:
            self._ret(0)

    def _hbios(self):
        m = self.m
        self.calls.append((m.hl, m.de, m.bc))
        m.a = m.b
        m.hl, m.de, m.bc = m.hl + 1 & 0xFFFF, m.de + 2 & 0xFFFF, m.bc + 3 & 0xFFFF
        self._ret()

    def type(self, text):
        """Queue console input; newlines become CR."""
        self.inq += text.replace('\n', '\r').encode('latin1')

    def step(self):
        """Run to the next system call, or for 100,000 T-states."""
        self.m.ticks_to_stop = 100000
        self.m.run()
        pc = self.m.pc
        if pc == BDOS:
            self._bdos()
        elif STUB <= pc < STUB + ENTRIES:
            self._bios(pc - STUB)
        elif pc == 0:
            self.exited = True
        elif pc == 8 and self.hbios:
            self._hbios()

    def run(self, until=None, limit=10**12):
        """Run until `until` (text) appears in new output, the program exits,
        or (with until=None) it is idle waiting for input.  Returns the new
        output.  Raises RuntimeError after `limit` T-states."""
        start, first = self.tracker.now(), len(self.out)
        want = until.encode() if until else None
        self.idle = 0
        while not self.exited:
            self.step()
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
