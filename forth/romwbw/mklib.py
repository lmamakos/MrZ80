#!/usr/bin/env python3
"""mklib.py -- make FORTH.LIB, the text library CamelFORTH loads from the
RomWBW ROM disk, out of the sources of the block library (forth/blocks).

    mklib.py [-o FORTH.LIB] [--comments] [--portable]

Block 0 of the library is an index (0 LISTT shows it), block 1 the core,
which the kernel compiles when it starts: utility words, CASE, the block
system, and a word for each of the packages that follow it.  Comments,
indentation and blank lines are left out to save ROM; --comments keeps them,
for comparison.  See mkforthlib.py for the format.

--portable makes the library for a kernel without the words of mrz80.azm: it has
no packages for the MrZ80's hardware.  In the sources of this directory, lines between
\\ @mrz80 or \\ @portable and the next such line are for that library only, up to
\\ @end.
"""
import argparse
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '../..'))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import mkforthlib                               # noqa: E402

# Words that take the next word of the line, whatever it is
TAKES_NAME = {':', "'", "[']", 'CHAR', '[CHAR]', 'POSTPONE', 'CREATE',
              'VARIABLE', 'CONSTANT', 'DEFER', 'IS', 'VAR', 'BUFFER:'}
# Words that take text up to a delimiter
TAKES_TEXT = {'."': '"', 'S"': '"', 'ABORT"': '"', '.(': ')'}


def strip_line(line):
    """The line without comments and with single spaces between words."""
    out, i = [], 0
    while True:
        while i < len(line) and line[i].isspace():
            i += 1
        if i == len(line):
            return ' '.join(out)
        j = i
        while j < len(line) and not line[j].isspace():
            j += 1
        word = line[i:j]
        i = j
        if word == '\\':
            return ' '.join(out)
        if word == '(' or word in TAKES_TEXT:
            end = line.find(TAKES_TEXT.get(word, ')'), i + 1)
            if end < 0:
                sys.exit('mklib: %s without its end: %s' % (word, line))
            if word != '(':
                out.append(word + line[i:end + 1])
            i = end + 1
        elif word in TAKES_NAME:
            m = re.compile(r'\s+(\S+)').match(line, i)
            if not m:
                sys.exit('mklib: nothing after %s: %s' % (word, line))
            out.append(word + ' ' + m.group(1))
            i = m.end()
        else:
            out.append(word)


def strip(text):
    lines = (strip_line(line) for line in text.split('\n'))
    return ''.join(line + '\n' for line in lines if line)


def tidy(text):
    """Keep comments; drop only blank lines and trailing blanks."""
    return ''.join(line.rstrip() + '\n' for line in text.split('\n') if line.strip())


def blocks(first, last=None):
    """Blocks first..last of the block library, as text."""
    text = ''
    for n in range(first, (last or first) + 1):
        names = glob.glob(os.path.join(ROOT, 'forth/blocks/%02d-*.fth' % n))
        if len(names) != 1:
            sys.exit('mklib: block %d: found %s (run make -C forth/blocks)' % (n, names))
        text += open(names[0]).read().rstrip('\n') + '\n'
    return text


def without(text, start, end=None):
    """TEXT less the part from START up to END, or START's line."""
    if text.count(start) != 1 or (end and end not in text):
        sys.exit('mklib: the block library has changed: no single %r' % start)
    i = text.index(start)
    j = text.index(end, i) if end else text.index('\n', i) + 1
    return text[:i] + text[j:]


def local(name, portable):
    """A source of this directory, with the lines meant for this library."""
    text, only = '', None
    for line in open(os.path.join(HERE, name)):
        m = re.fullmatch(r'\\ @(mrz80|portable|end)\n', line)
        if m:
            only = None if m[1] == 'end' else m[1]
        elif only in (None, 'portable' if portable else 'mrz80'):
            text += line
    return text


def core(at, packages):
    """The core.  at: package name -> its block number."""
    # Block 1 without the words that load the other blocks
    utils = without(blocks(1) + '\x01', '\\ the block system', '\x01').rstrip('\x01')
    text = blocks(0) + utils + blocks(8) + blocks(64, 98) + (
        '\\ LIB compiles block n of FORTH.LIB, whatever the current volume\n'
        ': LIB ( n -- )  HERE >R  VOL-S @ >R  VOL-U @ >R\n'
        "  0 0 VOLUME  ['] LOADT CATCH  R> R> SWAP VOLUME  THROW\n"
        '  HERE R> - . ." bytes" CR ;\n')
    for name in packages:
        if name != 'help':
            text += ': %s ( -- ) ." %s.. " %d LIB ;\n' % (name, name, at.get(name, 999))
    return text + (
        ': help ( -- )  VOL-S @ >R  VOL-U @ >R\n'
        '  0 0 VOLUME %d LISTT  R> R> SWAP VOLUME ;\n' % at.get('help', 999))


def packages(portable):
    """Name -> source, in the order of the library."""
    p = {
        'see': blocks(21, 24),
        'disasm': blocks(30, 49),
        'editor': blocks(5, 7),
        'screen': blocks(9, 20),
        'timing': local('timing.fth', portable),
    }
    if not portable:
        p['perf'] = blocks(132, 142)
        # Mapping the RAM disk into frame 3 would take away HBIOS and the stacks
        p['mmu'] = without(blocks(25), ': mmu.rdmap')
    p['help'] = local('help.fth', portable)
    return p


def library(clean=strip, portable=False):
    """FORTH.LIB as bytes."""
    at, pack = {}, packages(portable)
    for _ in range(2):              # once to learn the block numbers
        sources = [('core.fth', clean(core(at, pack)))]
        sources += [(name + '.fth', tidy(text) if name == 'help' else clean(text))
                    for name, text in pack.items()]
        lib = mkforthlib.build([(n, t.encode('ascii')) for n, t in sources])
        index = lib[:lib.index(b'\0')].decode('ascii')
        at = {m[1]: int(m[0]) for m in re.findall(r'^\\ +(\d+) +(\w+)\.fth', index, re.M)}
    for name, text in sources:
        for n, line in enumerate(text.split('\n'), 1):
            if len(line) > mkforthlib.MAXLINE:
                sys.exit('mklib: %s:%d: line too long' % (name, n))
    if at.get('core') != 1:
        sys.exit('mklib: the kernel expects the core at block 1')
    return lib


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('-o', default=os.path.join(HERE, 'FORTH.LIB'), metavar='OUT')
    ap.add_argument('--comments', action='store_true')
    ap.add_argument('--portable', action='store_true', help='for a kernel built with MRZ80=0')
    a = ap.parse_args()
    lib = library(tidy if a.comments else strip, a.portable)
    with open(a.o, 'wb') as f:
        f.write(lib)
    print(lib[:lib.index(b'\0')].decode('ascii'), end='')
    print('%s: %d bytes' % (a.o, len(lib)))


if __name__ == '__main__':
    main()
