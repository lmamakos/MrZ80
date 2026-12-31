#!/usr/bin/env python3
"""fpp_image.py PROG.bin IMAGE.bin - the program tb_fpp_z80.asm with 3,000 random operations
behind it, at 100h, and what the reference model Components/FPP/fpu_model.py says they give."""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = os.path.join(ROOT, 'Components', 'FPP', 'fpu_model.py')

image = open(sys.argv[1], 'rb').read()[:0x100].ljust(0x100, b'\0')
out = subprocess.run([sys.executable, MODEL, '3000', '42'], capture_output=True, text=True, check=True).stdout
for line in out.splitlines():
    cmd, nin, data, status, nout, result = (int(x, 16) for x in line.split())
    image += (bytes([cmd, nin, nout]) + data.to_bytes(16, 'little')[:nin]
              + bytes([status]) + result.to_bytes(8, 'little')[:nout])
image += bytes(2)
if len(image) > 0xFE00:                 # the program's stack is above
    sys.exit('fpp_image.py: too many operations')
open(sys.argv[2], 'wb').write(image)
