#!/usr/bin/env python3
"""Run a bare-metal Z-80 program (the bootable CamelFORTH kernel) in the
`z80` Python emulator, with the MrZ80 console and RAM-disk ports modelled.

Needs the emulator package:   pip install --user z80
The emulator is a stock Z-80.  With --custom (library: custom=True) the
MrZ80 core's FORTH instructions (HARDWARE.md, "Custom CPU instructions") are
carried out in Python with the core's T-state counts, so kernels built with
CUSTNEXT/CUSTRSP/CUSTCF run with the core's timing.  sim/run_forth.sh (GHDL, real
T80) is the reference for them.

Modelled hardware (see forth/plat-boot.azm, HARDWARE.md):
  port 82h  console status: bit0 = RX byte ready, bit1 = TX ready (always)
  port 83h  console data
  port 80h  video-terminal status, as 82h
  port 81h  video-terminal data (output captured in periph.vidout)
  B8h..BBh  MMU direct-access pointer, bytes 0..3, little-endian
  BCh       direct-access data port, pointer post-increments
  C0h..CFh  Benchmark timers: OUT latches a channel (ch0/1 = ms, ch2/3 = us,
            counted from frame_tick at 10 MHz), IN reads the latched bytes
  D8h       CPU speed: sets the time per T-state (no wait states, OSD = 10 MHz)
  A0h..A7h  front-panel subsystem registers (see Peripherals)
  DCh..DFh  bitmap graphics: registers; the picture memory is f.pic, 64 KB at
            physical 08000000h, reached through the direct-access port
  0Eh/0Fh   Dazzler control/format registers (port model only, no snoop)
  90h..97h  image block device, backed by the --img file (BlockDev)
  88h..8Fh  SPI SD card, backed by the --sd file (BlockDev)
The RAM disk (FORTH blocks) is the --blk file placed at physical --rd-base
(default 0x07800000, the address plat-boot.azm uses), so the kernel's own
LOAD and the block system's RAM-disk unit work unchanged.  64 KB of flat RAM.
The two block devices answer at once (no SPI or HPS latency); writes go
straight through to their files.

Command line:
  tools/z80sim.py [--bin FILE | --build] [--blk forth.blk] [-f FILE]... [-e LINE]...
    --build   assemble forth/camel80.azm into a scratch dir
    --img F   image file for the 90h block device (--img-ro: read-only)
    --sd F    image file standing in for the SD card on 88h
    -e LINE   send LINE (+CR) to the console       (repeatable)
    -f FILE   send each line of FILE               (repeatable)
              (-e and -f are sent in command-line order)
    --console serial|video   the console to choose at the kernel's start-up
              question; -e and -f lines and the output use it (default serial)
    --echo    print the whole transcript (default: only output after boot)
  e.g.  tools/z80sim.py --build --blk forth/blocks/forth.blk \\
            -e INIT -e disasm

As a library (tools/ on sys.path):
  from z80sim import Z80Forth
  f = Z80Forth('forth/camel80.bin', blk='forth/blocks/forth.blk')
  out = f.send('1 2 + .')           # -> text the line produced
  f.poke(0x9000, b'\\xf3\\xc3'); f.peek(0x9000, 2)
With console=None the kernel is left at the start-up question: type with
f.inq (serial) and f.vinq (video), read f.out and f.periph.vidout.  A device
in f.txstall ('serial', 'video') is not ready to send; for the serial port
that is CTS held off.
"""
import argparse, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RD_BASE = 0x07800000
RD_SIZE = 16384 * 512

# The z80 package's frame_tick wraps every 100,000 T-states (its C core
# raises an end-of-frame event at that period).  run() is therefore wrapped
# so it executes in slices smaller than one frame: each slice's frame_tick
# delta is then unambiguous, an absolute tick total can be accumulated, and
# a timer latch taken mid-slice can be interpolated exactly.
TICKS_PER_FRAME = 100000
RUN_SLICE = 90000                 # < one frame, plus instruction slack
_EV_TICKS_LIMIT = 4               # z80.Z80Machine._TICKS_LIMIT_HIT


