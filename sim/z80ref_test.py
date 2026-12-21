#!/usr/bin/env python3
"""z80ref_test.py - T80 instructions checked against a reference Z-80.

Each payload sets up known registers and memory, executes one instruction per
case, and stores the result in a 16-byte record at 8000h + 16 * case; the
records of T80 and of the reference must be identical.  The payloads:

- DD/FD CB d op: every prefix (DD, FD), displacement (0, 1) and op byte
  00h-FFh, in four payloads of 256 (rotates/shifts, BIT, RES, SET).  Records
  AF, BC, DE, HL, IX, IY and both memory bytes.  Covers the undocumented
  register forms (op & 7 /= 6), which copy the result into a register as well
  as writing it back to memory.
- LD A,I and LD A,R after LD I,A / LD R,A, with interrupts disabled and
  enabled (P/V = IFF2) and a range of values and incoming flags.  Records AF.

The T80 runs under GHDL (sim/tb_z80ref.vhd, analysed by sim/run_z80ref.sh); the
reference is the `z80` Python package (pip install --user z80), the same
emulator tools/z80sim.py uses.  Exits 1 on any difference or hang.

Usage: sim/z80ref_test.py WORKDIR     (WORKDIR holds the analysed tb_z80ref)
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NAMES = ['F', 'A', 'C', 'B', 'E', 'D', 'L', 'H',
         'IXl', 'IXh', 'IYl', 'IYh', '(IX+d)', '(IY+d)', '-', 'case']


def payload(base):
    """Z-80 source for the 256 cases with op bytes base..base+3Fh."""
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tdi', '\tld sp,0C000h']
    i = 0
    for pfx in (0xDD, 0xFD):
        for d in (0, 1):
            for op in range(base, base + 0x40):
                r = 0x8000 + 16 * i
                mem = (0x85 + 7 * op + 3 * d) & 0xFF
                f = 0xFF if op & 1 else 0x00
                out += ['\t' + l for l in (
                    'ld ix,9000h', 'ld iy,9100h',
                    'ld a,%03Xh' % mem,
                    'ld (%04Xh),a' % (0x9000 + d), 'ld (%04Xh),a' % (0x9100 + d),
                    'ld hl,0A0%02Xh' % f, 'push hl', 'pop af',
                    'ld bc,0BBCCh', 'ld de,0DDEEh', 'ld hl,4411h',
                    'DB 0%02Xh,0CBh,%d,0%02Xh' % (pfx, d, op),
                    'ld sp,%04Xh' % (r + 12),
                    'push iy', 'push ix', 'push hl', 'push de', 'push bc', 'push af',
                    'ld sp,0C000h',
                    'ld a,(%04Xh)' % (0x9000 + d), 'ld (%04Xh),a' % (r + 12),
                    'ld a,(%04Xh)' % (0x9100 + d), 'ld (%04Xh),a' % (r + 13),
                    'ld a,%d' % (i & 0xFF), 'ld (%04Xh),a' % (r + 15))]
                i += 1
    out += ['\thalt', '\tEND']
    return '\n'.join(out) + '\n'


def payload_ldair():
    """Z-80 source for LD A,I and LD A,R: 2 x 6 x 2 x 2 = 48 cases."""
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tld sp,0C000h']
    i = 0
    for ei in (0, 1):
        for a in (0x00, 0x01, 0x7F, 0x80, 0xAA, 0xFF):
            for f in (0x00, 0xFF):
                for op in (0x57, 0x5F):
                    r = 0x8000 + 16 * i
                    out += ['\t' + l for l in (
                        'ei' if ei else 'di',
                        'ld hl,0%02X%02Xh' % (a, f), 'push hl', 'pop af',
                        'ld i,a' if op == 0x57 else 'ld r,a',
                        'DB 0EDh,0%02Xh' % op,
                        'push af', 'pop hl', 'ld (%04Xh),hl' % r,
                        'ld a,%d' % i, 'ld (%04Xh),a' % (r + 15))]
                    i += 1
    out += ['\tdi', '\thalt', '\tEND']
    return '\n'.join(out) + '\n'


def ldair_name(i):
    return '%s %s A=%02X F=%02X' % ('EI' if i >= 24 else 'DI',
                                    'LD A,R' if i & 1 else 'LD A,I',
                                    (0x00, 0x01, 0x7F, 0x80, 0xAA, 0xFF)[(i >> 2) % 6],
                                    0xFF if i & 2 else 0x00)


def assemble(work, name, src):
    asm = os.path.join(work, name + '.asm')
    open(asm, 'w').write(src)
    tools = os.path.join(ROOT, 'tools')
    run = lambda *a: subprocess.run(a, cwd=work, check=True, stdout=subprocess.DEVNULL)
    run(os.path.join(tools, 'um80.sh'), name + '.asm', '-o', name + '.rel', '-l', name + '.prn')
    run(os.path.join(tools, 'ul80.sh'), '-p', '0', '-x', '-o', name + '.hex', name + '.rel')
    run('objcopy', '-I', 'ihex', '-O', 'binary', name + '.hex', name + '.bin')
    return os.path.join(work, name + '.bin')


def reference(binfile):
    import z80
    code = open(binfile, 'rb').read()
    m = z80.Z80Machine()
    m.set_memory_block(0, code)
    halt = len(code) - 1                    # the payload ends with HALT
    for _ in range(1000):
        m.run()
        if m.pc in (halt, halt + 1):        # the emulator may step past it
            break
    else:
        sys.exit('reference emulator did not reach HALT')
    return bytes(m.memory[0x8000:0x9000])


def t80(work, binfile):
    dump = binfile[:-4] + '.t80'
    r = subprocess.run(['ghdl', '-r', '--std=08', '--workdir=' + work, 'tb_z80ref',
                        '--ieee-asserts=disable', '-gBIN=' + binfile, '-gOUTF=' + dump],
                       capture_output=True, text=True)
    note = [l.split('): ', 1)[-1] for l in r.stdout.splitlines() if 'report note' in l]
    return open(dump, 'rb').read(), ' '.join(note)


def check(work, name, src, cases, label, what):
    """Run one payload on both CPUs; print and return the number of differences."""
    b = assemble(work, name, src)
    ref = reference(b)
    got, note = t80(work, b)
    diffs = 0
    for i in range(cases):
        a, g = ref[16 * i:16 * i + 16], got[16 * i:16 * i + 16]
        if a != g:
            diffs += 1
            if diffs <= 8:
                print('  %s: ' % label(i) +
                      ', '.join('%s ref %02X t80 %02X' % (NAMES[k], a[k], g[k])
                                for k in range(16) if a[k] != g[k]))
    print('%s: %s; %s' % (what, 'all %d cases match' % cases if diffs == 0
                          else '%d of %d cases DIFFER' % (diffs, cases), note))
    return diffs


def main():
    work = sys.argv[1]
    bad = 0
    for base, what in ((0x00, 'rotate/shift'), (0x40, 'BIT'), (0x80, 'RES'), (0xC0, 'SET')):
        label = lambda i, base=base: '%02X CB %d %02X' % (
            0xDD if i < 128 else 0xFD, (i >> 6) & 1, base + (i & 0x3F))
        bad += check(work, 'ddcb%02x' % base, payload(base), 256, label,
                     'DD/FD CB ops %02X-%02X (%s)' % (base, base + 0x3F, what))
    bad += check(work, 'ldair', payload_ldair(), 48, ldair_name, 'LD A,I / LD A,R')
    print('z80ref: PASS' if bad == 0 else 'z80ref: FAIL')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
