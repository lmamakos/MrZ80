#!/usr/bin/env python3
"""Run the block-system test in both Forths and compare.

Builds a disk image with tools/forthdisk.py, then runs scenario.fth:
  - in CamelFORTH under tools/z80sim.py (the stock bootable kernel and
    forth/blocks/forth.blk; the image is the 90h block device, a blank
    file the SD card on 88h);
  - in Mecrisp-Quintus under tools/qforth.py (the shared source through
    mecrisp-port.fs, the same image preloaded into guest RAM).
The two transcripts must agree line for line, and forthdisk.py must read
back what the Z-80 wrote to the SD card file.  Then CamelFORTH writes to
sectors that fail, which must be reported, and has its image replaced by
one without a Forth partition, which it must not change.
Needs: pip install --user z80; make -C forth/blocks; make -C ssp/fw qemu.
Exit status 1 on any difference.  -v prints both transcripts.
"""
import os
import re
import struct
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../../..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import forthdisk                                  # noqa: E402
from z80sim import BlockDev, Z80Forth, build_kernel          # noqa: E402
from qforth import QForth                          # noqa: E402

D1_SECTORS = 61440           # sizes match mecrisp-port.fs
D2_SECTORS = 40960
D1_GUEST = 0x80A00000
NEST = [('( block 0 of slice 2 )', '1 T-MARK !  1 LOAD  2 T-MARK !'),
        ('( block 1 of slice 2 )', '3 T-MARK !  T-NO-SUCH-WORD  4 T-MARK !')]
VERBOSE = '-v' in sys.argv


def make_image(path):
    with open(path, 'wb') as f:
        f.truncate(D1_SECTORS * 512)
    d = forthdisk.Disk(path, write=True)
    forthdisk.newmbr(d)
    forthdisk.mkpart(d, 3)
    forthdisk.format_part(d)
    forthdisk.set_entry(d, 1, label='TEXT', gen=1)
    text = open(os.path.join(HERE, 'text.fth'), 'rb').read()
    forthdisk.put(d, 1, 0, forthdisk.text_image(text))
    blocks = b''.join(''.join(l.ljust(64) for l in b).ljust(1024).encode() for b in NEST)
    forthdisk.put(d, 2, 0, blocks)
    d.close()


def scenario():
    for l in open(os.path.join(HERE, 'scenario.fth')):
        l = l.rstrip('\n')
        if l.strip() and not l.startswith('\\'):
            yield l


def source(path, seen=None):
    """A Forth file with its `\\ @include` lines expanded, comments dropped."""
    for l in open(path).read().split('\n'):
        m = re.match(r'\\ @include\s+(\S+)', l)
        if m:
            yield from source(os.path.join(os.path.dirname(path), m.group(1)))
        elif l.strip() and not l.lstrip().startswith('\\'):
            yield l


def normal(text, line):
    """A transcript entry: the output only, case and spacing folded, and
    each Forth's unknown-word message (Camel `x?`, Mecrisp `x not found.`)
    written one way."""
    fold = lambda t: ' '.join(t.replace('\r', ' ').upper().split())
    text, line = fold(text), fold(line)
    if text.startswith(line):
        text = text[len(line):].strip()
    text = re.sub(r'(\S+) NOT FOUND\.', r'\1?', text)
    return re.sub(r'\s*\bOK\.?$', '', text)


def run_camel(img, sd):
    f = Z80Forth(build_kernel(), blk=os.path.join(ROOT, 'forth/blocks/forth.blk'),
                 img=img, sd=sd)
    for cmd in ('INIT',):
        _, ok = f.send(cmd, limit=20000)
        if not ok:
            sys.exit('camel: no prompt after %r' % cmd)
    out = []
    for l in scenario():
        text, ok = f.send(l)
        if not ok:
            sys.exit('camel: no prompt after %r\n%s' % (l, text[-300:]))
        out.append(normal(text, l))
    return out


def run_mecrisp(img):
    q = QForth(loads=[(img, D1_GUEST)], mem=64)
    lines = ['compiletoflash'] + list(source(os.path.join(HERE, 'mecrisp-port.fs')))
    lines += ['compiletoram', 'BLK-INIT']
    for l in lines:
        text, ok = q.line(l)
        if not ok:
            sys.exit('mecrisp: line failed: %s\n%s' % (l, text))
    out = []
    for l in scenario():
        text, _ = q.line(l, timeout=60)
        out.append(normal(text, l))
    q.close()
    return out


