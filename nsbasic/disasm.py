#!/usr/bin/env python3
"""Make a commented source of North Star's FPBASIC, from a disk image of North Star DOS.

    disasm.py IMAGE.NSI [-a fpbasic.ann] [-o build/fpbasic.azm] [--brief]

The disk has each BASIC twice, for the addresses 1000h and 0000h.  Where the two differ by 10h
there is the high byte of an address inside BASIC, and by 1, of one in DOS; so this program knows
which words are addresses, and does not have to guess.  It follows the code from the
entry points and the tables, and takes names, comments and the kinds of data from the annotation
file (its beginning explains the format).  Assembled, the source gives the original bytes.
"""
import argparse
import os
import re
import sys

import mknsbasic

BASE = 0x1000
HERE = os.path.dirname(os.path.abspath(__file__))
R8 = 'b c d e h l (hl) a'.split()
RP = 'bc de hl sp'.split()
CC = 'nz z nc c po pe p m'.split()
ALU = ['add     a,', 'adc     a,', 'sub     ', 'sbc     a,', 'and     ', 'xor     ', 'or      ', 'cp      ']
NOT_TOKENS = 0x173B, 0x2719, 0x32CC, 0x3543, 0x3C0C     # CP with a number that looks like a token
ONE = {0x00: 'nop', 0x07: 'rlca', 0x0F: 'rrca', 0x17: 'rla', 0x1F: 'rra', 0x27: 'daa', 0x2F: 'cpl', 0x37: 'scf',
       0x3F: 'ccf', 0x76: 'halt', 0xC9: 'ret', 0xE3: 'ex      (sp),hl', 0xE9: 'jp      (hl)', 0xEB: 'ex      de,hl',
       0xF3: 'di', 0xF9: 'ld      sp,hl', 0xFB: 'ei', 0x02: 'ld      (bc),a', 0x0A: 'ld      a,(bc)',
       0x12: 'ld      (de),a', 0x1A: 'ld      a,(de)'}


def decode(op):
    """The text of an 8080 instruction, with @ for its operand, and its length."""
    x, y, z = op >> 6, op >> 3 & 7, op & 7
    if op in ONE:
        return ONE[op], 1
    if x == 1:
        return 'ld      %s,%s' % (R8[y], R8[z]), 1
    if x == 2:
        return ALU[y] + R8[z], 1
    if x == 0:
        rp = RP[y >> 1]
        if z == 1:
            return ('add     hl,%s' % rp, 1) if y & 1 else ('ld      %s,@' % rp, 3)
        if z == 2 and y > 3:
            return ['ld      (@),hl', 'ld      hl,(@)', 'ld      (@),a', 'ld      a,(@)'][y - 4], 3
        if z == 3:
            return ('dec     ' if y & 1 else 'inc     ') + rp, 1
        if z in (4, 5):
            return ('inc     ' if z == 4 else 'dec     ') + R8[y], 1
        if z == 6:
            return 'ld      %s,@' % R8[y], 2
    if x == 3:
        qq = ['bc', 'de', 'hl', 'af'][y >> 1]
        if z == 0:
            return 'ret     ' + CC[y], 1
        if z == 1 and not y & 1:
            return 'pop     ' + qq, 1
        if z == 2:
            return 'jp      %s,@' % CC[y], 3
        if op == 0xC3:
            return 'jp      @', 3
        if op == 0xCD:
            return 'call    @', 3
        if op in (0xD3, 0xDB):
            return ('out     (@),a' if op == 0xD3 else 'in      a,(@)'), 2
        if z == 4:
            return 'call    %s,@' % CC[y], 3
        if z == 5 and not y & 1:
            return 'push    ' + qq, 1
        if z == 6:
            return ALU[y] + '@', 2
        if z == 7:
            return 'rst     %02Xh' % (op & 0x38), 1
    raise ValueError('%02X is not an 8080 instruction' % op)


def h16(v):
    return ('0%04Xh' if v >= 0xA000 else '%04Xh') % v


def h8(v):
    return ('0%02Xh' if v >= 0xA0 else '%02Xh') % v


