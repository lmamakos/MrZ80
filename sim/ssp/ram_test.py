#!/usr/bin/env python3
"""ram_test.py -- a monitor image made for more SSP RAM than the core has (make -C sim ssp-ram).

The kernel puts its variables at the top of the RAM, so such an image cannot run.  It has
to say so on whichever console the operator enters it, and the watchdog has to let the Z80
go.  The model is the usual one, with 64 KB of RAM.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

import p1a
from p1a import ROOT, Fail, need, simulate

SMALL = os.path.join(ROOT, "sim/ssp/obj_p1a_ram/ssp_p1a_ram")
ROM = os.path.join(ROOT, "ssp/fw/build/mecrisp-ssp-app.hex")
TEXT = "NEEDS A NEWER MrZ80 CORE"


def vdu(work):
    vid, out, err = simulate(work, "vdu", ROM, "", cycles=110_000_000)
    need(vid.count(TEXT) >= 2, "video: %r" % vid[-200:])


def serial(work):
    vid, out, err = simulate(work, "serial", ROM, "", "+OM=1", "+OSDENTER_AT=-1", "+DBG",
                             serial=b"\x1d", cycles=70_000_000, ok=(1,))   # 1: it counts the probe as a bus error
    text = "".join(chr(int(b, 16)) for b in re.findall(r"\[tb-tx @\d+\] byte ([0-9a-f]+)", out))
    need(TEXT in text, "serial: %r" % text[-200:])
    need("WDG_PARK expired" in out, "the Z80 was not let go")


def main():
    subprocess.run(["make", "-C", os.path.join(ROOT, "ssp/fw"), "image"], check=True, stdout=subprocess.DEVNULL)
    work = tempfile.mkdtemp(prefix="ram_test.")
    bad = 0
    p1a.MODEL = SMALL
    with concurrent.futures.ThreadPoolExecutor(2) as ex:
        for f, j in [(f, ex.submit(f, work)) for f in (vdu, serial)]:
            try:
                j.result()
                print("%-6s PASS" % f.__name__)
            except Fail as e:
                bad = 1
                print("%-6s FAIL: %s" % (f.__name__, e))
    print("ram_test: %s   (%s)" % ("FAIL" if bad else "PASS", work))
    return bad


if __name__ == "__main__":
    sys.exit(main())