def check_sd(sd):
    """What the Z-80 left on the SD card file, read by forthdisk.py."""
    d = forthdisk.Disk(sd)
    start, size, n = forthdisk.mount(d)
    table = forthdisk.slice_table(d)
    bad = []
    if (start, size, n) != (2048, 2048 + 2 * 16384, 2):
        bad.append('partition %r' % ((start, size, n),))
    if table != [('', 0, 0), ('', 0, 0)]:          # REFORMAT cleared the table
        bad.append('slice table %r' % table)
    if forthdisk.get(d, 1, 1, 1) != b'A' * 1024:
        bad.append('slice 1 block 1')
    d.close()
    return bad


def check_wrfail(img, sd):
    """A write the device reports as failed after taking the data."""
    f = Z80Forth(build_kernel(), blk=os.path.join(ROOT, 'forth/blocks/forth.blk'),
                 img=img, sd=sd)
    for cmd in ('INIT', '2 MOUNT', '0 2 VOLUME'):
        f.send(cmd, limit=20000)
    bad = []

    def expect(line, want):
        text, ok = f.send(line)
        if not ok or normal(text, line) != want:
            bad.append('%s: %r' % (line, text))
    f.img.wrfail = f.sd.wrfail = {5000}
    for w in ('IMGSEC!', 'SDSEC!'):
        expect('5001 0 HERE %s .' % w, '0')
        expect('5000 0 HERE %s .' % w, '-1')
        expect('5001 0 HERE %s .' % w, '0')
    f.sd.wrfail = set(range(f.sd.sectors()))
    f.send('3 BUFFER DROP UPDATE')
    expect('FLUSH', 'BLOCK WRITE FAILED')
    f.sd.wrfail = set()
    expect('FLUSH', '')                  # the block is still there to write
    return bad


def check_swap(img, other):
    """Another image is mounted while a slice of the first is the current volume."""
    mbr = bytearray(512)
    mbr[446 + 4] = 0x2E
    mbr[446 + 8:446 + 16] = struct.pack('<II', 2048, 57344)
    mbr[510:] = b'\x55\xaa'
    with open(other, 'wb') as f:
        f.write(mbr + b'\xe5' * (D1_SECTORS * 512 - 512))
    before = open(other, 'rb').read()
    f = Z80Forth(build_kernel(), blk=os.path.join(ROOT, 'forth/blocks/forth.blk'), img=img)
    bad = []

    def expect(line, want):
        text, ok = f.send(line, limit=20000)
        if not ok or normal(text, line) != want:
            bad.append('%s: %r' % (line, text))
    expect('INIT', 'LOADING.. DONE')
    expect('1 1 VOLUME 5 BLOCK DROP', '')
    f.img = BlockDev(other)
    expect('1 MOUNT', 'NO FORTH PARTITION')
    for line in ('5 BUFFER 1024 BLANK UPDATE FLUSH', '5 BLOCK 1024 BLANK UPDATE FLUSH',
                 '0 1 VOLUME', '0 LOAD', '0 LOADT', '0 LISTT'):
        expect(line, 'NO SUCH VOLUME')
    expect('FLUSH 0 0 VOLUME 3 BLOCK DROP VOL.', 'SLICE 0 UNIT 0')
    if open(other, 'rb').read() != before:
        bad.append('the image without a Forth partition was written to')
    f.img = BlockDev(img)
    expect('1 MOUNT 2 1 VOLUME 0 BLOCK 9 TYPE', '( BLOCK 0')
    return bad


def main():
    tmp = tempfile.mkdtemp()
    img, sd = os.path.join(tmp, 'd1.img'), os.path.join(tmp, 'd2.img')
    make_image(img)
    with open(sd, 'wb') as f:
        f.truncate(D2_SECTORS * 512)
    camel = run_camel(img, sd)
    make_image(img)                     # Mecrisp starts from the same image
    mec = run_mecrisp(img)
    fails = 0
    for i, l in enumerate(scenario()):
        same = camel[i] == mec[i]
        if VERBOSE or not same:
            print('%s %s\n    camel:   %s\n    mecrisp: %s' % ('  ' if same else '!!', l, camel[i], mec[i]))
        fails += not same
    bad = check_sd(sd) + check_wrfail(img, sd)
    bad += check_swap(img, os.path.join(tmp, 'cpm.img'))
    for b in bad:
        print('!! disk: %s' % b)
    print('storage: %d lines, %d differ; SD card file %s' %
          (len(camel), fails, 'bad' if bad else 'ok'))
    sys.exit(1 if fails or bad else 0)


if __name__ == '__main__':
    main()
