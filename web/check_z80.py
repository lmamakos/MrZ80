#!/usr/bin/env python3
"""Check the page's Z-80 (src/z80.js) against the `z80` Python emulator: random
instructions with random registers, and the page's own programs.
Needs: pip install z80 playwright; playwright install chromium-headless-shell."""
import json
import os
import random
import sys

import z80
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build import programs                       # noqa: E402

REGS = 'bc de hl af ix iy sp pc alt_bc alt_de alt_hl alt_af'.split()
JS = '''(cases => cases.map(c => { const z = new Z80([], 0);
  c.mem.forEach(([a, v]) => z.m[a] = v);
  const s = c.regs; z.bc = s.bc; z.de = s.de; z.hl = s.hl; z.a = s.af >> 8; z.f = s.af & 255;
  z.ix = s.ix; z.iy = s.iy; z.sp = s.sp; z.pc = s.pc;
  [s.alt_bc, s.alt_de, s.alt_hl].forEach((v, i) => { z.alt[2*i] = v >> 8; z.alt[2*i+1] = v & 255; });
  z.alt[7] = s.alt_af >> 8; z.alt[8] = s.alt_af & 255;
  const was = z.m.slice(), h = [];
  for (let i = 0; i < c.n; i++) z.step();
  z.m.forEach((v, i) => { if (v !== was[i]) h.push([i, v]); });
  return {bc: z.bc, de: z.de, hl: z.hl, af: z.a << 8 | z.f, ix: z.ix, iy: z.iy, sp: z.sp, pc: z.pc,
    alt_bc: z.alt[0] << 8 | z.alt[1], alt_de: z.alt[2] << 8 | z.alt[3], alt_hl: z.alt[4] << 8 | z.alt[5],
    alt_af: z.alt[7] << 8 | z.alt[8], h}; }))'''
SKIP = {0x76, 0xD3, 0xDB, 0xF3, 0xFB, 0xDD, 0xFD, 0xED, 0xCB}


def reference(c):
    m = z80.Z80Machine()
    m.set_output_callback(lambda p, v: None)
    m.set_memory_block(0, bytes(65536))
    for a, v in c['mem']:
        m.memory[a] = v
    for k, v in c['regs'].items():
        setattr(m, k, v)
    was = bytes(m.memory)
    for _ in range(c['n']):
        while True:                               # an index prefix is no step
            m.ticks_to_stop = 1
            m.run()
            if repr(m.index_rp_kind) == 'HL':
                break
    now = bytes(m.memory)
    h = [] if now == was else [[i, v] for i, v in enumerate(now) if v != was[i]]
    return {**{k: getattr(m, k) for k in REGS}, 'h': h}


def main():
    rnd = random.Random(1)
    cases = []
    ops = [[o] for o in range(256) if o not in SKIP]
    ops += [[0xCB, o] for o in range(256)]
    ops += [[p, o] for p in (0xDD, 0xFD) for o in range(256) if o not in SKIP]
    ops += [[p, 0xCB, None, o] for p in (0xDD, 0xFD) for o in range(256)]
    ops += [[0xED, o] for o in (0x42, 0x4A, 0x52, 0x5A, 0x62, 0x6A, 0x72, 0x7A, 0x43, 0x4B, 0x53, 0x5B,
                                0x73, 0x7B, 0x44, 0x67, 0x6F, 0xA0, 0xA8, 0xA1, 0xA9, 0xB0, 0xB8, 0xB1, 0xB9)]
    for op in ops:
        for _ in range(4):
            regs = {k: rnd.randrange(0x3000, 0xF000) for k in REGS}
            regs['pc'] = 0x100
            code = [rnd.randrange(256) if b is None else b for b in op]
            code += [rnd.randrange(256), rnd.randrange(0x30, 0xF0)]
            mem = [[0x100 + i, b] for i, b in enumerate(code)]
            for k in ('bc', 'de', 'hl', 'sp', 'ix', 'iy'):
                mem += [[regs[k] + i, rnd.randrange(256)] for i in range(2)]
            cases.append({'regs': regs, 'mem': mem, 'n': 1, 'name': ' '.join('%02X' % b for b in code)})
    for p in programs():
        for n in (50, 1500):
            cases.append({'regs': {**{k: 0 for k in REGS}, 'pc': 0x100, 'sp': 0xFFFF}, 'n': n,
                          'mem': [[0x100 + i, b] for i, b in enumerate(p['code'])], 'name': p['name']})
    with sync_playwright() as pw:
        b = pw.chromium.launch()
        page = b.new_page()
        page.add_script_tag(content=open(os.path.join(HERE, 'src/z80.js')).read())
        got = page.evaluate(JS, cases)
        b.close()
    bad = 0
    for c, g in zip(cases, got):
        w = reference(c)
        # bits 3 and 5 of F are undocumented; some instructions take them from inside
        for r in (g, w):
            r['af'] &= 0xFFD7
            r['alt_af'] &= 0xFFD7
        if g != w:
            bad += 1
            if bad < 12:
                print(c['name'], {k: (g[k], w[k]) for k in g if g[k] != w[k]})
    print('%d cases, %d differ' % (len(cases), bad))
    sys.exit(bool(bad))


if __name__ == '__main__':
    main()
