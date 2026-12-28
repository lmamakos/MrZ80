#!/usr/bin/env python3
"""Compare Life in color on the web page with the reference of forth/life/glife_check.py:
the picture after each of the first 60 generations, and that the page has no script error.
Run web/build.py first.  Needs a Chromium: $CHROME, or the one Playwright installs."""
import glob
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'forth/life'))
from glife_check import picture, soup, step   # noqa: E402

GENS = 60
TEST = '''
;(() => {
  const back = new Map([...RGB8].map((c, v) => [c, v])), out = [];
  gfxStart(4000, 1234);
  for (let g = 0; g <= %d; g++) {
    const d = new Uint32Array(gg.getImageData(0, 0, 320, 200).data.buffer); let h = 0;
    for (const c of d) h = Math.imul(h, 31) + back.get(c) >>> 0;
    out.push(h); gfxStep();
  }
  const p = document.createElement('p'); p.id = 'lifetest'; p.textContent = out.join(' ') + ' errors:' + (window.bad || []).join('|') + ';'; document.body.append(p);
})();
''' % GENS


def chrome():
    found = sorted(glob.glob(os.path.expanduser(
        '~/.cache/ms-playwright/chromium*/chrome-*/chrome-headless-shell')))
    return os.environ.get('CHROME') or (found[-1] if found else 'chromium')


def main():
    page = open(os.path.join(ROOT, 'web/index.html')).read()
    page = page.replace('<head>', '<head><script>window.bad = []; onerror = m => { bad.push(m); };</script>', 1)
    end = page.rindex('}</script>')
    with tempfile.TemporaryDirectory() as tmp:
        with open(os.path.join(tmp, 'p.html'), 'w') as f:
            f.write(page[:end] + TEST + page[end:])
        dom = subprocess.run([chrome(), '--headless', '--no-sandbox', '--disable-gpu', '--dump-dom',
                              '--user-data-dir=' + tmp, 'file://' + os.path.join(tmp, 'p.html')],
                             capture_output=True, text=True, timeout=60).stdout
    m = re.search(r'id="lifetest">([\d ]+) errors:(.*?);<', dom)
    if not m:
        sys.exit('FAIL: the page did not run the test')
    was, now, bad = set(), soup(4000, 1234), 0
    for g, got in enumerate(m[1].split()):
        pic, h = picture(was, now), 0
        for r in range(200):
            a = r // 51 * 16384 + r % 51 * 320
            for v in pic[a:a + 320]:
                h = (h * 31 + v) & 0xFFFFFFFF
        if h != int(got):
            print('generation %d differs' % g)
            bad += 1
        was, now = now, step(now)
    if m[2]:
        print('script errors:', m[2])
    ok = not bad and not m[2] and g == GENS
    print('%d generations, %d cells left: %s' % (g, len(now), 'ALL THE SAME' if ok else 'FAIL'))
    sys.exit(not ok)


if __name__ == '__main__':
    main()
