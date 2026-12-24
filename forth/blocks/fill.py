#!/usr/bin/env python3
"""Join block files into a library: fill.py OUT FILE.blk ... @N FILE.blk ... @N
@N fills up with empty blocks to block N."""
import sys

data = b''
for a in sys.argv[2:]:
    if a[0] == '@':
        n = len(data) // 1024
        if n > int(a[1:]):
            sys.exit('fill.py: the blocks before %s reach block %d' % (a, n - 1))
        for b in range(n, int(a[1:])):
            data += b'( %03d ) ' % b + b' ' * 1016
    else:
        with open(a, 'rb') as f:
            d = f.read()
        if len(d) != 1024:
            sys.exit('fill.py: %s is %d bytes, not a block' % (a, len(d)))
        data += d
with open(sys.argv[1], 'wb') as f:
    f.write(data)
