#!/usr/bin/env python3
"""Run a bare-metal Z-80 program (the bootable CamelFORTH kernel) in the
`z80` Python emulator, with the MrZ80 console and RAM-disk ports modelled.

Needs the emulator package:   pip install --user z80
The emulator is a stock Z-80.  With --custom (library: custom=True) the
MrZ80 core's FORTH instructions (HARDWARE.md, "Custom CPU instructions") are
carried out in Python at 14 T-states each, so kernels built with
CUSTNEXT/CUSTRSP run with the core's timing.  sim/run_forth.sh (GHDL, real
T80) is the reference for them.

Modelled hardware (see forth/io-multi.azm, HARDWARE.md):
  port 82h  console status: bit0 = RX byte ready, bit1 = TX ready (always)
  port 83h  console data
  port 80h  video-terminal status: TX ready, never any RX (input is on 82h)
  port 81h  video-terminal data (sink; captured in periph.vidout)
  B8h..BBh  MMU direct-access pointer, bytes 0..3, little-endian
  BCh       direct-access data port, pointer post-increments
  C0h..CFh  Benchmark timers: OUT latches a channel (ch0/1 = ms, ch2/3 = us,
            counted from frame_tick at 10 MHz), IN reads the latched bytes
  A0h..A7h  front-panel subsystem registers (see Peripherals)
  0Eh/0Fh   Dazzler control/format registers (port model only, no snoop)
The RAM disk (FORTH blocks) is the --blk file placed at physical --rd-base
(default 0x07800000, the address io-multi.azm uses), so the kernel's own
LOAD / BLOCK / read-file words work unchanged.  64 KB of flat RAM.

Command line:
  tools/z80sim.py [--bin FILE | --build] [--blk forth.blk] [-f FILE]... [-e LINE]...
    --build   assemble forth/camel80.azm (-D BOOTABLE=1) into a scratch dir
    -e LINE   send LINE (+CR) to the console       (repeatable)
    -f FILE   send each line of FILE               (repeatable)
              (-e and -f are sent in command-line order)
    --echo    print the whole transcript (default: only output after boot)
  e.g.  tools/z80sim.py --build --blk forth/blocks/forth.blk \\
            -e '0 LOAD' -e '1 LOAD' -e 'blocks' -e '30 49 THRU'

As a library (tools/ on sys.path):
  from z80sim import Z80Forth
  f = Z80Forth('forth/camel80.bin', blk='forth/blocks/forth.blk')
  out = f.send('1 2 + .')           # -> text the line produced
  f.poke(0x9000, b'\\xf3\\xc3'); f.peek(0x9000, 2)
"""
import argparse, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RD_BASE = 0x07800000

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
    """The MrZ80 core's custom FORTH instructions, 14 T-states each:
    F_NEXT (ED 92) and PUSHIX/POPIX (ED C5/D5/E5, ED C1/D1/E1).

    A breakpoint is set on every such byte pair in the loaded image (code
    written later at run time is not seen).  A breakpoint on a pair that is
    data or part of another instruction never fires.
    """

    T = 14
    PUSH = {0xC5: 'bc', 0xD5: 'de', 0xE5: 'hl'}
    POP = {0xC1: 'bc', 0xD1: 'de', 0xE1: 'hl'}

    def __init__(self, machine, image, base=0):
        self.m = machine
        self.at = {base + i for i in range(len(image) - 1)
                   if image[i] == 0xED and (image[i + 1] == 0x92
                                            or image[i + 1] in self.PUSH
                                            or image[i + 1] in self.POP)}
        for a in self.at:
            machine.set_breakpoint(a)

    def execute(self):
        """Execute the custom instructions at PC (there may be several in
        a row); returns their T-states, 0 if PC is not on one."""
        m, mem, t = self.m, self.m.memory, 0
        while m.pc in self.at:
            pc = m.pc
            op = mem[pc + 1]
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
        # Benchmark timers: four 32-bit snapshot latches.  OUT latches the
        # free-running counter; IN reads the latched bytes, LSB first.
        self.tlatch = [0, 0, 0, 0]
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
        t = self.tracker.now()
        return ((t // 10000) if ch < 2 else (t // 10)) & 0xFFFFFFFF

    def timer_read(self, ch, i):
        return (self.tlatch[ch] >> (8 * i)) & 0xFF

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


class Z80Forth:
    def __init__(self, binfile, blk=None, rd_base=RD_BASE, ram=None,
                 custom=False):
        try:
            import z80
        except ImportError:
            sys.exit("z80sim: the 'z80' package is missing: pip install --user z80")
        self.m = z80.Z80Machine()
        img = open(binfile, 'rb').read()
        self.m.set_memory_block(0, img)
        self.rd_base = rd_base
        self.blk = bytearray(open(blk, 'rb').read()) if blk else bytearray()
        self.ptr = [0, 0, 0, 0]
        self.inq = bytearray()
        self.out = bytearray()
        self.idle = 0
        self.tracker = TickTracker(self.m)
        if custom:
            self.tracker.custom = CustomOps(self.m, img)
        self.periph = Peripherals(self.m, self.tracker)
        self.m.set_input_callback(self._in)
        self.m.set_output_callback(self._out)
        self.settle()                       # boot banner + first prompt

    # ---- I/O model ---------------------------------------------------
    def _p(self):
        return self.ptr[0] | self.ptr[1] << 8 | self.ptr[2] << 16 | self.ptr[3] << 24

    def _setp(self, v):
        for i in range(4):
            self.ptr[i] = (v >> (8 * i)) & 255

    def _in(self, port):
        p = port & 0xFF
        if p == 0x82:
            if not self.inq:
                self.idle += 1
            return (1 if self.inq else 0) | 2
        if p == 0x83:
            return self.inq.pop(0) if self.inq else 0
        if p == 0x80:                       # video terminal: TX ready, no RX
            return 2
        if p == 0xBC:
            a = self._p() - self.rd_base
            self._setp(self._p() + 1)
            return self.blk[a] if 0 <= a < len(self.blk) else 0xFF
        if 0xC0 <= p <= 0xCF:               # benchmark timer latches
            return self.periph.timer_read((p - 0xC0) >> 2, (p - 0xC0) & 3)
        if 0xA0 <= p <= 0xA7:               # front panel
            return self.periph.fp_read(p - 0xA0)
        if p == 0x0E:                       # Dazzler status: static model
            return 0xFF
        return 0xFF

    def _out(self, port, v):
        p = port & 0xFF
        if p == 0x83:
            self.out.append(v)
            self.idle = 0                   # TX also polls 82h: not "idle"
        elif p == 0x81:                     # video terminal data: sink
            self.periph.vidout.append(v)
        elif 0xB8 <= p <= 0xBB:
            self.ptr[p - 0xB8] = v
        elif p == 0xBC:
            a = self._p() - self.rd_base
            self._setp(self._p() + 1)
            if 0 <= a < len(self.blk):
                self.blk[a] = v
        elif 0xC0 <= p <= 0xCF:             # timer: any port latches its channel
            ch = (p - 0xC0) >> 2
            self.periph.tlatch[ch] = self.periph._now(ch)
        elif 0xA0 <= p <= 0xA7:             # front panel
            self.periph.fp_write(p - 0xA0, v)
        elif p == 0x0E:                     # Dazzler: enable + base
            self.periph.dz_en = (v >> 7) & 1
            self.periph.dz_base = (v & 0x7F) << 9
        elif p == 0x0F:                     # Dazzler: format
            self.periph.dz_mode = v

    # ---- driving -----------------------------------------------------
    def settle(self, chunk=100000, limit=6000, quiet_polls=300):
        """Run until the kernel is waiting for input.  Returns the number
        of chunks used, or -1 if it never went idle (hung / crashed /
        still running a long word)."""
        self.idle = 0
        for i in range(limit):
            self.m.ticks_to_stop = chunk
            self.m.run()
            if not self.inq and self.idle > quiet_polls:
                return i
        return -1

    def send(self, line):
        """Type LINE + CR; return (text, settled_ok)."""
        n = len(self.out)
        self.inq.extend(line.encode() + b'\r')
        ok = self.settle() >= 0
        return bytes(self.out[n:]).decode('latin1').replace('\r', ''), ok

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
    defs = ['-D', 'BOOTABLE=1']
    if custom:
        defs += ['-D', 'CUSTNEXT=1', '-D', 'CUSTRSP=1']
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
    ap.add_argument('-e', dest='todo', action=Seq, default=[], metavar='LINE')
    ap.add_argument('-f', dest='todo', action=Seq, default=[], metavar='FILE')
    ap.add_argument('--echo', action='store_true', help='include the boot banner')
    a = ap.parse_args()
    if not a.bin and not a.build:
        ap.error('give --bin FILE or --build')
    binfile = build_kernel(a.custom) if a.build else a.bin
    f = Z80Forth(binfile, a.blk, a.rd_base, custom=a.custom)
    if a.echo:
        sys.stdout.write(bytes(f.out).decode('latin1').replace('\r', ''))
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
