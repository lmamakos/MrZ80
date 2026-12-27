#!/usr/bin/env python3
"""profile_check.py -- test z80class.fs, the profiler's instruction classes.

Every Z80 encoding of the disassembler's test set (forth/disasm/test/cases.py)
is disassembled and classified in the SSP's Forth under qemu.  The class the
mnemonic calls for is worked out here from its text and must be the same.
Needs: make -C ssp/fw qemu.   Takes a few seconds.
"""
import os
import re
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
TEST = os.path.join(ROOT, "forth/disasm/test")
sys.path[:0] = [os.path.join(ROOT, "tools"), TEST]
import cases                                    # noqa: E402
from qforth import QForth                       # noqa: E402

R, W = 64, 128
CC = ("NZ", "Z", "NC", "C", "PO", "PE", "P", "M")


def expected(text):
    """The class of an instruction, from the disassembler's text for it."""
    op, _, rest = text.partition(" ")
    args = [a.strip() for a in rest.split(",")] if rest else []
    mem = [a.startswith("(") for a in args]
    if op in ("F_NEXT", "F_DOVAR"):
        return 17 + R
    if op == "F_ENTER":
        return 17 + R + W
    if op in ("PUSHIX", "POPIX"):
        return 17
    if op == "RST":
        return 1
    if op == "CALL":
        return 2 if len(args) == 2 else 1
    if op in ("RETI", "RETN"):
        return 3
    if op == "RET":
        return 4 if args else 3
    if op == "DJNZ":
        return 6
    if op in ("JP", "JR"):
        return 6 if len(args) == 2 and args[0] in CC else 5
    if op in ("PUSH", "POP") or (op == "EX" and args[0] == "(SP)"):
        return 7
    if op in ("EX", "EXX"):
        return 10
    if op in ("IN", "OUT"):
        return 15
    if op in ("INI", "IND", "INIR", "INDR"):
        return 15 + W
    if op in ("OUTI", "OUTD", "OTIR", "OTDR"):
        return 15 + R
    if op in ("LDI", "LDD", "LDIR", "LDDR"):
        return 14 + R + W
    if op in ("CPI", "CPD", "CPIR", "CPDR"):
        return 14 + R
    if op == "LD":
        return 9 + W if mem[0] else 8 + R if mem[1] else 10
    if op in ("INC", "DEC"):
        return 11 + (R + W if mem[0] else 0)
    if op in ("ADD", "ADC", "SUB", "SBC", "CP", "NEG", "DAA"):
        return 11 + (R if any(mem) else 0)
    if op in ("AND", "OR", "XOR", "CPL"):
        return 12 + (R if any(mem) else 0)
    if op in ("RRD", "RLD"):
        return 13 + R + W
    if op == "BIT":
        return 13 + (R if any(mem) else 0)
    if op in ("RLCA", "RRCA", "RLA", "RRA"):
        return 13
    if op in ("RLC", "RRC", "RL", "RR", "SLA", "SRA", "SRL", "SLL", "SLI", "SET", "RES"):
        return 13 + (R + W if any(mem) else 0)
    if op in ("NOP", "HALT", "DI", "EI", "IM", "SCF", "CCF"):
        return 16
    return None


def main():
    img = tempfile.NamedTemporaryFile(suffix=".bin", delete=False)
    img.write(cases.image())
    img.close()
    q = QForth(loads=[(img.name, 0x80100000)])
    lines = []
    for path in (os.path.join(TEST, "mecrisp-port.fs"),
                 os.path.join(ROOT, "forth/disasm/z80dis.fth"),
                 os.path.join(HERE, "z80class.fs")):
        for l in open(path):
            l = re.sub(r"\s+\\ .*$", "", l.rstrip())
            if l.strip() and not l.lstrip().startswith("\\"):
                lines.append(l)
    lines.append(": ck ( n first -- ) do cr i 8 * $C000 + dup dz-op drop"
                 " .\" |\" $C000 - $80100000 + @ z80-class . loop ;")
    lines.append("decimal")
    for l in lines:
        text, ok = q.line(l)
        if not ok:
            sys.exit("line failed: %s\n%s" % (l, text))
    slots = cases.slots()
    out = []
    for i in range(0, len(slots), 64):
        text, ok = q.line("%d %d ck" % (min(i + 64, len(slots)), i), timeout=60)
        if not ok:
            sys.exit("cases from %d failed:\n%s" % (i, text[-300:]))
        out += re.findall(r"^(.*)\|(\d+)", text, re.M)
    depth = q.line("depth .")[0]
    q.close()
    os.unlink(img.name)
    if len(out) != len(slots):
        sys.exit("%d results for %d cases" % (len(out), len(slots)))
    bad = 0
    for (name, _), (text, got) in zip(slots, out):
        want = expected(text.strip())
        # ED opcodes with no function: the disassembler prints them as data
        if want is None and name.startswith("ED"):
            want = 16
        if want != int(got):
            bad += 1
            print("%-12s %-24s class %s, expected %s" % (name, text.strip(), got, want))
    if not re.search(r"depth \. 0 ", depth):
        bad += 1
        print("stack not empty: " + depth)
    print("profile_check: %d cases, %d wrong: %s" % (len(out), bad, "FAIL" if bad else "PASS"))
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