class Notes:
    """The annotation file."""

    def __init__(self, path):
        self.label, self.line, self.block, self.data, self.code = {}, {}, {}, [], []
        self.equ, self.value, self.size = {}, {}, {}
        self.switch, self.alt = {}, {}                  # conditional assembly
        head, alt = [], None
        with open(path) as h:
            for n, s in enumerate(h, 1):
                s = s.rstrip()
                if s.startswith('##') or not s:
                    continue
                try:
                    if s.startswith('|'):                       # a line of the alternative code
                        alt.append(s[1:].removeprefix(' '))
                    elif m := re.match(r'switch (\w+) (.*)$', s):
                        self.switch[m[1]] = m[2]
                    elif m := re.match(r'alt (\w{4})-(\w{4}) (\w+)$', s):
                        if m[3] not in self.switch:
                            raise ValueError('no such switch')
                        alt = []
                        self.alt[int(m[1], 16)] = int(m[2], 16), m[3], alt
                    elif s.startswith(';'):                     # text above the next label
                        head.append(s[1:].removeprefix(' '))
                    elif m := re.match(r'(\w{4}) ([A-Z]\w*)(?:\s+(.*))?$', s):
                        where = int(m[1], 16)
                        if m[2] in self.label.values():
                            raise ValueError('second ' + m[2])
                        self.label[where] = m[2]
                        if m[3]:
                            self.line[where] = m[3]
                        if head:
                            self.block[where], head = head, []
                    elif m := re.match(r'  (\w{4}) (.*)$', s):
                        if int(m[1], 16) in self.line:
                            raise ValueError('second comment for this address')
                        self.line[int(m[1], 16)] = m[2]
                        if head:
                            self.block[int(m[1], 16)], head = head, []
                    elif m := re.match(r'data (\w{4})-(\w{4}) (\w+)$', s):
                        self.data.append((int(m[1], 16), int(m[2], 16), m[3]))
                    elif m := re.match(r'code ([\w ]+)$', s):
                        self.code += [int(v, 16) for v in m[1].split()]
                    elif m := re.match(r'equ (\w{4}) (\w+)(?:\s+(.*))?$', s):
                        self.equ[int(m[1], 16)] = m[2], m[3] or ''
                        if head:                            # the text at the top
                            self.block[None], head = head, []
                    elif m := re.match(r'var (\w{4}) (\d+) (\w+)(?:\s+(.*))?$', s):
                        v = int(m[1], 16)
                        self.label[v], self.size[v] = m[3], int(m[2])
                        self.line[v] = m[4] or ''
                        if head:
                            self.block[v], head = head, []
                    elif m := re.match(r'value (\w{4}) (.+)$', s):  # operand of the instruction there
                        self.value[int(m[1], 16)] = m[2]
                    else:
                        raise ValueError('what is this?')
                except ValueError as e:
                    sys.exit('%s:%d: %s: %s' % (path, n, e, s))


