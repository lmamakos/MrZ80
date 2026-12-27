#!/usr/bin/env python3
"""check_ssp_map.py - the SSP memory map is written down in several places.

The sizes of the ROM and the RAM, and
the first byte of the Mecrisp flash-dictionary window must agree between

  * the firmware   ssp/fw/mecrisp-quintus-ssp.s (.equ), ssp/fw/memmap-ssp,
                   the qemu variant (ssp/fw/Makefile QEMU_DEFS, memmap-qemu)
                   and the hex padding in ssp/fw/Makefile;
  * the RTL        ssp/rtl/ssp_top.v (decode, MROM DEPTH, DICT_BASE, RAM_BYTES),
                   MrZ80.sv (their overrides, mount address guard);
  * the tooling    tools/ssp_image.py, tools/ssp_emu.c, sim/ssp/dictbuild.sh,
                   sim/ssp/dictbuild_qemu.sh, the bin2mif depth in
                   ssp/fw/Makefile.

A mismatch is silent elsewhere: a dictionary built against one window and
write-protected against another, or an image padded to the wrong size.

The bridge registers have one source, tools/ssp_regmap.py: Forth and assembler
sources must use the SSP_* names, never an address, and the RAM keeps room to grow
below them.
"""
import os
import re
import sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
bad = []


def rd(p):
    return open(os.path.join(root, p)).read()


def num(s):
    s = s.strip().replace('_', '')
    m = re.fullmatch(r"(\d+)'[hH]([0-9a-fA-F]+)", s)
    if m:
        return int(m.group(2), 16)
    m = re.fullmatch(r"(\d+)'[dD](\d+)", s)
    if m:
        return int(m.group(2))
    return int(s, 0)


def need(cond, msg):
    if not cond:
        bad.append(msg)


def find(src, pat, what, flags=0):
    m = re.search(pat, src, flags)
    if not m:
        sys.exit('check_ssp_map: cannot find %s' % what)
    return m


# ---- firmware (silicon map) --------------------------------------------------
asm = rd('ssp/fw/mecrisp-quintus-ssp.s')
eq = dict((k, num(v)) for k, v in
          re.findall(r'^\.equ\s+(\w+),\s*(0x[0-9A-Fa-f]+)', asm, re.M))
for k in ('RamAnfang', 'RamEnde', 'FlashAnfang', 'FlashEnde',
          'FlashDictionaryAnfang', 'FlashDictionaryEnde'):
    if k not in eq:
        sys.exit('check_ssp_map: .equ %s missing in mecrisp-quintus-ssp.s' % k)
ROM = eq['FlashEnde'] - eq['FlashAnfang']
DICT = eq['FlashDictionaryAnfang'] - eq['FlashAnfang']
RAM = eq['RamEnde'] - eq['RamAnfang']
need(eq['FlashAnfang'] == 0, 'FlashAnfang must be 0 (RV reset vector)')
need(eq['FlashDictionaryEnde'] == eq['FlashEnde'],
     'FlashDictionaryEnde %#x != FlashEnde %#x' % (eq['FlashDictionaryEnde'], eq['FlashEnde']))
need(ROM & (ROM - 1) == 0, 'ROM size %#x is not a power of two' % ROM)


def memmap(p):
    s = rd(p)
    r = find(s, r'rom\s*\([^)]*\)\s*:\s*ORIGIN\s*=\s*(0x[0-9A-Fa-f]+),\s*LENGTH\s*=\s*(0x[0-9A-Fa-f]+)', p + ' rom')
    a = find(s, r'ram\s*\([^)]*\)\s*:\s*ORIGIN\s*=\s*(0x[0-9A-Fa-f]+),\s*LENGTH\s*=\s*(0x[0-9A-Fa-f]+)', p + ' ram')
    return num(r.group(1)), num(r.group(2)), num(a.group(1)), num(a.group(2))


ro, rl, ao, al = memmap('ssp/fw/memmap-ssp')
need((ro, rl) == (eq['FlashAnfang'], ROM), 'memmap-ssp rom %#x+%#x != .equ map' % (ro, rl))
need((ao, al) == (eq['RamAnfang'], RAM), 'memmap-ssp ram %#x+%#x != .equ map' % (ao, al))

