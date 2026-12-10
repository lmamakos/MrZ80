#!/usr/bin/env python3
"""mkforthlib.py -- pack several Forth source files into one library file for
the SSP loader.

Block 0 is a human-readable index, written as comments so that it can be
loaded (as autoload does).  Each source file starts on a 1 KB block boundary and
is followed by at least one NUL, so `n LOADT` loads exactly the file that starts
at block n, and `0 LISTT` shows the index.  Block numbers in the index are
decimal.  --load NAME (repeatable) adds a line to block 0 that loads that file.

usage: mkforthlib.py -o LIB.FTH [--load NAME]... SOURCE...
"""
import argparse
import os
import sys

BLOCK = 1024
MAXLINE = 255


def pad(data):
    """NUL-terminate DATA and pad it to a block boundary."""
    return data + b'\0' * (BLOCK - len(data) % BLOCK)


def read_source(path):
    data = open(path, 'rb').read()
    if b'\0' in data:
        sys.exit('mkforthlib: %s contains a NUL byte' % path)
    for n, line in enumerate(data.split(b'\n'), 1):
        if len(line.rstrip(b'\r')) > MAXLINE:
            sys.exit('mkforthlib: %s:%d: line longer than %d bytes' % (path, n, MAXLINE))
    return data


def build(sources, load=()):
    """sources: [(name, bytes)], load: names block 0 loads -> library bytes."""
    names = [name for name, _ in sources]
    for name in load:
        if name not in names:
            sys.exit('mkforthlib: --load %s: no such source file' % name)
    bodies = [pad(data) for _, data in sources]
    index_blocks = 1
    while True:
        at = index_blocks
        lines, starts = [b'\\ BLOCK  FILE'], {}
        for (name, _), body in zip(sources, bodies):
            lines.append(b'\\ %5d  %s' % (at, name.encode()))
            starts[name] = at
            at += len(body) // BLOCK
        # $hex reads the same whatever the number base
        lines += [b'$%X LOADT' % starts[name] for name in load]
        index = pad(b'\n'.join(lines) + b'\n')
        if len(index) // BLOCK == index_blocks:
            return index + b''.join(bodies)
        index_blocks = len(index) // BLOCK


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('-o', required=True, metavar='LIB', help='output file')
    ap.add_argument('--load', action='append', default=[], metavar='NAME')
    ap.add_argument('source', nargs='+')
    a = ap.parse_args()
    lib = build([(os.path.basename(p), read_source(p)) for p in a.source], a.load)
    open(a.o, 'wb').write(lib)
    sys.stdout.write(lib[:lib.index(b'\0')].decode('latin1'))


if __name__ == '__main__':
    main()
