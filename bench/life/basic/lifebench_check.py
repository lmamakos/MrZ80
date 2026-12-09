#!/usr/bin/env python3
"""Emulator regression for the BASIC Life benchmark.

Usage:  bench/life/basic/lifebench_check.py

Runs lifebench.bas twice on the CP/M model in ../cpmsim.py: typed into the
MBASIC interpreter, and compiled with BASCOM.  After each of the four cases
it checks the Dazzler window or the LED framebuffer against the reference in
../lifecommon.py.  The timing lines it prints are real 10 MHz figures.

The Microsoft tools are not part of this repository.  Defaults, from a
RomWBW source tree (override with the environment variables):
  MBASIC   ~/RomWBW/Source/RomDsk/ROM_896KB/MBASIC.COM
  BASCOMP  ~/RomWBW/Source/Images/d_bascomp/u0  (BASCOM, L80, OBSLIB)
  CPMEMU   ~/cpmemu/src/cpmemu   (runs the compiler and linker on the host)
The compiled run is skipped, and says so, if the last two are missing.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(_HERE))
import cpmsim                # noqa: E402
import lifecommon as lc      # noqa: E402
import mkdata                # noqa: E402

MBASIC = os.environ.get('MBASIC') or os.path.expanduser(
    '~/RomWBW/Source/RomDsk/ROM_896KB/MBASIC.COM')
BASCOMP = os.environ.get('BASCOMP') or os.path.expanduser(
    '~/RomWBW/Source/Images/d_bascomp/u0')
CPMEMU = os.environ.get('CPMEMU') or os.path.expanduser('~/cpmemu/src/cpmemu')
WINDOW = 0xC000
fails = []


def check(name, ok):
    print('%-50s %s' % (name, 'ok' if ok else 'FAIL'))
    if not ok:
        fails.append(name)


def cases(label, c):
    """Check the four cases as the running program prints their timings."""
    for name, (w, h, _) in lc.CASES.items():
        out = c.run('ms/gen', limit=10**11) + c.run('\n', limit=10**8)
        m = re.search(name + r': *(\d+) *ms total, *([\d.]+) *ms/gen', out)
        if not m:
            sys.exit('no timing line for %s: %r' % (name, out[-300:]))
        print('  %s' % m.group(0))
        want = lc.run(name)
        if w == lc.DZ_W:
            check('%s %s: window == reference' % (label, name),
                  c.peek(WINDOW, lc.DZ_BYTES) == lc.window(want))
            check('%s %s: Dazzler format/base' % (label, name),
                  (c.periph.dz_mode, c.periph.dz_base) == (lc.DZ_FORMAT, WINDOW))
        else:
            check('%s %s: LEDs == reference' % (label, name),
                  c.periph.fp_fb == lc.leds(want))
    c.run('DONE', limit=10**9)
    check(label + ': Dazzler off at the end', c.periph.dz_en == 0)


def compile_program(work):
    """BASCOM + L80 under cpmemu; returns the path of the .COM."""
    for tool in ('BASCOM.COM', 'L80.COM', 'OBSLIB.REL', 'BASLIB.REL'):
        shutil.copy(os.path.join(BASCOMP, tool),
                    os.path.join(work, tool.lower()))
    mkdata.write_cpm(os.path.join(work, 'life.bas'), compiled=True)
    for tool, tail in (('bascom', 'life,life=life/o'),
                       ('l80', 'life,life/n/e')):
        cfg = os.path.join(work, tool + '.cfg')
        with open(cfg, 'w') as f:       # binary: no end-of-line conversion
            f.write('program = %s/%s.com\ndefault_mode = binary\n'
                    'eol_convert = false\n' % (work, tool))
        out = subprocess.run([CPMEMU, cfg, tail], cwd=work, timeout=300,
                             capture_output=True).stdout.decode('latin1')
        if tool == 'bascom' and '00000 Fatal' not in out:
            sys.exit('BASCOM failed:\n' + out)
    return os.path.join(work, 'life.com')


with open(mkdata.SRC) as f:
    source = f.read()
check('DATA lines match lifecommon', source == mkdata.program())

print('MBASIC (interpreted)')
c = cpmsim.CPM(MBASIC)
c.run('Ok')
c.type(source)
c.run()
c.type('RUN\n')
cases('mbasic', c)

if os.path.isdir(BASCOMP) and os.access(CPMEMU, os.X_OK):
    print('BASCOM (compiled)')
    with tempfile.TemporaryDirectory() as work:
        cases('bascom', cpmsim.CPM(compile_program(work)))
else:
    print('BASCOM run SKIPPED: set BASCOMP and CPMEMU')

print()
if fails:
    sys.exit('FAILED: ' + ' | '.join(fails))
print('ALL TESTS PASS')