class TickTracker:
    """Absolute T-state counter built on the wrapping frame_tick.

    Replaces ``machine.run`` with a sliced version; semantics seen by
    callers are unchanged (run to ``ticks_to_stop`` or the next event,
    return the event mask).  ``now()`` is exact at any point, including
    inside an input/output callback.
    """

    def __init__(self, machine):
        self.m = machine
        self.abs_ticks = 0         # ticks before the current slice
        self.slice_ft0 = 0         # frame_tick at the start of the slice
        self.custom = None         # CustomOps, or None for a stock Z-80
        self._orig_run = machine.run
        machine.run = self.run

    def run(self):
        target = self.m.ticks_to_stop
        done = 0
        events = 0
        while target == 0 or done < target:
            if target:
                self.m.ticks_to_stop = min(RUN_SLICE, target - done)
            self.slice_ft0 = self.m.frame_tick
            r = self._orig_run()
            d = (self.m.frame_tick - self.slice_ft0) % TICKS_PER_FRAME
            self.abs_ticks += d
            done += d
            if self.custom and r & self.m._BREAKPOINT_HIT:
                t = self.custom.execute()
                if t:              # emulated: carry on running
                    self.abs_ticks += t
                    done += t
                    self.slice_ft0 = self.m.frame_tick
                    continue
            events |= r
            if target == 0 or not (r & _EV_TICKS_LIMIT):
                break              # unbounded, or stopped by another event
        return events

    def now(self):
        """Absolute T-states right now (safe mid-slice)."""
        e = (self.m.frame_tick - self.slice_ft0) % TICKS_PER_FRAME
        return self.abs_ticks + e


class CustomOps:
    """The MrZ80 core's custom FORTH instructions: F_NEXT (ED 92) and
    PUSHIX/POPIX (ED C5/D5/E5, ED C1/D1/E1), 14 T-states each, and the code
    fields F_ENTER (ED 90, 20 T) and F_DOVAR (ED 91, 21 T).

    A breakpoint is set on every such byte sequence in the loaded image.  A
    breakpoint on bytes that are data or part of another instruction never
    fires.  Code written later at run time is not seen, which matters for
    the code fields: every colon definition and VARIABLE compiled at run
    time starts with one.  So when the image has code fields, a breakpoint
    also goes on every JP (HL) byte, and execute() carries on through any
    code field that an F_NEXT or a JP (HL) lands on.  Those are the ways
    CamelFORTH enters a word (NEXT; EXECUTE and deferred words); a code
    field reached any other way from code compiled at run time is missed.
    """

    T = 14
    T_ENTER = 20
    T_DOVAR = 21
    PUSH = {0xC5: 'bc', 0xD5: 'de', 0xE5: 'hl'}
    POP = {0xC1: 'bc', 0xD1: 'de', 0xE1: 'hl'}

    def __init__(self, machine, image, base=0):
        self.m = machine
        self.at = {base + i for i in range(len(image) - 1)
                   if image[i] == 0xED and (image[i + 1] == 0x92
                                            or image[i + 1] in self.PUSH
                                            or image[i + 1] in self.POP)}
        cf = {base + i for i in range(len(image) - 2)
              if image[i] == 0xED and image[i + 1] in (0x90, 0x91)
              and image[i + 2] == 0}
        self.jphl = ({base + i for i in range(len(image)) if image[i] == 0xE9}
                     if cf else set())
        for a in self.at | cf | self.jphl:
            machine.set_breakpoint(a)

    def execute(self):
        """Execute the custom instructions at PC (there may be several in
        a row); returns their T-states, 0 if PC is not on one."""
        m, mem, t = self.m, self.m.memory, 0
        while True:
            pc = m.pc
            op = mem[(pc + 1) & 0xFFFF]
            if mem[pc] == 0xED and op in (0x90, 0x91) and mem[(pc + 2) & 0xFFFF] == 0:
                pfa = (pc + 3) & 0xFFFF
                if op == 0x90:                  # F_ENTER: IP to the return stack
                    de, ix = m.de, (m.ix - 2) & 0xFFFF
                    mem[ix] = de & 255
                    mem[(ix + 1) & 0xFFFF] = de >> 8
                    m.ix = ix
                    m.de = pfa
                    t += self.T_ENTER
                else:                           # F_DOVAR: TOS to the data stack
                    bc, sp = m.bc, (m.sp - 2) & 0xFFFF
                    mem[sp] = bc & 255
                    mem[(sp + 1) & 0xFFFF] = bc >> 8
                    m.sp = sp
                    m.bc = pfa
                    t += self.T_DOVAR
                de = m.de                       # then F_NEXT
                m.pc = mem[de] | mem[(de + 1) & 0xFFFF] << 8
                m.de = (de + 2) & 0xFFFF
            elif pc in self.jphl and mem[pc] == 0xE9:           # JP (HL), 4 T
                m.pc = m.hl
                t += 4
            elif (pc in self.at and mem[pc] == 0xED
                  and (op == 0x92 or op in self.PUSH or op in self.POP)):
                if op == 0x92:
                    de = m.de
                    m.pc = mem[de] | mem[(de + 1) & 0xFFFF] << 8
                    m.de = (de + 2) & 0xFFFF
                else:
                    ix = m.ix
                    if op in self.PUSH:
                        v = getattr(m, self.PUSH[op])
                        ix = (ix - 2) & 0xFFFF
                        mem[ix] = v & 255
                        mem[(ix + 1) & 0xFFFF] = v >> 8
                    else:
                        setattr(m, self.POP[op],
                                mem[ix] | mem[(ix + 1) & 0xFFFF] << 8)
                        ix = (ix + 2) & 0xFFFF
                    m.ix = ix
                    m.pc = (pc + 2) & 0xFFFF
                t += self.T
            else:
                return t


