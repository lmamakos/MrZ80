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
- The block instructions (LDI ... OTDR) from several register, flag and data
  states, and LDIR/LDDR/INIR/INDR interrupted after one pass the way z80test's
  "->NOP'" tests do it: the first pass overwrites the instruction's second
  byte with 00, so the repeat lands on ED 00.  Records AF, BC, DE, HL and the
  16 data bytes.  I/O reads return the RAM byte at the port address on both
  CPUs; writes go nowhere.  The reference does not model the flags of an
  interrupted repeat: flags 5/3 there are checked against the rule instead
  (bits 13/11 of the instruction's address), and the H/P adjustment of
  INIR/INDR is not checked (see block_fix).
- DD/FD before INC/DEC of BC, DE, HL and SP: the prefix redirects only HL
  (to IX/IY).  Records AF, BC, DE, HL, IX, IY and SP.
- IM: every ED IM opcode, and ED 77 (a NOP), from IM 1.  tb_z80ref returns
  T80's interrupt mode on a read of 7FFFh; the expected modes are the Z-80's.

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


BLOCK = [('LDI', 0xA0), ('LDD', 0xA8), ('LDIR', 0xB0), ('LDDR', 0xB8),
         ('CPI', 0xA1), ('CPD', 0xA9), ('CPIR', 0xB1), ('CPDR', 0xB9),
         ('INI', 0xA2), ('IND', 0xAA), ('INIR', 0xB2), ('INDR', 0xBA),
         ('OUTI', 0xA3), ('OUTD', 0xAB), ('OTIR', 0xB3), ('OTDR', 0xBB)]
NOPX = [('LDIR->NOP\'', 0xB0), ('LDDR->NOP\'', 0xB8),
        ('INIR->NOP\'', 0xB2), ('INDR->NOP\'', 0xBA)]


def block_cases():
    """(label, op, nop_variant, A, F, B, C, data) for the block payload."""
    import random
    rnd = random.Random(80)
    out = []
    for name, op in BLOCK + NOPX:
        nop = name.endswith("'")
        for k in range(12):
            a, f = rnd.randrange(256), (0x00, 0xFF, rnd.randrange(256))[k % 3]
            b = (1, 2, 0x80, 0x10, 0x0F, rnd.randrange(256))[k % 6] if op & 2 else (0, 0, 1)[k % 3]
            c = rnd.randrange(256)
            if not op & 2:
                c = (1, 3, 0x40)[k % 3] if not nop else 3
            data = [rnd.randrange(256) for _ in range(16)]
            if op in (0xB1, 0xB9) and k % 2:
                data[4 + (k % 3)] = a              # let CPIR/CPDR find A
            if nop and op & 2:
                b, c = 0xC0, 0x0F                  # port C00Fh, in the data area,
                data[15] = 0                       # reads 00: the first pass stores it
            out.append(('%s #%d' % (name, k), op, nop, a, f, b, c, data))
    return out


def payload_block():
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tdi']
    for i, (name, op, nop, a, f, b, c, data) in enumerate(block_cases()):
        r = 0x8000 + 32 * i
        out += ['\tld sp,0F000h']
        for j, v in enumerate(data):
            out += ['\tld a,0%02Xh' % v, '\tld (0%04Xh),a' % (0xC000 + j)]
        hl = 0xC006
        de = 0xC00A
        if nop and op in (0xB0, 0xB8):
            de = 'X%d+1' % i                       # first pass writes 00 over the B0/B8
            out += ['\txor a', '\tld (0%04Xh),a' % hl]
        if nop and op in (0xB2, 0xBA):
            hl = 'X%d+1' % i                       # INIR/INDR store the port byte (00) there
        out += ['\t' + l for l in (
            'ld hl,0%02X%02Xh' % (a, f), 'push hl', 'pop af',
            'ld bc,0%02X%02Xh' % (b, c),
            'ld de,%s' % (de if isinstance(de, str) else '0%04Xh' % de),
            'ld hl,%s' % (hl if isinstance(hl, str) else '0%04Xh' % hl))]
        out += ['X%d:\tDB 0EDh,0%02Xh' % (i, op)]
        out += ['\t' + l for l in (
            'ld sp,0%04Xh' % (r + 8), 'push hl', 'push de', 'push bc', 'push af',
            'ld sp,0F000h', 'ld hl,0C000h', 'ld de,0%04Xh' % (r + 8), 'ld bc,16', 'ldir',
            'ld hl,X%d' % i, 'ld (0%04Xh),hl' % (r + 24),
            'ld a,%d' % (i & 0xFF), 'ld (0%04Xh),a' % (r + 31))]
    out += ['\thalt', '\tEND']
    return '\n'.join(out) + '\n'


def block_fix(i, ref, got):
    """Interrupted repeats: what the reference does not model.

    When LDIR/LDDR/INIR/INDR repeat, flags 5 and 3 are bits 13 and 11 of the
    instruction's own address (stored at record offset 24); the reference
    emulator keeps the values of a single pass, so they are checked against
    that rule instead.  INIR/INDR also adjust H and P on a repeat; no
    reference checks that, so those two bits are left out.
    """
    name, op, nop = block_cases()[i][:3]
    if not nop:
        return ref, got
    addr = got[24] | got[25] << 8
    xy = (addr >> 13 & 1) << 5 | (addr >> 11 & 1) << 3
    skip = 0x14 if op & 2 else 0x00                 # H, P of INIR/INDR
    ref, got = bytearray(ref), bytearray(got)
    ref[0] = (ref[0] & ~(0x28 | skip) & 0xFF) | xy
    got[0] &= ~skip & 0xFF
    return bytes(ref), bytes(got)


def payload_xyinc():
    """DD/FD + INC/DEC rr: 2 prefixes x 8 ops x 2 states = 32 cases."""
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tdi']
    i = 0
    for pfx in (0xDD, 0xFD):
        for op in (0x03, 0x0B, 0x13, 0x1B, 0x23, 0x2B, 0x33, 0x3B):
            for bc, de, hl in ((0x12FF, 0x34FF, 0x56FF), (0xA000, 0x0000, 0xFFFF)):
                r = 0x8000 + 16 * i
                out += ['\t' + l for l in (
                    'ld sp,0F000h', 'ld hl,0A5C3h', 'push hl', 'pop af', 'ld bc,0%04Xh' % bc, 'ld de,0%04Xh' % de, 'ld hl,0%04Xh' % hl,
                    'ld ix,0DD88h', 'ld iy,0FD77h', 'ld sp,0C0FFh',
                    'DB 0%02Xh,0%02Xh' % (pfx, op),
                    'ld (0%04Xh),sp' % (r + 12), 'ld sp,0%04Xh' % (r + 12),
                    'push iy', 'push ix', 'push hl', 'push de', 'push bc', 'push af',
                    'ld a,%d' % i, 'ld (0%04Xh),a' % (r + 15))]
                i += 1
    out += ['\thalt', '\tEND']
    return '\n'.join(out) + '\n'


def xyinc_name(i):
    return '%02X %02X (state %d)' % ((0xDD, 0xFD)[i // 16],
                                     (0x03, 0x0B, 0x13, 0x1B, 0x23, 0x2B, 0x33, 0x3B)[(i // 2) % 8], i % 2)


IMOPS = [0x46, 0x4E, 0x56, 0x5E, 0x66, 0x6E, 0x76, 0x7E, 0x77]
IMWANT = {0x46: 0, 0x4E: 0, 0x66: 0, 0x6E: 0, 0x56: 1, 0x76: 1, 0x5E: 2, 0x7E: 2, 0x77: 1}


def payload_im():
    out = ['\t.Z80', '\tASEG', '\tORG 0', '\tdi', '\tld sp,0F000h']
    for i, op in enumerate(IMOPS):
        out += ['\tim 1', '\tDB 0EDh,0%02Xh' % op, '\tld a,(7FFFh)', '\tld (0%04Xh),a' % (0x8000 + i)]
    out += ['\thalt', '\tEND']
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
    m.set_input_callback(lambda port: m.memory[port & 0xFFFF])
    m.set_output_callback(lambda port, value: None)
    halt = len(code) - 1                    # the payload ends with HALT
    for _ in range(100000):
        m.run()
        if m.pc in (halt, halt + 1):        # the emulator may step past it
            break
    else:
        sys.exit('reference emulator did not reach HALT')
    return bytes(m.memory[0x8000:0xC000])


def t80(work, binfile, maxclk=4000000):
    dump = binfile[:-4] + '.t80'
    r = subprocess.run(['ghdl', '-r', '--std=08', '--workdir=' + work, 'tb_z80ref',
                        '--ieee-asserts=disable', '-gBIN=' + binfile, '-gOUTF=' + dump, '-gMAXCLK=%d' % maxclk],
                       capture_output=True, text=True)
    note = [l.split('): ', 1)[-1] for l in r.stdout.splitlines() if 'report note' in l]
    return open(dump, 'rb').read(), ' '.join(note)


def check(work, name, src, cases, label, what, size=16, names=None, fix=None):
    """Run one payload on both CPUs; print and return the number of differences."""
    names = names or NAMES
    assert 0x8000 + size * cases <= 0xC000, 'records overflow the dumped area'
    b = assemble(work, name, src)
    ref = reference(b)
    got, note = t80(work, b)
    diffs = 0
    for i in range(cases):
        a, g = ref[size * i:size * i + size], got[size * i:size * i + size]
        if fix:
            a, g = fix(i, a, g)
        if a != g:
            diffs += 1
            if diffs <= 8:
                print('  %s: ' % label(i) +
                      ', '.join('%s ref %02X t80 %02X' % (names[k], a[k], g[k])
                                for k in range(size) if a[k] != g[k]))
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
    bad += check(work, 'xyinc', payload_xyinc(), 32, xyinc_name, 'DD/FD + INC/DEC rr',
                 names=NAMES[:12] + ['SPl', 'SPh', '-', 'case'])
    bc = block_cases()
    bnames = (['F', 'A', 'C', 'B', 'E', 'D', 'L', 'H'] + ['m%X' % k for k in range(16)] +
              ['addr-l', 'addr-h'] + ['-'] * 5 + ['case'])
    bad += check(work, 'block', payload_block(), len(bc), lambda i: bc[i][0],
                 'block instructions', size=32, names=bnames, fix=block_fix)
    b = assemble(work, 'im', payload_im())
    got, note = t80(work, b)
    wrong = ['ED %02X: IM %d, want %d' % (op, got[i], IMWANT[op])
             for i, op in enumerate(IMOPS) if got[i] != IMWANT[op]]
    for w in wrong:
        print('  ' + w)
    print('IM opcodes: %s; %s' % ('all %d set the right mode' % len(IMOPS) if not wrong
                                  else '%d WRONG' % len(wrong), note))
    bad += len(wrong)
    print('z80ref: PASS' if bad == 0 else 'z80ref: FAIL')
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