class Program:
    def __init__(self, at1000, at0000, notes):
        self.end = (at1000[6] | at1000[7] << 8) - BASE
        self.b, self.n = at1000[:self.end], notes
        d = [(x - y) & 255 for x, y in zip(self.b, at0000)]
        self.inner = {i - 1 for i, v in enumerate(d) if v == 0x10}      # words that are addresses in BASIC
        self.dos = {i - 1 for i, v in enumerate(d) if v == 1}           #   and in DOS
        self.kind = {}                                  # offset: (kind, length) of data
        for lo, hi, k in notes.data:
            for i in range(lo - BASE, hi - BASE):
                self.kind[i] = k
        self.ins = {}
        self.trace([0, 4, 0x14] + [v - BASE for v in notes.code] +
                   [self.word(p) - BASE for p in self.inner if self.kind.get(p) in ('jumps', 'ops')])
        self.xref = {}
        for p in sorted(self.ins):
            if self.ins[p][1] == 3 and p + 1 in self.inner:
                self.xref.setdefault(self.word(p + 1), []).append(p + BASE)
        for p in self.inner:
            if p in self.kind:
                self.xref.setdefault(self.word(p), []).append(p + BASE)

    def word(self, p):
        return self.b[p] | self.b[p + 1] << 8

    def trace(self, todo):
        while todo:
            p = todo.pop()
            while 0 <= p < self.end and p not in self.ins:
                if self.kind.get(p) == 'space':         # code that BASIC makes when it runs
                    break
                if p in self.kind:
                    sys.exit('code runs into data at %04X' % (p + BASE))
                op = self.b[p]
                text, n = decode(op)
                self.ins[p] = text, n
                if n == 3 and p + 1 in self.inner and (op in (0xC3, 0xCD) or op & 0xC7 in (0xC2, 0xC4)):
                    todo.append(self.word(p + 1) - BASE)
                if op in (0xC3, 0xC9, 0xE9):
                    break
                p += n

    def name(self, v):
        """v as a label, or as one plus a few bytes."""
        self.used.add(v)
        if v in self.n.label:
            return self.n.label[v]
        q = v - BASE
        if q in self.ins or q in self.item or q == self.end:
            return self.local.setdefault(v, 'L%04X' % v)
        for back in range(1, 64):                       # inside an instruction or a table
            if q - back in self.ins or q - back in self.item:
                last = back == self.digits // 2 and (self.kind.get(q - back) == 'num' or
                                                     self.n.size.get(v - back) == back + 1)
                return '%s+%s' % (self.name(v - back), 'LAST' if last else back)
        sys.exit('no name for %04X' % v)

    def operand(self, p, n):
        if p + BASE in self.n.value:
            return self.n.value[p + BASE]
        if n == 2:
            v = self.b[p + 1]
            return "'%c'" % v if self.b[p] == 0xFE and 33 <= v < 127 and v != 0x27 else h8(v)
        v = self.word(p + 1)
        if p + 1 in self.inner:
            return self.name(v)
        if p + 1 in self.dos and v in self.n.equ:
            return self.n.equ[v][0]
        return h16(v)

    def tokens(self):
        """The keywords by their tokens, to explain comparisons with one."""
        self.token, t = {}, 0
        for i in sorted(i for i, k in self.kind.items() if k == 'keys'):
            if self.b[i] & 0x80:
                t = self.b[i]
                first = t not in self.token             # some have a second spelling: => and =<
                self.token.setdefault(t, '')
            elif first:
                self.token[t] += chr(self.b[i])

    def items(self):
        """Cut the data into lines: {offset: length}."""
        self.item, p = {}, 0
        lab = set(self.n.label) | set(self.n.line) | set(self.n.block)
        while p < self.end:
            if p in self.ins:
                p += self.ins[p][1]
                continue
            k = self.kind.get(p)
            n = 1
            if k is None or k == 'bytes':
                while n < 8 and p + n < self.end and self.kind.get(p + n) == k and p + n not in self.ins \
                        and p + n + BASE not in lab and p + n not in self.inner:
                    n += 1
            elif k in ('words', 'jumps'):
                n = 2
            elif k == 'text':                           # ends with a quote
                while self.b[p + n - 1] != 0x22 and self.kind.get(p + n) == k and p + n + BASE not in self.xref:
                    n += 1
            elif k == 'keys':                           # token, name
                while p + n < self.end and self.b[p + n] < 0x80:
                    n += 1
            elif k == 'ops':                            # priority, address
                n = 3
            elif k == 'num':
                n = self.digits // 2 + 1
            elif k == 'space':
                n = self.n.size.get(p + BASE, 0)
                while not n or self.kind.get(p + n) == k and p + n + BASE not in lab and p + n + BASE not in self.xref:
                    n += 1
            self.item[p] = n
            p += n

    def datum(self, p, n):
        k, b = self.kind.get(p), self.b[p:p + self.item[p]]
        if k == 'space':
            assert not any(b)
            return 'ds      %d' % n
        if k in ('words', 'jumps'):
            return 'dw      ' + (self.name(self.word(p)) if p in self.inner else
                                 self.n.equ[self.word(p)][0] if p in self.dos else h16(self.word(p)))
        if k == 'ops':
            return 'db      %d\n        dw      %s' % (b[0], self.name(self.word(p + 1)) if p + 1 in self.inner else '0')
        out, i = [], 0
        while i < n:
            j = i
            while k in ('text', 'keys') and j < n and 32 <= b[j] < 127 and b[j] not in (0x22, 0x27):
                j += 1
            if j > i:
                out.append("'%s'" % b[i:j].decode())
                i = j
            else:
                out.append("'\"'" if b[i] == 0x22 and k in ('text', 'keys') else h8(b[i]))
                i += 1
        return 'db      ' + ','.join(out)

    def number(self, p):
        """The value of a floating point constant that ends at p."""
        b = self.b[p - self.digits // 2:p + 1]
        if b[-1] & 127 == 0:
            return '0'
        s = ('-' if b[-1] & 128 else '') + '.' + b[:-1].hex() + 'E%d' % ((b[-1] & 127) - 64)
        return '%.*g' % (self.digits, float(s))

    def source(self, digits, brief=False):
        self.digits = digits
        self.items()
        self.tokens()
        self.used, self.local = set(), {}
        wrong = [v for v in {*self.n.label, *self.n.line, *self.n.block, *self.n.value, *self.n.alt,
                              *(end for end, _, _ in self.n.alt.values())} - {None}
                 if v - BASE not in self.ins and v - BASE not in self.item and v - BASE != self.end]
        wrong += [v for v in self.n.value if self.ins.get(v - BASE, ('', 1))[1] == 1]    # no operand
        if wrong:
            sys.exit('annotations inside an instruction: ' + ' '.join('%04X' % v for v in sorted(wrong)))
        self.listing(brief)                             # finds out which labels are used
        last, n, names = '', 0, set(self.n.label.values())
        for v in range(BASE, BASE + self.end):          # a label without a name gets the one before + number
            if v in self.n.label:
                last, n = self.n.label[v].rstrip('0123456789')[:5], 0
            elif v in self.used:
                while True:
                    n += 1
                    if '%s%d' % (last, n) not in names:
                        break
                self.local[v] = '%s%d' % (last, n)
                names.add(self.local[v])
        return self.listing(brief)

    def listing(self, brief):
        out = ['; ' + s if s else ';' for s in self.n.block.get(None, [])]
        out += ['', '        .z80', '        aseg', '',
                'ORIGIN  equ     1000h', 'DOS     equ     0100h',
                'LAST    equ     %d'.ljust(41) % (self.digits // 2) + '; from the first byte of a number to the last', '']
        for nm, c in self.n.switch.items():
            out += ['        ifndef  ' + nm, ('%-8sequ     0' % nm).ljust(40) + '; ' + c, '        endif']
        if self.n.switch:
            out.append('')
        for v, (nm, c) in sorted(self.n.equ.items()):
            out.append(('%-8sequ     DOS+%s' % (nm, h8(v - 0x100))).ljust(40) + ('; ' + c if c else ''))
        out += ['', '        org     ORIGIN', '']
        p, close = 0, None
        self.unnamed = []
        while p < self.end:
            v = p + BASE
            if v == close:
                out.append('        endif')
                close = None
            if v in self.n.block:
                out += [''] + ['; ' + s if s else ';' for s in self.n.block[v]]
            if v in self.n.alt and not brief:
                assert close is None
                close, switch, text = self.n.alt[v]
                out += ['        if      ' + switch] + text + ['        else']
            lab = self.n.label.get(v) or (self.name(v) if v in self.used else '')
            if lab and v not in self.n.label:
                self.unnamed.append(v)
            if p in self.ins:
                t, n = self.ins[p]
                t = t.replace('@', self.operand(p, n)) if n > 1 else t
            else:
                n = self.item[p]
                t = self.datum(p, n)
            c = self.n.line.get(v, '')
            if not c and p in self.ins and self.b[p] == 0xFE and v not in NOT_TOKENS:
                c = self.token.get(self.b[p + 1], '')
            if not c and self.kind.get(p) == 'num':
                c = self.number(p + n - 1)
            if brief:
                x = self.xref.get(v, [])
                out.append('%04X %s' % (v, (lab + ':' if lab else '') + (' <' + ','.join('%04X' % q for q in x[:5]) + '>' if x else ''))
                           + ' ' + re.sub(' +', ' ', t) + ('  ;' + c if c else ''))
            else:
                if len(lab) > 6 or lab and '\n' in t:
                    out.append(lab + ':')
                    lab = ''
                s = ((lab + ':' if lab else '').ljust(8) + t)
                if c:
                    first, nl, s = s.rpartition('\n')
                    s = first + nl + (s.ljust(40) if len(s) < 40 else s + '  ') + '; ' + c
                out.append(s)
            p += n
        out += [self.name(self.end + BASE) + ':', '', '        end']
        return '\n'.join(out) + '\n'


def load(image, name, notes):
    with open(image, 'rb') as h:
        f = mknsbasic.directory(h.read())
    return Program(f[name], f['-' + name], notes)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('image')
    ap.add_argument('-a', '--annotations', default=os.path.join(HERE, 'fpbasic.ann'))
    ap.add_argument('-o', '--out', default=os.path.join(HERE, 'build', 'fpbasic.azm'))
    ap.add_argument('--brief', action='store_true', help='a compact listing with addresses and references')
    ap.add_argument('--compare', nargs=2, metavar='BIN', help='only compare: the program for 1000h and for 0000h')
    a = ap.parse_args()
    if a.compare:
        with open(a.image, 'rb') as h:
            f = mknsbasic.directory(h.read())
        end = (f['FPBASIC'][6] | f['FPBASIC'][7] << 8) - BASE
        for name, path in zip(('FPBASIC', '-FPBASIC'), a.compare):
            with open(path, 'rb') as h:
                same = h.read() == f[name][:end]
            print('%s: %d bytes, %s %s' % (path, end, 'identical with' if same else 'DIFFERENT from', name))
            if not same:
                sys.exit(1)
        return
    p = load(a.image, 'FPBASIC', Notes(a.annotations))
    text = p.source(8, a.brief)
    with open(a.out, 'w') as h:
        h.write(text)
    code = sum(n for _, n in p.ins.values())
    unknown = [i for i in range(p.end) if i not in p.kind and not any(i - k in p.ins and p.ins[i - k][1] > k for k in range(3))]
    print('%s: %d instructions (%d bytes), %d bytes of data, %d of unknown kind; %d labels, %d of them only numbered'
          % (a.out, len(p.ins), code, len(p.kind), len(unknown), len(p.xref), len(p.unnamed)))
    if unknown:
        r = [i for i in unknown if i - 1 not in unknown]
        print('unknown from:', ' '.join('%04X' % (i + BASE) for i in r[:40]))
        print('addresses in there:', len([i for i in unknown if i in p.inner]))


if __name__ == '__main__':
    main()
