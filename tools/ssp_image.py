#!/usr/bin/env python3
"""ssp_image.py -- build the SSP monitor image that the OSD can load (.MRZ).

The image is the 128 KiB ROM of the SSP: the Mecrisp kernel and the monitor
(ssp/fw/apps/monitor.fs) compiled into its dictionary.  It takes seconds.

(`make -C ssp/fw image` runs this with dependency tracking.)

  tools/ssp_image.py                 build -> ssp/fw/build/mrz80-ssp.mrz
  tools/ssp_image.py --check         only see whether the source compiles
  tools/ssp_image.py -o /tmp/t.mrz   write the image somewhere else
  tools/ssp_image.py --install       also scp it to the MiSTer (see --dest)

The source is typed into the kernel, which runs in a small RISC-V emulator with
the board's memory map (tools/ssp_emu.c).  Any line that does not end in `ok.`
(unknown word, stack error, ...) fails the build, and so does source that needs
the SSP's hardware while it is compiled.

Two slower checks use the SSP's RTL (Verilator):
  make -C ssp/fw boot-check   boot the image there (seconds)
  make -C sim dict-rtl        compile the monitor there too, and require the same
                              image, byte for byte (more than 20 minutes)

Exit status: 0 image built; 1 failure (no image is written).
"""
import argparse
import os
import shlex
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from ssp_appsrc import build_lines                        # noqa: E402

FW = os.path.join(ROOT, 'ssp/fw')
APP = os.path.join(FW, 'apps/monitor.fs')
REGS = os.path.join(FW, 'ssp-regs.fs')
BUILD = os.path.join(FW, 'build')
KERNEL = os.path.join(BUILD, 'mecrisp-ssp.bin')
EMU = os.path.join(BUILD, 'ssp_emu')
EMU_SRC = os.path.join(ROOT, 'tools/ssp_emu.c')
DEFAULT_OUT = os.path.join(BUILD, 'mrz80-ssp.mrz')
DEFAULT_DEST = 'mister:/media/fat/games/MrZ80/mrz80-ssp.mrz'
ROM_LEN = 0x20000
DICT_OFF = 0x5000               # FlashDictionaryAnfang, ssp_top's DICT_BASE


def say(msg):
    print(msg, flush=True)


def fail(msg):
    say('FAIL: ' + msg)
    sys.exit(1)


def run_quiet(cmd, what, tail=25):
    """Run CMD, showing the tail of its output only on failure."""
    r = subprocess.run(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode:
        fail('%s\n%s' % (what, '\n'.join(r.stdout.splitlines()[-tail:])))


def compile_monitor():
    """The ROM contents after the monitor has been compiled into them."""
    t0 = time.time()
    run_quiet(['make', '-C', FW, 'ssp'], 'kernel build (make -C ssp/fw ssp)')
    if not os.path.exists(EMU) or os.path.getmtime(EMU) < os.path.getmtime(EMU_SRC):
        run_quiet([os.environ.get('CC', 'cc'), '-O2', '-o', EMU, EMU_SRC], 'compiling tools/ssp_emu.c')
    lines, nconst = build_lines(REGS, APP)
    lines = ['compiletoflash'] + lines
    with tempfile.TemporaryDirectory() as tmp:
        src, out = os.path.join(tmp, 'source'), os.path.join(tmp, 'rom.bin')
        open(src, 'wb').write(''.join(l + '\r' for l in lines).encode('latin1'))
        try:
            r = subprocess.run([EMU, KERNEL, src, out], stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, timeout=300)
        except subprocess.TimeoutExpired:
            fail('the emulator did not finish')
        log = [l for l in r.stdout.decode('latin1').replace('\r', '').split('\n') if l.strip()]
        # the first line is the kernel's banner; then every line typed is
        # echoed and must end in the prompt
        bad = [l for l in log[1:] if not l.endswith(' ok.')]
        if r.returncode:
            fail('%s\n  while compiling: %s' % (r.stderr.decode().strip(), log[-1] if log else ''))
        if bad:
            fail('%d line(s) did not compile cleanly:\n  %s' % (len(bad), '\n  '.join(bad[:10])))
        if len(log) - 1 != len(lines):
            fail('%d lines were typed but %d were answered; the last answer:\n  %s'
                 % (len(lines), len(log) - 1, log[-1] if log else ''))
        rom = open(out, 'rb').read()
    kernel = open(KERNEL, 'rb').read().ljust(DICT_OFF, b'\0')
    if len(rom) != ROM_LEN or rom[:DICT_OFF] != kernel[:DICT_OFF]:
        fail('the kernel is not intact in the image')
    used = len(rom.rstrip(b'\0')) - DICT_OFF
    if used <= 0:
        fail('the dictionary is empty')
    say('monitor: %d lines compiled, %d of %d bytes of dictionary used (%.0f s)'
        % (len(lines), used, ROM_LEN - DICT_OFF, time.time() - t0))
    return rom


def write_sim_files(rom):
    """The same image in the forms the simulator lanes load."""
    app = os.path.join(BUILD, 'mecrisp-ssp-app')
    dic = os.path.join(BUILD, 'dict')
    open(app + '.bin', 'wb').write(rom)
    open(dic + '.bin', 'wb').write(rom[DICT_OFF:])
    tool = [sys.executable, os.path.join(ROOT, 'tools/bin2hex.py')]
    run_quiet(tool + [app + '.bin', app + '.hex', hex(ROM_LEN)], 'bin2hex')
    run_quiet(tool + [dic + '.bin', dic + '.hex', hex(ROM_LEN - DICT_OFF), hex(DICT_OFF)], 'bin2hex')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0],
                                 epilog='see the module docstring (head of this file) for details')
    ap.add_argument('-o', '--output', default=DEFAULT_OUT, metavar='FILE',
                    help='image file to write (default %s)' % os.path.relpath(DEFAULT_OUT, ROOT))
    ap.add_argument('--check', action='store_true', help='only see whether the source compiles')
    ap.add_argument('--install', action='store_true',
                    help='scp the image to the MiSTer after building')
    ap.add_argument('--dest', default=DEFAULT_DEST, metavar='HOST:PATH',
                    help='scp target for --install (default %s)' % DEFAULT_DEST)
    a = ap.parse_args()

    rom = compile_monitor()
    if a.check:
        return 0
    write_sim_files(rom)
    out = os.path.abspath(a.output)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, 'wb').write(rom)
    say('image: %s (%d bytes)' % (out, len(rom)))

    if a.install:
        say('[install] scp -> %s' % a.dest)
        r = subprocess.run(['scp', out, a.dest])
        if r.returncode:
            say('FAIL: scp (%s)' % ' '.join(shlex.quote(x) for x in ['scp', out, a.dest]))
            return 1
    else:
        say('load it with the OSD "SSP Monitor ROM" item, or: %s --install' % os.path.relpath(__file__, ROOT))
    return 0


if __name__ == '__main__':
    sys.exit(main())
