#!/usr/bin/env python3
"""Check the OSD menu (CONF_STR in MrZ80.sv).

  * no page is longer than the 15 lines the OSD shows, and no line is cut off;
  * no two items use the same status bit or file index;
  * every file and mount item is on the main page, and every file a launcher
    (*.mgl) loads has one.  MiSTer releases before 20261203 look for a
    launcher's items on the main page only, and use the FIRST menu item for one
    they do not find: the file would be loaded over the boot ROM.
"""
import glob, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LINES, WIDTH = 15, 28
B32 = '0123456789ABCDEFGHIJKLMNOPQRSTUV'
bad = []


def conf_items():
    sv = open(os.path.join(ROOT, 'MrZ80.sv')).read()
    body = sv[sv.index('parameter CONF_STR'):]
    body = body[:body.index('`BUILD_DATE')]
    # strings, or comments (which may hold quotes) to skip
    strings = re.findall(r'"([^"]*)"|//[^\n]*', body)
    return [i for i in ''.join(strings).split(';')[2:] if i and not i.startswith(('V,', 'J,', 'jn,'))]   # version, joystick buttons


pages, titles, bits, files = {0: 0}, {}, {}, {}
for item in conf_items():
    p = re.sub(r'^(?:[HhDd][0-9A-V](?=[-A-Za-z]))+', '', item)
    page = 0
    m = re.match(r'P(\d)(,?)', p)
    if m and m[2]:
        titles[int(m[1])] = p.split(',')[1]
    elif m:
        page, p = int(m[1]), p[2:]
    pages[page] = pages.get(page, 0) + 1
    f = p.split(',')
    text = ' ' + (f[1] if len(f) > 1 else '')
    if p[0] in 'FS':
        exts = [f[1][i:i + 3].strip() for i in range(0, len(f[1]), 3)]
        text = ' %s *.%s' % (f[2], ','.join(exts))
        key = (p[0], int(re.sub(r'\D', '', f[0]) or 0))
        if key in files:
            bad.append('%s: file index used twice' % item)
        files[key] = f[2]
        if page:
            bad.append('%s: a file item must be on the main page' % item)
    elif p[0] in 'ORTort':              # lower case: status bits 32-63
        b = [B32.index(c) + 32 * p[0].islower() for c in f[0][1:]]
        if p[0] in 'Oo' and len(b) == 2:
            b = range(min(b), max(b) + 1)
        for n in b:
            if n in bits:
                bad.append('%s: status bit %d is also used by %s' % (item, n, bits[n]))
            bits[n] = f[1]
        if p[0] in 'Oo':    # the MiSTer cuts label + ':' + value to 27
            text = ' %s:%s' % (f[1], max(f[2:], key=len))
    if len(text) > WIDTH:
        bad.append('%r is longer than %d characters' % (text, WIDTH))

for page, n in pages.items():
    if n > LINES:
        bad.append('page %d has %d lines, the OSD shows %d' % (page, n, LINES))
if set(titles) != set(pages) - {0}:
    bad.append('pages %s, but titles for %s' % (sorted(pages), sorted(titles)))

mgls = sorted(glob.glob(os.path.join(ROOT, '*.mgl')))
for mgl in mgls:
    for t, i in re.findall(r'<file[^>]*type="(\w)"[^>]*index="(\d+)"', open(mgl).read()):
        if (t.upper(), int(i)) not in files:
            bad.append('%s: no menu item for type %s index %s' % (os.path.basename(mgl), t, i))

for b in bad:
    print('check_osd: ' + b)
if bad:
    sys.exit(1)
print('check_osd: OK (lines per page: %s; %d launchers)'
      % (', '.join(str(pages[k]) for k in sorted(pages)), len(mgls)))