class Peripherals:
    """Model of the MrZ80 I/O peripherals beyond the console and the MMU
    direct-access port: the video terminal ($80/$81), the Benchmark timers
    ($C0-$CF), the Cromemco Dazzler ($0E/$0F) and the front-panel subsystem
    ($A0-$A7).  See HARDWARE.md and Components/FRONTPANEL/README.md.

    The Z80 runs at 10 MHz (one cycle in five of the 50 MHz system clock),
    so the timer counters track the absolute T-state count from the
    TickTracker: 1 ms = 10000 T-states, 1 us = 10.  Like the hardware they
    start at 0 and are never reset.

    The Dazzler model covers the port registers only -- there is no
    write-snoop (that would need a per-write memory callback).  Programs
    that draw the classic way (write the picture window while enabled) put
    the same bytes in window RAM and in the hardware's snoop buffer, so a
    checker can verify the picture by reading window RAM; it must only
    check that the program enabled the Dazzler with the expected base and
    mode (``dz_en``/``dz_base``/``dz_mode``).  The invariant matches the
    hardware: bytes written *before* enable never reach the screen.
    """

    def __init__(self, machine, tracker):
        self.m = machine
        self.tracker = tracker
        # video terminal: TX sink + "no RX ever" status (input lives on the
        # serial console, $82/$83); programs that only drive the video
        # terminal still produce checkable output in `vidout`.
        self.vidout = bytearray()
        # Dazzler ($0E/$0F): enable + picture base, format register
        self.dz_en = 0
        self.dz_base = 0                    # value[6:0] * $0200
        self.dz_mode = 0
        # Bitmap graphics ($DC-$DF): control, first row; None = a core without
        self.bm_ctl, self.bm_first = 0, 0
        # Benchmark timers: four 32-bit snapshot latches.  OUT latches the
        # free-running counter; IN reads the latched bytes, LSB first.
        self.tlatch = [0, 0, 0, 0]
        # CPU speed port ($D8): the time per T-state follows it.  Memory
        # wait states and the longer I/O strobes are not modelled.
        self.speed = 0x00
        self.osd = 0                        # the OSD's CPU Speed
        self.ns, self.ns_at = 0, 0          # time and tick of the last change
        # Performance counters ($D9): latched bytes and read position.  Only
        # T-states, clocks and I/O operations are counted; the rest stay 0.
        self.p_ios = [0, 0]                 # reads, writes since the reset
        self.p_base = (0, 0)                # T-states and ns at the reset
        self.p_latch, self.p_pos = bytes(96), 0
        # Front panel ($A0-$A7): brightness, pointer, mode, profile, map,
        # colour stream and framebuffer (reset values per the README).
        self.fp_bright = 0xFF
        self.fp_ptr = 0
        self.fp_mode = 0x06
        self.fp_profile = 0
        self.fp_map_hi = 0
        self.fp_map = [0] * 256
        self.fp_colors = [0] * (256 * 6)
        self.fp_colctr = 0
        self.fp_fb = [0] * 256

    # -- timers --------------------------------------------------------
    def _now(self, ch):
        ns = self._ns()
        return ((ns // 1000000) if ch < 2 else (ns // 1000)) & 0xFFFFFFFF

    def _ns(self):
        return self.ns + (self.tracker.now() - self.ns_at) * (100, 60, 40)[self.speed & 3]

    def set_speed(self, v):
        self.ns, self.ns_at = self._ns(), self.tracker.now()
        self.speed = (0x80 | min(v & 3, 2)) if v & 0x80 else self.osd

    def set_osd(self, n):
        """The user picks a speed in the OSD: that ends the software's."""
        self.osd = n
        self.set_speed(0)

    def timer_read(self, ch, i):
        return (self.tlatch[ch] >> (8 * i)) & 0xFF

    # -- performance counters ------------------------------------------
    def perf_counts(self):
        """The twelve counters (HARDWARE.md, port $D9)."""
        n = [0] * 12
        n[4] = self.tracker.now() - self.p_base[0]
        n[6], n[7] = self.p_ios
        n[9] = (self._ns() - self.p_base[1]) // 20
        return n

    def perf_cmd(self, v):
        if v & 1:
            self.p_latch = b''.join((n % 2**64).to_bytes(8, 'little') for n in self.perf_counts())
            self.p_pos = 0
        if v & 2:
            self.p_ios = [0, 0]
            self.p_base = (self.tracker.now(), self._ns())

    def perf_read(self):
        self.p_pos += 1
        return self.p_latch[self.p_pos - 1] if self.p_pos <= 96 else 0

    # -- bitmap graphics -----------------------------------------------
    def bm_read(self, off):
        if self.bm_ctl is None:
            return 0xFF
        return (self.bm_ctl, 0x80, self.bm_first, 0)[off]     # always in the blank

    def bm_write(self, off, v):
        if self.bm_ctl is not None:
            if off == 0:
                self.bm_ctl = v & 0x81
            elif off == 2 and v < 204:
                self.bm_first = v

    # -- front panel ---------------------------------------------------
    def fp_write(self, off, v):
        if off == 0:
            self.fp_bright = v
        elif off == 1:
            self.fp_map_hi = v & 3
        elif off == 2:
            self.fp_ptr = v
        elif off == 3:
            self.fp_colors[self.fp_ptr * 6 + self.fp_colctr] = v
            self.fp_colctr += 1
            if self.fp_colctr == 6:
                self.fp_colctr = 0
                self.fp_ptr = (self.fp_ptr + 1) & 255
        elif off == 4:
            self.fp_mode = v
        elif off == 5:
            self.fp_map[self.fp_ptr] = v | (self.fp_map_hi << 8)
            self.fp_ptr = (self.fp_ptr + 1) & 255
        elif off == 6:
            self.fp_fb[self.fp_ptr] = v & 1
            self.fp_ptr = (self.fp_ptr + 1) & 255
        elif off == 7:
            self.fp_profile = v & 7

    def fp_read(self, off):
        if off == 0:
            return self.fp_bright
        if off == 1:
            return (self.fp_map[self.fp_ptr] >> 8) & 3
        if off == 2:
            return self.fp_ptr
        if off == 4:
            return self.fp_mode & 0x0F
        if off == 5:
            v = self.fp_map[self.fp_ptr] & 0xFF
            self.fp_ptr = (self.fp_ptr + 1) & 255
            return v
        if off == 6:
            v = self.fp_fb[self.fp_ptr]
            self.fp_ptr = (self.fp_ptr + 1) & 255
            return v
        if off == 7:
            return self.fp_profile
        return 0xFF                          # +3 is write-only


class BlockDev:
    """The image block device (90h) or the SPI SD card (88h): the same
    registers (HARDWARE.md, "Storage").  +0 DATA, +1 STATUS/CONTROL,
    +2..+5 LBA0..LBA3 (write).  CONTROL 2 returns the size in sectors, 4
    bytes.  capcmd=False models an FPGA build without that command.  After the
    last byte of a write the device is busy for a few polls; a write to a
    sector in `wrfail` then fails.  Reads at +5..+7: the image device's size in
    sectors (24 bits, saturating); the SD card's diagnostics (idle state).
    With no file the image device reads 90h (no image) and the SD card
    stays in initialisation (90h), like a socket with no card."""

    def __init__(self, path, sd=False, readonly=False, capcmd=True):
        self.capcmd = capcmd
        self.sd, self.readonly, self.path = sd, readonly, path
        self.data = bytearray(open(path, 'rb').read()) if path else None
        self.lba = [0, 0, 0, 0]
        self.err = 0
        self.wrfail = set()           # sectors that cannot be written
        self.busy = 0                 # polls until a write has finished
        self.mode = None              # None idle, 'r' reading, 'w' writing
        self.buf = bytearray()
        self.pos = 0

    def sectors(self):
        return len(self.data) // 512 if self.data is not None else 0

    def status(self):
        if self.data is None:
            return 0x90
        if self.busy:
            self.busy -= 1
            if not self.busy:
                self._store()
            return 0x20
        st = {None: 0x80, 'r': 0xE0, 'w': 0xA0}[self.mode]
        if not self.sd and self.readonly:
            st |= 8
        return st | (4 if self.err else 0)

    def read(self, off):
        if off == 0:
            if self.mode != 'r':
                return 0xFF
            v = self.buf[self.pos]
            self.pos += 1
            if self.pos == len(self.buf):
                self.mode = None
            return v
        if off == 1:
            return self.status()
        if off >= 5:
            if self.sd:
                return (0x09, 0x09, 0x10)[off - 5]
            n = min(self.sectors(), 0xFFFFFF)
            return (n >> (8 * (off - 5))) & 255
        return 0xFF

    def write(self, off, v):
        if off == 0:
            if self.mode == 'w':
                self.buf[self.pos] = v
                self.pos += 1
                if self.pos == 512:
                    self.mode = None
                    self.busy = 3
        elif off == 1 and self.busy:
            pass                      # not idle: ignored
        elif off == 1 and v == 2:
            if self.mode is None and self.data is not None and self.capcmd:
                n = self.sectors() if self.sd else min(self.sectors(), 0xFFFFFF)
                self.err, self.pos, self.mode = 0, 0, 'r'
                self.buf = bytearray(n.to_bytes(4, 'little'))
        elif off == 1 and self.mode is None and self.data is not None and v in (0, 1):
            n = self.lba[0] | self.lba[1] << 8 | self.lba[2] << 16 | self.lba[3] << 24
            bad = n >= self.sectors() or (v == 1 and self.readonly)
            if bad:
                self.err = 1
                return
            self.err, self.cur, self.pos = 0, n, 0
            if v == 0:
                self.buf = bytearray(self.data[n * 512:n * 512 + 512].ljust(512, b'\xff'))
                self.mode = 'r'
            else:
                self.buf = bytearray(512)
                self.mode = 'w'
        elif 2 <= off <= 5:
            self.lba[off - 2] = v

    def _store(self):
        n = self.cur
        if n >= self.sectors():
            return                    # beyond the card: dropped
        if n in self.wrfail:
            self.err = 1
            return
        self.data[n * 512:n * 512 + 512] = self.buf
        if self.path:
            with open(self.path, 'r+b') as f:
                f.seek(n * 512)
                f.write(self.buf)


class Z80Forth:
    def __init__(self, binfile, blk=None, rd_base=RD_BASE, ram=None,
                 custom=False, img=None, img_ro=False, sd=None,
                 console='serial', txstall=()):
        try:
            import z80
        except ImportError:
            sys.exit("z80sim: the 'z80' package is missing: pip install --user z80")
        self.m = z80.Z80Machine()
        kernel = open(binfile, 'rb').read()
        self.m.set_memory_block(0, kernel)
        self.rd_base = rd_base
        # The RAM disk is 8 MB (16384 sectors); the --blk file fills its start.
        self.blk = bytearray(open(blk, 'rb').read()) if blk else bytearray()
        self.blk.extend(bytes(max(0, RD_SIZE - len(self.blk))))
        self.pic = bytearray(65536)         # on-chip RAM: the bitmap picture
        self.ptr = [0, 0, 0, 0]
        self.inq = bytearray()              # serial port
        self.out = bytearray()
        self.vinq = bytearray()             # video terminal keyboard
        self.txstall = set(txstall)
        self.console = console
        self.idle = 0
        self.tracker = TickTracker(self.m)
        if custom:
            self.tracker.custom = CustomOps(self.m, kernel)
        self.periph = Peripherals(self.m, self.tracker)
        self.img = BlockDev(img, readonly=img_ro)
        self.sd = BlockDev(sd, sd=True)
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)
        self.settle()                       # boot banner + first prompt
        if console and self.ASK in self.out + self.periph.vidout:
            self._queue().extend(b' ')      # choose the console
            self.settle()

    ASK = b'Press SPACE'                    # the start-up console question

    def _queue(self):
        """The input queue of the console in use."""
        return self.vinq if self.console == 'video' else self.inq

    def _screen(self):
        """The output of the console in use."""
        return self.periph.vidout if self.console == 'video' else self.out

    # ---- I/O model ---------------------------------------------------
    def _p(self):
        return self.ptr[0] | self.ptr[1] << 8 | self.ptr[2] << 16 | self.ptr[3] << 24

    def _setp(self, v):
        for i in range(4):
            self.ptr[i] = (v >> (8 * i)) & 255

    def _in(self, port):
        p = port & 0xFF
        self.periph.p_ios[0] += 1
        if p == 0xD9:                       # performance counters
            return self.periph.perf_read()
        if p == 0x82:
            if not self.inq:
                self.idle += 1
            return (1 if self.inq else 0) | (8 if 'serial' in self.txstall else 2)
        if p == 0x83:
            return self.inq.pop(0) if self.inq else 0
        if p == 0x80:                       # video terminal
            if not self.vinq:
                self.idle += 1
            return (1 if self.vinq else 0) | (0 if 'video' in self.txstall else 2)
        if p == 0x81:
            return self.vinq.pop(0) if self.vinq else 0
        if p == 0xBC:
            a = self._p() - self.rd_base
            if self._p() >> 16 == 0x800:
                a = self._p() & 0xFFFF
                self._setp(self._p() + 1)
                return self.pic[a]
            self._setp(self._p() + 1)
            return self.blk[a] if 0 <= a < len(self.blk) else 0xFF
        if 0xC0 <= p <= 0xCF:               # benchmark timer latches
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if p == 0xD8:                       # CPU speed
            return self.periph.speed
        if 0xA0 <= p <= 0xA7:               # front panel
            return self.periph.fp_read(p - 0xA0)
        if 0xDC <= p <= 0xDF:               # bitmap graphics
            return self.periph.bm_read(p - 0xDC)
        if p == 0x0E:                       # Dazzler status: static model
            return 0xFF
        if 0x90 <= p <= 0x97:
            return self.img.read(p - 0x90)
        if 0x88 <= p <= 0x8F:
            return self.sd.read(p - 0x88)
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        self.periph.p_ios[1] += 1
        if p == 0xD9:                       # performance counters
            self.periph.perf_cmd(v)
        elif p == 0x83:
            self.out.append(v)
            self.idle = 0                   # TX also polls 82h: not "idle"
        elif p == 0x81:                     # video terminal data
            self.periph.vidout.append(v)
            self.idle = 0
        elif 0xB8 <= p <= 0xBB:
            self.ptr[p - 0xB8] = v
        elif p == 0xBC:
            a = self._p() - self.rd_base
            if self._p() >> 16 == 0x800:
                self.pic[self._p() & 0xFFFF] = v
            self._setp(self._p() + 1)
            if 0 <= a < len(self.blk):
                self.blk[a] = v
        elif 0xC0 <= p <= 0xCF:             # timer: any port latches its channel
            ch = (p - 0xC0) >> 2
            self.periph.tlatch[ch] = self.periph._now(ch)
        elif p == 0xD8:                     # CPU speed
            self.periph.set_speed(v)
        elif 0xA0 <= p <= 0xA7:             # front panel
            self.periph.fp_write(p - 0xA0, v)
        elif 0xDC <= p <= 0xDF:             # bitmap graphics
            self.periph.bm_write(p - 0xDC, v)
        elif p == 0x0E:                     # Dazzler: enable + base
            self.periph.dz_en = (v >> 7) & 1
            self.periph.dz_base = (v & 0x7F) << 9
        elif p == 0x0F:                     # Dazzler: format
            self.periph.dz_mode = v
        elif 0x90 <= p <= 0x97:
            self.img.write(p - 0x90, v)
        elif 0x88 <= p <= 0x8F:
            self.sd.write(p - 0x88, v)

    # ---- driving -----------------------------------------------------
    def settle(self, chunk=100000, limit=6000, quiet_polls=300):
        """Run until the kernel is waiting for input.  Returns the number
        of chunks used, or -1 if it never went idle (hung / crashed /
        still running a long word)."""
        self.idle = 0
        for i in range(limit):
            self.m.ticks_to_stop = chunk
            self.m.run()
            if not self._queue() and self.idle > quiet_polls:
                return i
        return -1

    def send(self, line, limit=None):
        """Type LINE + CR; return (text, settled_ok).  limit: as settle()."""
        out = self._screen()
        n = len(out)
        self._queue().extend(line.encode() + b'\r')
        ok = (self.settle(limit=limit) if limit else self.settle()) >= 0
        return bytes(out[n:]).decode('latin1').replace('\r', ''), ok

    def peek(self, addr, n=1):
        return bytes(self.m.memory[addr:addr + n])

    def poke(self, addr, data):
        self.m.set_memory_block(addr, bytes(data))


def build_kernel(custom=False):
    """Assemble the bootable kernel; custom=True uses the core's custom
    instructions (the camelf.bin build)."""
    d = tempfile.mkdtemp(prefix='z80sim-')
    for f in os.listdir(os.path.join(ROOT, 'forth')):
        if f.endswith('.azm'):
            with open(os.path.join(ROOT, 'forth', f), 'rb') as s, open(os.path.join(d, f), 'wb') as t:
                t.write(s.read())
    t = os.path.join(ROOT, 'tools')
    defs = []
    if custom:
        defs += ['-D', 'CUSTNEXT=1', '-D', 'CUSTRSP=1', '-D', 'CUSTCF=1']
    subprocess.run([f'{t}/um80.sh', 'camel80.azm', *defs, '-g', '-o', 'k.rel',
                    '-l', 'k.prn'], cwd=d, check=True, stdout=subprocess.DEVNULL)
    subprocess.run([f'{t}/ul80.sh', '-p', '0', '-x', '-o', 'k.hex', 'k.rel'], cwd=d,
                   check=True, stdout=subprocess.DEVNULL)
    subprocess.run(['objcopy', '-I', 'ihex', '-O', 'binary', 'k.hex', 'k.bin'], cwd=d, check=True)
    return os.path.join(d, 'k.bin')


class Seq(argparse.Action):
    def __call__(self, parser, ns, values, option_string=None):
        getattr(ns, self.dest).append((option_string, values))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--bin', help='bootable kernel binary (ORG 0)')
    ap.add_argument('--build', action='store_true', help='assemble forth/camel80.azm first')
    ap.add_argument('--custom', action='store_true',
                    help='emulate the custom FORTH instructions (with --build: build for them)')
    ap.add_argument('--blk', help='FORTH block file (the RAM disk), e.g. forth/blocks/forth.blk')
    ap.add_argument('--rd-base', type=lambda s: int(s, 0), default=RD_BASE)
    ap.add_argument('--img', help='image file for the 90h block device')
    ap.add_argument('--img-ro', action='store_true', help='the image is read-only')
    ap.add_argument('--sd', help='image file standing in for the SD card (88h)')
    ap.add_argument('-e', dest='todo', action=Seq, default=[], metavar='LINE')
    ap.add_argument('-f', dest='todo', action=Seq, default=[], metavar='FILE')
    ap.add_argument('--console', choices=('serial', 'video'), default='serial',
                    help="the console to choose at the kernel's start-up question")
    ap.add_argument('--echo', action='store_true', help='include the boot banner')
    a = ap.parse_args()
    if not a.bin and not a.build:
        ap.error('give --bin FILE or --build')
    binfile = build_kernel(a.custom) if a.build else a.bin
    f = Z80Forth(binfile, a.blk, a.rd_base, custom=a.custom, img=a.img,
                 img_ro=a.img_ro, sd=a.sd, console=a.console)
    if a.echo:
        sys.stdout.write(bytes(f._screen()).decode('latin1').replace('\r', ''))
    todo = []
    for kind, v in a.todo:                   # command-line order is kept
        todo += [v] if kind == '-e' else open(v).read().split('\n')[:-1]
    rc = 0
    for l in todo:
        text, ok = f.send(l)
        sys.stdout.write(text)
        if not ok:
            print('\nz80sim: no prompt after %r (hung, crashed or still running)' % l,
                  file=sys.stderr)
            rc = 2
            break
    sys.stdout.write('\n')
    return rc


if __name__ == '__main__':
    sys.exit(main())
