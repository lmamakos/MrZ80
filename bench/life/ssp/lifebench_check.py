#!/usr/bin/env python3
"""Emulator regression for the SSP Life benchmark.

Usage:  bench/life/ssp/lifebench_check.py            (rebuilds what is stale)

Runs the four cases in the p1a Verilator model (real ssp_top + Z80 BFM) on
the dictionary built from the current sources: escape -> F (FORTH REPL) ->
the bench words, paced line-at-a-time (+LINEWAIT=1).  The console is rebuilt
from the harness's own tx trace ("[tb-tx @n] byte hh", +DBG), so it is
interleaving-proof.

After each Dazzler case the 512 window bytes are read back from Z80 memory
and compared with the reference in ../lifecommon.py.  The lane has no panel
device, so for the panel cases the board in SSP memory is compared, and the
$A2/$A6 writes are only seen in the harness io trace.  The timing lines are
model-true (1 MHz SSP_TICK_US).

The dictionary is rebuilt (sim/ssp/dictbuild.sh, ~12 min) when a source is
newer than ssp/fw/build/mecrisp-ssp-app.hex, like sim/ssp/p1a_smoke.sh.
"""
import os
import re
import subprocess
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(_HERE)))  # -> repo
MODEL = os.path.join(ROOT, 'sim/ssp/obj_p1a/ssp_p1a')
APP = os.path.join(ROOT, 'ssp/fw/build/mecrisp-ssp-app.hex')
WORK = '/tmp/opencode/lifebench-ssp'
os.makedirs(WORK, exist_ok=True)
sys.path.insert(0, os.path.dirname(_HERE))
import lifecommon as lc      # noqa: E402

# sources the dictionary bytes depend on (p1a_smoke.sh's set + the bench)
SRCS = ['ssp/fw/apps/monitor.fs', 'bench/life/ssp/lifebench.fs',
        'forth/disasm/z80dis.fth', 'ssp/fw/terminal.s',
        'ssp/fw/mecrisp/multitask.fs']

LINETO = 500000000         # per-line release valve.  Bounds the one-time
                           # F->REPL stall (the REPL blocks in `query` and
                           # prints no "ok." until it reads its first line, so
                           # the harness holds the first bench line for LINETO
                           # cycles).  500M is far above the slowest suite line
                           # (LBN=1: ~15 single generations), so suites can
                           # never be cut off early.
MAXCYCLES = 6000000000     # whole session
QUIET = 150000

fails = []


def check(name, got, want):
    ok = got == want
    print('%-58s %s' % (name, 'ok' if ok
                        else 'FAIL got=%r want=%r' % (got, want)))
    if not ok:
        fails.append(name)


# --- build what is stale ------------------------------------------------------
def build():
    if not os.access(MODEL, os.X_OK):
        print('(building the p1a model: make -C sim p1a)')
        subprocess.run(['make', '-C', os.path.join(ROOT, 'sim'), 'p1a'],
                       check=True, stdout=subprocess.DEVNULL)
    need = (not os.path.exists(APP)) or any(
        os.path.exists(s) and os.path.getmtime(os.path.join(ROOT, s))
        > os.path.getmtime(APP) for s in SRCS)
    if need:
        print('(building the monitor dictionary: sim/ssp/dictbuild.sh, ~12 min)')
        log = os.path.join(WORK, 'dictbuild.log')
        with open(log, 'w') as f:
            rc = subprocess.run([os.path.join(ROOT, 'sim/ssp/dictbuild.sh')],
                                cwd=ROOT, stdout=f,
                                stderr=subprocess.STDOUT).returncode
        if rc:
            print('FAIL: dictionary build; tail of log:')
            print('\n'.join(open(log, errors='replace').read()
                            .splitlines()[-15:]))
            sys.exit(1)


# --- the session ---------------------------------------------------------------
# (typed line, case it times, case whose result it dumps)
SESSION = [
    ('LB-DZSOUP', 'DZ SOUP'), ('LB-WDUMP', 'DZ SOUP'),
    ('LB-DZRP', 'DZ RPENT'), ('LB-WDUMP', 'DZ RPENT'),
    ('LB-FPSOUP', 'FP SOUP'), ('LB-PDUMP', 'FP SOUP'),
    ('LB-FPRP', 'FP RPENT'), ('LB-PDUMP', 'FP RPENT'),
    ('DEPTH .', None),
]


def run_session():
    lines = [line for line, _ in SESSION]
    stdin = b'\x1d' + b'F\r' + ''.join(l + '\r' for l in lines).encode()
    log = os.path.join(WORK, 'session.console.log')
    info = os.path.join(WORK, 'session.info.log')
    with open(log, 'wb') as out, open(info, 'wb') as err:
        rc = subprocess.run(
            [MODEL, '+ROM=' + APP, '+MAXCYCLES=%d' % MAXCYCLES,
             '+IDLE=3000000', '+ECHO=0', '+PAUSE=600000', '+DBG',
             '+OM=1', '+LINEWAIT=1', '+QUIET=%d' % QUIET, '+LINETO=%d' % LINETO],
            cwd=ROOT, input=stdin, stdout=out, stderr=err,
            timeout=7200).returncode
    if rc != 0:
        print('FAIL: harness exit %d' % rc)
        print(open(info, errors='replace').read()[-400:])
        sys.exit(1)
    events = subprocess.run(['grep', '-aoE', r'\[(p1a|tb-tx)[^]]*\].*', log],
                            stdout=subprocess.PIPE).stdout.decode('latin1')
    raw = ''.join(chr(int(h, 16)) for h in
                  re.findall(r'^\[tb-tx @\d+\] byte ([0-9a-f]+) ',
                             events, re.M))
    norm = re.sub(r'\x1b\[[0-9;]*m', '', raw).replace('\r', '\n')
    open(os.path.join(WORK, 'session.norm.log'), 'w').write(norm)
    return norm, events, open(info, errors='replace').read()


def main():
    build()
    con, events, info = run_session()
    at = 0
    for line, name in SESSION:
        j = con.find(line, at)
        if j < 0:
            sys.exit('console missing %r' % line)
        at = j + len(line)
        body = con[at:con.find('ok.', at)]
        if name is None:
            check('data stack clean', re.findall(r'\d+', body), ['0'])
        elif line == 'LB-WDUMP':
            check(name + ': window == reference',
                  [int(v) for v in re.findall(r'\d+', body)],
                  lc.window(lc.run(name)))
        elif line == 'LB-PDUMP':
            rows = lc.row_bytes(lc.run(name), lc.FP_W, lc.FP_H)
            check(name + ': board == reference',
                  [int(v) for v in re.findall(r'\d+', body)],
                  [int.from_bytes(bytes(r), 'little') for r in rows])
        else:
            m = re.search(name + r': (\d+) us total, ([\d.]+) ms/gen', body)
            if not m:
                sys.exit('no timing line for %s: %r' % (name, body[-300:]))
            print('  %s' % m.group(0))
            check(name + ': us/gen == total/10',
                  int(round(float(m.group(2)) * 1000)),
                  int(m.group(1)) // lc.GENS)

    check('panel LED writes tapped ($A2/$A6 io)',
          bool(re.search(r'io_wr=\d+\((a2|a6),', info)), True)
    check('no unknown words in the session', con.count('not found'), 0)
    check('no stack errors',
          len(re.findall(r'stack (?:under|over)flow', con, re.I)), 0)
    check('no engine errors', events.count('p1a-ERR'), 0)

    print()
    if fails:
        sys.exit('FAILED: ' + ' | '.join(fails))
    print('ALL TESTS PASS')


if __name__ == '__main__':
    main()
