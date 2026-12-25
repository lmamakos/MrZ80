#!/usr/bin/env python3
"""forthdisk.py -- the Forth partition on a disk image or SD card, from the host.

The layout is the one the Forth words in forth/storage/disk.fth use
(forth/storage/README.md, "Disk layout"): one MBR partition of type FPART;
its first 1 MB is a metadata area (header in sector 0, slice table from
sector 1), then 8 MB slices.  Block n of a slice is sectors 2n and 2n+1 of
it.  Only disks with an MBR are handled (RomWBW hd1k images and cards).

usage:
  forthdisk.py create IMG --slices N           new image: MBR + formatted partition
  forthdisk.py newmbr DISK                     empty MBR on a disk that has none
  forthdisk.py mkpart DISK --slices N [--grow] add the Forth partition (--grow:
                                               lengthen an image file to fit)
  forthdisk.py format DISK [--force]           header and empty slice table
  forthdisk.py list DISK                       partition, slices, labels
  forthdisk.py label DISK SLICE TEXT           set a slice's label (16 bytes)
  forthdisk.py gen DISK SLICE N                set a slice's generation number
  forthdisk.py put DISK SLICE BLOCK FILE [--text]
                                               write FILE from BLOCK on; --text
                                               ends it with a NUL (for LOADT)
                                               and checks line lengths
  forthdisk.py get DISK SLICE BLOCK COUNT OUT  read COUNT blocks to OUT
  forthdisk.py copy SRC DST                    copy the Forth partition's contents
                                               (DST gets a partition of the same
                                               size if it has none)

DISK is an image file or a block device (e.g. /dev/sdX for a card in a
reader).  SLICE may be "meta" for the metadata area.  Nothing outside the
Forth partition and its MBR entry is ever written.

As a library: Disk(path) and the functions below (tools/ on sys.path).
"""
import argparse
import os
import struct
import sys

FPART = 0x2F                # partition type of the Forth partition (RomWBW uses 0x2E)
SECTOR = 512
RESERVED = 2048             # sectors before the first slice (1 MB)
SLICE = 16384               # sectors per slice (8 MB)
BLOCK = 1024
MAGIC = b'MRZFORTH'
VERSION = 1
ENTRY = 32                  # bytes per slice-table entry
MAXLINE = 255               # longest text line the loader takes


class DiskError(Exception):
    pass


def crc16(data):
    """CRC-16/CCITT-FALSE, as CRC16 in disk.fth."""
    c = 0xFFFF
    for x in data:
        c ^= x << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x1021) if c & 0x8000 else c << 1
            c &= 0xFFFF
    return c


class Disk:
    """A disk image file or block device, read and written by sector."""

    def __init__(self, path, write=False):
        self.path = path
        self.f = open(path, 'r+b' if write else 'rb')

    def close(self):
        self.f.close()

    def sectors(self):
        self.f.seek(0, os.SEEK_END)
        return self.f.tell() // SECTOR

    def read(self, lba, count=1):
        self.f.seek(lba * SECTOR)
        return self.f.read(count * SECTOR).ljust(count * SECTOR, b'\0')

    def write(self, lba, data):
        assert len(data) % SECTOR == 0
        self.f.seek(lba * SECTOR)
        self.f.write(data)

    def grow(self, sectors):
        if self.sectors() < sectors:
            self.f.truncate(sectors * SECTOR)


# ---- the MBR ------------------------------------------------------------------
def entries(mbr):
    """[(type, start, size)] for the four partition table slots."""
    out = []
    for i in range(4):
        e = mbr[446 + 16 * i:462 + 16 * i]
        out.append((e[4], struct.unpack('<I', e[8:12])[0], struct.unpack('<I', e[12:16])[0]))
    return out


def has_mbr(mbr):
    return mbr[510:512] == b'\x55\xaa'


def find_part(disk):
    """(start, size) of the Forth partition; DiskError if there is none."""
    mbr = disk.read(0)
    if not has_mbr(mbr):
        raise DiskError('no MBR')
    ents = entries(mbr)
    if any(t == 0xEE for t, _, _ in ents):
        raise DiskError('GPT disk')
    for t, start, size in ents:
        if t == FPART:
            return start, size
    raise DiskError('no Forth partition')


def capacity(size):
    """Slices a partition of size sectors holds (PCAP)."""
    return 0 if size < RESERVED + SLICE else (size - RESERVED) // SLICE


def newmbr(disk):
    if has_mbr(disk.read(0)):
        raise DiskError('disk has an MBR')
    disk.write(0, bytes(510) + b'\x55\xaa')