fwmk = rd('ssp/fw/Makefile')
m = find(fwmk, r'bin2hex\.py \$\(OBJROOT\)/mecrisp-ssp\.bin \$@ (0x[0-9A-Fa-f]+)', 'kernel hex padding')
need(num(m.group(1)) == ROM, 'ssp/fw/Makefile pads the kernel hex to %s, ROM is %#x' % (m.group(1), ROM))

# ---- firmware (qemu variant: same geometry, offset into DRAM) -----------------
qd = dict((k, num(v)) for k, v in re.findall(r'--defsym (\w+)=(0x[0-9A-Fa-f]+)', fwmk))
qbase = qd.get('FlashAnfang', -1)
need(qd.get('FlashEnde', 0) - qbase == ROM, 'qemu FlashEnde-FlashAnfang != ROM size')
need(qd.get('FlashDictionaryAnfang', 0) - qbase == DICT, 'qemu dictionary window offset != %#x' % DICT)
need(qd.get('FlashDictionaryEnde', 0) == qd.get('FlashEnde', -1), 'qemu FlashDictionaryEnde != FlashEnde')
need(qd.get('RamEnde', 0) - qd.get('RamAnfang', 0) == RAM, 'qemu RAM size != %#x' % RAM)
need(qd.get('RamAnfang', 0) >= qd.get('FlashEnde', 1 << 40), 'qemu RAM overlaps the ROM')
ro, rl, ao, al = memmap('ssp/fw/memmap-qemu')
need((ro, rl) == (qbase, ROM), 'memmap-qemu rom %#x+%#x != QEMU_DEFS' % (ro, rl))
need((ao, al) == (qd.get('RamAnfang'), RAM), 'memmap-qemu ram %#x+%#x != QEMU_DEFS' % (ao, al))

# ---- RTL ---------------------------------------------------------------------
top = re.sub(r'//[^\n]*', '', rd('ssp/rtl/ssp_top.v'))
m = find(top, r'parameter\s*\[16:0\]\s*DICT_BASE\s*=\s*([^,\s)]+)', 'ssp_top DICT_BASE')
need(num(m.group(1)) == DICT, 'ssp_top DICT_BASE %s != FlashDictionaryAnfang %#x' % (m.group(1), DICT))
m = find(top, r'is_rom\s*=\s*\(mem_addr\[31:(\d+)\]\s*==', 'ssp_top is_rom decode')
need(1 << int(m.group(1)) == ROM, 'ssp_top is_rom decodes %#x bytes, ROM is %#x' % (1 << int(m.group(1)), ROM))
m = find(top, r'is_rram\s*=\s*\(mem_addr\[31:28\]\s*==\s*4\'h([0-9A-Fa-f])\)\s*&&\s*\(mem_addr\[27:0\]\s*<\s*RAM_BYTES\)',
         'ssp_top is_rram decode')
need(int(m.group(1), 16) << 28 == eq['RamAnfang'], 'ssp_top RAM base != RamAnfang')
m = find(top, r'parameter\s*\[27:0\]\s*RAM_BYTES\s*=\s*([^,\s)]+)', 'ssp_top RAM_BYTES')
need(num(m.group(1)) == RAM, 'ssp_top RAM_BYTES %s, RAM is %#x' % (m.group(1), RAM))
need(RAM % 1024 == 0, 'RAM size %#x is not a multiple of 1 KB' % RAM)
m = find(top, r'ssp_sdp_ram\s*#\s*\(([^;]*?)\)\s*u_mrom', 'MROM instance parameters', re.S)
d = re.search(r'\.DEPTH\s*\((\d+)\)', m.group(1))
need(d is not None and int(d.group(1)) * 4 == ROM, 'u_mrom DEPTH*4 != ROM size %#x' % ROM)

sv = re.sub(r'//[^\n]*', '', rd('MrZ80.sv'))
m = find(sv, r'ssp_top\s*#\s*\((.*?)\)\s*ssp_top\s*\(', 'MrZ80.sv ssp_top parameters', re.S)
d = re.search(r'\.DICT_BASE\s*\(([^)]*)\)', m.group(1))
if d:
    need(num(d.group(1)) == DICT, 'MrZ80.sv DICT_BASE %s != %#x' % (d.group(1), DICT))
d = re.search(r'\.RAM_BYTES\s*\(([^)]*)\)', m.group(1))
need(d is not None and num(d.group(1)) == RAM, 'MrZ80.sv RAM_BYTES != %#x' % RAM)
m = find(sv, r'ssp_mnt_in_rom\s*=\s*\(ioctl_addr\[26:(\d+)\]\s*==', 'MrZ80.sv mount address guard')
need(1 << int(m.group(1)) == ROM, 'MrZ80.sv mount guard admits %#x bytes, ROM is %#x' % (1 << int(m.group(1)), ROM))

