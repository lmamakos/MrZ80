#!/usr/bin/env python3
"""mkforthlib.py -- pack Forth text files into one library that CamelFORTH and
the SSP monitor can load from by block number.

The library begins with an index, written as comments:

    \\ BLOCK  FILE
    \\     1  greet.fth         a text file that both Forths accept
    \\     2  dos.fth

`0 LISTT` shows it, and `2 LOADT` compiles dos.fth.  Each source file starts on
a 1 KB block boundary and is followed by at least one NUL, which is where LOADT
stops.  The text after a name is the file's first line, if that is a comment.
Block numbers in the index are decimal.

usage:
  mkforthlib.py -o tools.fth SOURCE...
        a plain library: pick it with OSD "SSP Source File", or copy it to
        block 0 of a slice with  forthdisk.py put forth.img 1 0 tools.fth
  mkforthlib.py -o tools.img --image SOURCE...
        a disk image to mount for CamelFORTH; the library is at block 0 of
        slice 0:  0 1 VOLUME  0 LISTT
  mkforthlib.py -o work.blk --after forth.ram SOURCE...
        a copy of the block library with this one after it, as a block file for
        CamelFORTH under CP/M or as a RAM disk (name it .ram).  The index is at
        the block the script prints, 256 for the forth.ram supplied.

options:
  --load NAME   also load that file when the index block itself is loaded
                (0 LOADT, or SSP Autoload); repeatable, in the order given
  --force       with --image, replace an existing output file
"""
import argparse
import os
import re
import sys

BLOCK = 1024
MAXLINE = 255               # longest line the loader takes
MAXBLOCKS = 8192            # one slice, the RAM disk or an SSP source file


def pad(data):
    """NUL-terminate DATA and pad it to a block boundary."""
    return data + b'\0' * (BLOCK - len(data) % BLOCK)


def read_source(path):
    try:
        data = open(path, 'rb').read()
    except OSError as e:
        sys.exit('mkforthlib: %s' % e)
    data = data.split(b'\x1a')[0]       # the end of a CP/M text file
    if b'\0' in data:
        sys.exit('mkforthlib: %s contains a NUL byte' % path)
    for n, line in enumerate(data.split(b'\n'), 1):
        if len(line.rstrip(b'\r')) > MAXLINE:
            sys.exit('mkforthlib: %s:%d: line longer than %d bytes' % (path, n, MAXLINE))
    return data


def summary(name, data):
    """The file's first line if it is a comment, without `name --`."""
    m = re.match(rb'\s*(?:\\\s+(.*)|\(\s+([^)]*)\))', data.split(b'\n')[0])
    if not m:
        return ''
    text = (m.group(1) or m.group(2) or b'').decode('ascii', 'replace')
    text = ''.join(c if ' ' <= c <= '~' else ' ' for c in text).strip()
    text = re.sub(r'^(\S*/)?%s\b[\s:-]*' % re.escape(name), '', text, flags=re.I)
    return text[:60].strip()


def build(sources, load=(), base=0):
    """sources: [(name, bytes)], load: names the index loads, base: the block
    the library will be stored at -> library bytes."""
    names = [name for name, _ in sources]
    for name in names:
        if names.count(name) > 1:
            sys.exit('mkforthlib: two source files are named %s' % name)
    for name in load:
        if name not in names:
            sys.exit('mkforthlib: --load %s: no such source file' % name)
    bodies = [pad(data) for _, data in sources]
    width = max(map(len, names))
    index_blocks = 1
    while True:
        at = base + index_blocks
        lines, starts = [b'\\ BLOCK  FILE'], {}
        for (name, data), body in zip(sources, bodies):
            line = '\\ %5d  %-*s  %s' % (at, width, name, summary(name, data))
            lines.append(line.rstrip().encode()[:MAXLINE])
            starts[name] = at
            at += len(body) // BLOCK
        # works in any number base, and gives the file the caller's
        lines += [b'BASE @ DECIMAL %d SWAP BASE ! LOADT' % starts[name] for name in load]
        index = pad(b'\n'.join(lines) + b'\n')
        if len(index) // BLOCK == index_blocks:
            if at > MAXBLOCKS:
                sys.exit('mkforthlib: the library ends at block %d; the limit is %d'
                         % (at - 1, MAXBLOCKS - 1))
            return index + b''.join(bodies)
        index_blocks = len(index) // BLOCK


def write_image(path, lib, force):
    """A new disk image: a one-slice Forth partition with lib at block 0."""
    import forthdisk                # beside this script
    if os.path.exists(path) and not force:
        sys.exit('mkforthlib: %s exists; --force replaces the whole image' % path)
    forthdisk.create(path, 1)
    d = forthdisk.Disk(path, write=True)
    forthdisk.put(d, 0, 0, lib)
    forthdisk.set_entry(d, 0, label=os.path.splitext(os.path.basename(path))[0])
    d.close()


def main():
    doc = __doc__.split('\n\n', 1)
    ap = argparse.ArgumentParser(description=doc[0], epilog=doc[1],
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('-o', required=True, metavar='OUT', help='output file')
    ap.add_argument('--load', action='append', default=[], metavar='NAME')
    kind = ap.add_mutually_exclusive_group()
    kind.add_argument('--image', action='store_true')
    kind.add_argument('--after', metavar='BLOCKS')
    ap.add_argument('--force', action='store_true')
    ap.add_argument('source', nargs='+')
    a = ap.parse_args()
    for p in a.source + ([a.after] if a.after else []):
        if os.path.exists(a.o) and os.path.exists(p) and os.path.samefile(a.o, p):
            sys.exit('mkforthlib: the output %s is also an input' % a.o)
    first = b''
    if a.after:
        try:
            first = open(a.after, 'rb').read()
        except OSError as e:
            sys.exit('mkforthlib: %s' % e)
        first += b' ' * (-len(first) % BLOCK)
    base = len(first) // BLOCK
    lib = build([(os.path.basename(p), read_source(p)) for p in a.source], a.load, base)
    try:
        if a.image:
            write_image(a.o, lib, a.force)
        else:
            with open(a.o, 'wb') as f:
                f.write(first + lib)
    except OSError as e:
        sys.exit('mkforthlib: %s' % e)
    print(lib[:lib.index(b'\0')].decode('ascii', 'replace'), end='')
    print('%s: index at block %d%s, last block %d'
          % (a.o, base, ' of slice 0' if a.image else '', base + len(lib) // BLOCK - 1))


if __name__ == '__main__':
    main()
