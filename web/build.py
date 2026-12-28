#!/usr/bin/env python3
"""Put the MrZ80 web page together: src/ and media/ -> index.html, one file with
everything in it.  To change a picture, replace the file in media/ and run this.
Needs um80 (the assembler) for the programs the lamps show."""
import base64
import json
import os
import re
import subprocess
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TITLES = {'busy': 'A bit of everything', 'count': 'Binary counter', 'copy': 'Copying memory'}


def read(name, mode='r'):
    with open(os.path.join(HERE, name), mode) as f:
        return f.read()


def programs():
    """The programs in src/*.asm: code from 0100h, and lines [address, text]."""
    out = []
    for name, title in TITLES.items():
        with tempfile.TemporaryDirectory() as d:
            prn = os.path.join(d, 'x.prn')
            subprocess.run(['um80', os.path.join(HERE, 'src', name + '.asm'), '-o',
                            os.path.join(d, 'x.rel'), '-l', prn], check=True, capture_output=True)
            text = open(prn).read()
        code, lines = [], []
        for ln in text.split('\n'):
            m = re.match(r' *\d+  ([0-9A-F]{4})  ((?:[0-9A-F]{2} )+) *(.*)', ln)
            n = re.match(r' *\d+ {10,}(;.*)', ln)
            if m:
                at = int(m[1], 16)
                assert at == 0x100 + len(code), ln
                code += bytes.fromhex(m[2])
                lines.append([at, m[3].replace('\t', ' ')])
            elif n:
                lines.append([-1, n[1]])
        out.append({'name': title, 'code': code, 'lines': lines})
    return out


def data(name, kind):
    return 'data:%s;base64,%s' % (kind, base64.b64encode(read(name, 'rb')).decode())


def main():
    page = read('src/page.html')
    # "Z-80" stays on one line: word joiners around its hyphen
    head, body = page.split('<main>')
    page = head + '<main>' + re.sub(r'(>[^<]*)', lambda m: m[1].replace('Z-80', 'Z&#8288;-&#8288;80'), body)
    js = '\n'.join(read('src/' + f) for f in ('z80.js', 'forth.js', 'page.js'))
    parts = {
        'CSS': read('src/style.css'),
        'JS': js.replace('PROGRAMS = []', 'PROGRAMS = ' + json.dumps(programs(), separators=(',', ':')), 1),
        'VIDEO': base64.b64encode(read('media/bench.mp4', 'rb')).decode(),
    }
    for k, v in parts.items():
        page = page.replace('{{%s}}' % k, v)
    kinds = {'webp': 'image/webp', 'jpg': 'image/jpeg', 'png': 'image/png', 'woff2': 'font/woff2'}
    page = re.sub(r'\{\{((?:media|\.\./utils/splash/cpm)/[\w.-]+\.(\w+))\}\}', lambda m: data(m[1], kinds[m[2]]), page)
    left = re.findall(r'\{\{.*?\}\}', page)
    assert not left, left
    with open(os.path.join(HERE, 'index.html'), 'w') as f:
        f.write(page)
    print('index.html: %d KB' % (len(page) // 1024))


if __name__ == '__main__':
    main()