# ---- tooling -----------------------------------------------------------------
for p in ('sim/ssp/dictbuild.sh', 'sim/ssp/dictbuild_qemu.sh'):
    s = rd(p)
    rlen = find(s, r'^ROM_LEN=(0x[0-9A-Fa-f]+)', p + ' ROM_LEN', re.M)
    doff = find(s, r'^DICT_OFF=(0x[0-9A-Fa-f]+)', p + ' DICT_OFF', re.M)
    need(num(rlen.group(1)) == ROM, '%s ROM_LEN %s != %#x' % (p, rlen.group(1), ROM))
    need(num(doff.group(1)) == DICT, '%s DICT_OFF %s != %#x' % (p, doff.group(1), DICT))
s = rd('tools/ssp_image.py')
for name, want in (('ROM_LEN', ROM), ('DICT_OFF', DICT)):
    m = find(s, r'^%s = (0x[0-9A-Fa-f]+)' % name, 'ssp_image.py ' + name, re.M)
    need(num(m.group(1)) == want, 'tools/ssp_image.py %s %s != %#x' % (name, m.group(1), want))
s = s_emu = rd('tools/ssp_emu.c')
for name, want in (('ROM_LEN', ROM), ('RAM_LEN', RAM), ('RAM', eq['RamAnfang']), ('DICT', DICT)):
    m = find(s, r'^#define %s (0x[0-9A-Fa-f]+)u' % name, 'ssp_emu.c ' + name, re.M)
    need(num(m.group(1)) == want, 'tools/ssp_emu.c %s %s != %#x' % (name, m.group(1), want))
m = find(rd('ssp/fw/Makefile'), r'^ROM_WORDS\s*:=\s*(\d+)', 'ssp/fw/Makefile ROM_WORDS', re.M)
need(int(m.group(1)) * 4 == ROM, 'ssp/fw/Makefile ROM_WORDS %s != %d' % (m.group(1), ROM // 4))

# ---- registers: one place says where they are, the rest use names ------------
base = num(find(rd('tools/ssp_regmap.py'), r'^BASE = (0x[0-9A-Fa-f_]+)', 'ssp_regmap.py BASE', re.M).group(1))
need(base >= eq['RamAnfang'] + 0x1000000, 'the registers at %#x leave the RAM less than 16 MB to grow' % base)
regs = dict((n, int(v, 16)) for v, n in re.findall(r'^\$([0-9A-F]{8}) constant (SSP_\w+) \( (?!field)',
                                                   rd('ssp/fw/ssp-regs.fs'), re.M))
for name, reg in (('UART', 'SSP_UART_TXDATA'), ('WDG_PARK_KICK', 'SSP_WDG_PARK_KICK')):
    m = find(s_emu, r'^#define %s (0x[0-9A-Fa-f]+)u' % name, 'ssp_emu.c ' + name, re.M)
    need(num(m.group(1)) == regs[reg], 'tools/ssp_emu.c %s %s != %s %#x' % (name, m.group(1), reg, regs[reg]))
lit = re.compile(r'(?:\$|\[\$\]|0x)%05x[0-9a-f]{3}\b' % (base >> 12), re.I)
apps = os.path.join(root, 'ssp/fw/apps')
for p in (['ssp/fw/apps/' + f for f in sorted(os.listdir(apps)) if f.endswith('.fs')] +
          ['ssp/fw/mecrisp-quintus-ssp.s', 'ssp/fw/terminal.s', 'doc/SSP_MANUAL.md', 'USER.md',
           'sim/ssp/p1a_smoke.sh', 'sim/ssp/live_test.py', 'sim/ssp/profile_test.py']):
    for i, l in enumerate(rd(p).splitlines(), 1):
        need(not lit.search(l), '%s:%d: a register by its address; use its SSP_ name' % (p, i))

if bad:
    print('check_ssp_map: FAIL')
    print('\n'.join('  ' + b for b in bad))
    sys.exit(1)
print('check_ssp_map: OK (MROM %d KiB, dictionary window %#x..%#x, RV RAM %d KiB)'
      % (ROM // 1024, DICT, ROM, RAM // 1024))