def room(ents, need, dev):
    """The first 1 MB aligned start with room for need sectors (P-ROOM)."""
    used = [(s, s + n) for t, s, n in ents if t]

    def fits(at):
        end = at + need
        if dev and end > dev:
            return False
        return all(not (at < e and s < end) for s, e in used)
    for at in [RESERVED] + [(e + 2047) // 2048 * 2048 for _, e in used]:
        if fits(at):
            return at
    return None


def mkpart(disk, slices, grow=False):
    if slices < 1:
        raise DiskError('no slices')
    mbr = bytearray(disk.read(0))
    if not has_mbr(mbr):
        raise DiskError('no MBR: see newmbr')
    ents = entries(mbr)
    if any(t == 0xEE for t, _, _ in ents):
        raise DiskError('GPT disk')
    if any(t == FPART for t, _, _ in ents):
        raise DiskError('Forth partition exists')
    free = [i for i, (t, _, _) in enumerate(ents) if not t]
    if not free:
        raise DiskError('partition table full')
    need = RESERVED + slices * SLICE
    at = room(ents, need, 0 if grow else disk.sectors())
    if at is None:
        raise DiskError('no room')
    if grow:
        disk.grow(at + need)
    o = 446 + 16 * free[0]
    mbr[o:o + 16] = bytes([0, 0xFE, 0xFF, 0xFF, FPART, 0xFE, 0xFF, 0xFF]) + struct.pack('<II', at, need)
    disk.write(0, bytes(mbr))
    return at


def header(slices):
    """The partition header sector for slices slices (HDR-MAKE)."""
    h = MAGIC + struct.pack('<HHIIIIH', VERSION, 0, RESERVED, SLICE, slices, 1, ENTRY)
    h += struct.pack('<H', crc16(h))
    return h.ljust(SECTOR, b'\0')


def read_header(disk, start):
    """Slice count from a valid header, or None."""
    h = disk.read(start)
    if h[:8] != MAGIC or crc16(h[:30]) != struct.unpack('<H', h[30:32])[0]:
        return None
    return struct.unpack('<I', h[20:24])[0]


def format_part(disk, force=False):
    start, size = find_part(disk)
    n = capacity(size)
    if not n:
        raise DiskError('partition too small')
    if not force and read_header(disk, start) is not None:
        raise DiskError('already formatted')
    disk.write(start, header(n))
    disk.write(start + 1, bytes(SECTOR * ((n + 15) // 16)))
    return n


def mount(disk):
    """(start, size, slices) of a formatted Forth partition (MOUNT)."""
    start, size = find_part(disk)
    n = read_header(disk, start)
    if n is None:
        raise DiskError('not formatted')
    if n != capacity(size):
        raise DiskError('header and MBR disagree')
    return start, size, n


# ---- slices and blocks --------------------------------------------------------
def slice_lba(start, s):
    """First sector of slice s (or the metadata area for s = 'meta')."""
    return start if s == 'meta' else start + RESERVED + s * SLICE


def slice_blocks(s):
    return RESERVED // 2 if s == 'meta' else SLICE // 2


def check_slice(disk, s):
    start, _, n = mount(disk)
    if s != 'meta' and not 0 <= s < n:
        raise DiskError('no such slice')
    return start


def put(disk, s, blk, data):
    start = check_slice(disk, s)
    nblk = (len(data) + BLOCK - 1) // BLOCK
    if blk + nblk > slice_blocks(s):
        raise DiskError('does not fit in the slice')
    disk.write(slice_lba(start, s) + 2 * blk, data.ljust(nblk * BLOCK, b'\0'))
    return nblk


def get(disk, s, blk, count):
    start = check_slice(disk, s)
    if blk + count > slice_blocks(s):
        raise DiskError('outside the slice')
    return disk.read(slice_lba(start, s) + 2 * blk, 2 * count)


def entry_at(start, s):
    off = SECTOR + ENTRY * s
    return start + off // SECTOR, off % SECTOR


def set_entry(disk, s, label=None, gen=None):
    start = check_slice(disk, s)
    lba, off = entry_at(start, s)
    sec = bytearray(disk.read(lba))
    if label is not None:
        sec[off:off + 16] = label.encode()[:16].ljust(16, b'\0')
    if gen is not None:
        sec[off + 16:off + 20] = struct.pack('<I', gen)
    disk.write(lba, bytes(sec))


def slice_table(disk):
    start, _, n = mount(disk)
    out = []
    for s in range(n):
        lba, off = entry_at(start, s)
        e = disk.read(lba)[off:off + ENTRY]
        out.append((e[:16].rstrip(b'\0').decode('latin1'), struct.unpack('<I', e[16:20])[0],
                    struct.unpack('<H', e[20:22])[0]))
    return out


def text_image(data):
    """A text file as the loader takes it: checked, NUL-terminated.  A Ctrl-Z
    ends it, as in a file copied from CP/M."""
    data = data.split(b'\x1a')[0]
    if b'\0' in data:
        raise DiskError('text contains a NUL byte')
    for n, line in enumerate(data.split(b'\n'), 1):
        if len(line.rstrip(b'\r')) > MAXLINE:
            raise DiskError('line %d longer than %d bytes' % (n, MAXLINE))
    return data + b'\0'


def create(path, slices):
    """A new image holding only the Forth partition, formatted."""
    with open(path, 'wb') as f:
        f.truncate((RESERVED + RESERVED + slices * SLICE) * SECTOR)
    d = Disk(path, write=True)
    newmbr(d)
    mkpart(d, slices)
    format_part(d)
    d.close()


def copy(src, dst):
    """Copy the Forth partition's contents from src to dst."""
    start, size, n = mount(src)
    try:
        dstart, dsize = find_part(dst)
    except DiskError as e:
        if str(e) != 'no Forth partition':
            raise
        dstart = mkpart(dst, n)
        dsize = size
    if dsize < size:
        raise DiskError('destination partition is smaller')
    step = 2048
    for o in range(0, size, step):
        k = min(step, size - o)
        dst.write(dstart + o, src.read(start + o, k))


# ---- command line -------------------------------------------------------------
def slice_arg(v):
    return 'meta' if v.lower() == 'meta' else int(v, 0)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter,
                                 epilog=__doc__.split('\n\n', 1)[1])
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('create'); p.add_argument('disk'); p.add_argument('--slices', type=int, required=True)
    p = sub.add_parser('newmbr'); p.add_argument('disk')
    p = sub.add_parser('mkpart'); p.add_argument('disk'); p.add_argument('--slices', type=int, required=True)
    p.add_argument('--grow', action='store_true')
    p = sub.add_parser('format'); p.add_argument('disk'); p.add_argument('--force', action='store_true')
    p = sub.add_parser('list'); p.add_argument('disk')
    p = sub.add_parser('label'); p.add_argument('disk'); p.add_argument('slice', type=int); p.add_argument('text')
    p = sub.add_parser('gen'); p.add_argument('disk'); p.add_argument('slice', type=int)
    p.add_argument('n', type=lambda v: int(v, 0))
    p = sub.add_parser('put'); p.add_argument('disk'); p.add_argument('slice', type=slice_arg)
    p.add_argument('block', type=int); p.add_argument('file'); p.add_argument('--text', action='store_true')
    p = sub.add_parser('get'); p.add_argument('disk'); p.add_argument('slice', type=slice_arg)
    p.add_argument('block', type=int); p.add_argument('count', type=int); p.add_argument('out')
    p = sub.add_parser('copy'); p.add_argument('src'); p.add_argument('dst')
    a = ap.parse_args(argv)
    try:
        if a.cmd == 'create':
            create(a.disk, a.slices)
            print('%s: %d slices' % (a.disk, a.slices))
        elif a.cmd == 'copy':
            s, d = Disk(a.src), Disk(a.dst, write=True)
            copy(s, d)
        elif a.cmd in ('list', 'get'):
            d = Disk(a.disk)
            if a.cmd == 'list':
                start, size, n = mount(d)
                print('Forth partition: sector %d, %d sectors, %d slices' % (start, size, n))
                for i, (label, gen, flags) in enumerate(slice_table(d)):
                    print('%5d  %-16s  gen %d%s' % (i, label, gen, '  flags %#x' % flags if flags else ''))
            else:
                open(a.out, 'wb').write(get(d, a.slice, a.block, a.count))
        else:
            d = Disk(a.disk, write=True)
            if a.cmd == 'newmbr':
                newmbr(d)
            elif a.cmd == 'mkpart':
                at = mkpart(d, a.slices, a.grow)
                print('Forth partition at sector %d; format it next' % at)
            elif a.cmd == 'format':
                print('%d slices' % format_part(d, a.force))
            elif a.cmd == 'label':
                set_entry(d, a.slice, label=a.text)
            elif a.cmd == 'gen':
                set_entry(d, a.slice, gen=a.n)
            elif a.cmd == 'put':
                data = open(a.file, 'rb').read()
                if a.text:
                    data = text_image(data)
                n = put(d, a.slice, a.block, data)
                print('blocks %d-%d' % (a.block, a.block + n - 1))
    except (DiskError, OSError) as e:
        sys.exit('forthdisk: %s' % e)


if __name__ == '__main__':
    main()
