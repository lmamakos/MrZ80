#!/usr/bin/env python3
"""ssp_loadable.py -- make one file for OSD "SSP Source File" out of a Forth
source that uses the monitor build's conveniences.

  * `\\ @include <repo-relative file>` lines are expanded in place
  * the masks of register fields (SSP_STATUS_BUSACK) are put in as numbers: the
    monitor defines the address of every register, but not every mask.  Register
    addresses stay names, so the file does not depend on where the registers are
  * comments and blank lines after the leading comment block are dropped
    (the loader reads the file from SDRAM, with the Z80 parked for each block)

usage: ssp_loadable.py SOURCE.fs OUT.fs
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAXLINE = 255                                   # longest line LOADT takes


def expand(path):
    for l in open(path).read().splitlines():
        m = re.match(r"\\ @include\s+(\S+)\s*$", l)
        if m:
            yield from expand(os.path.join(ROOT, m.group(1)))
        else:
            yield l.rstrip()


def build(path):
    regs = {name: name if kind != "field" else "$" + value for value, name, kind in re.findall(
        r"^\$([0-9A-F]+) constant (SSP_[A-Z0-9_]+) \( (\w+)",
        open(os.path.join(ROOT, "ssp/fw/ssp-regs.fs")).read(), re.M)}

    def number(m):
        if m.group(0) not in regs:
            sys.exit("%s: %s is not in ssp-regs.fs" % (path, m.group(0)))
        return regs[m.group(0)]

    out, head = [], True
    for l in expand(path):
        comment = l.lstrip().startswith("\\")
        if head and comment:
            out.append(l)
            continue
        head = False
        l = re.sub(r"\s+\\ .*$", "", l)
        if not l.strip() or comment:
            continue
        l = re.sub(r"\bSSP_[A-Z0-9_]+\b", number, l)
        if len(l) > MAXLINE:
            sys.exit("%s: line too long: %s" % (path, l))
        out.append(l)
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    text = build(sys.argv[1])
    open(sys.argv[2], "w").write(text)
    print("%s: %d lines, %d bytes" % (sys.argv[2], text.count("\n"), len(text)))
