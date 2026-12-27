"""p1a.py -- running the p1a model (the real ssp_top, a model of the Z80 and of the
SSP's video terminal) from a Python test.  See p1a_sim_top.v for the plusargs."""
import os
import re
import subprocess
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MODEL = os.path.join(ROOT, "sim/ssp/obj_p1a/ssp_p1a")
KEYGAP = 60000                                  # clocks from one key to the next


class Fail(Exception):
    pass


def screen(data):
    """What a terminal shows after data (only the sequences the profiler uses)."""
    rows, r, c = [[" "] * 80 for _ in range(25)], 0, 0
    for m in re.finditer(r"\x1b\[(\??)([0-9;]*)([A-Za-z])|(.)", data, re.S):
        _, arg, cmd, ch = m.groups()
        if cmd == "H":
            r, c = (int(arg or 1) - 1), 0
        elif cmd == "J":
            rows = [[" "] * 80 for _ in range(25)]
        elif cmd == "K":
            rows[r][c:] = [" "] * (80 - c)
        elif ch == "\r":
            c = 0
        elif ch == "\n":
            if r == 24:
                rows = rows[1:] + [[" "] * 80]
            else:
                r += 1
        elif ch and ch >= " ":
            if c > 79:
                raise Fail("the screen is written past column 80")
            rows[r][c] = ch
            c += 1
    return ["".join(x).rstrip() for x in rows]


def simulate(work, tag, rom, keys, *plus, serial=b"", cycles=40_000_000, until=None, ok=(0, 3, -15)):
    base = os.path.join(work, tag)
    with open(base + ".keys", "w") as f:
        f.write("\n".join("%02x" % ord(c) for c in keys) + "\n")
    args = ["stdbuf", "-oL", MODEL, "+ROM=" + rom, "+VDU=" + base + ".vdu", "+KEYS=" + base + ".keys",
            "+ECHO=0",
            "+MAXCYCLES=%d" % cycles, "+IDLE=1000000000"] + list(plus)
    if not any(p.startswith("+KEYS_GAP") for p in plus):
        args.append("+KEYS_GAP=%d" % KEYGAP)
    if not any(p.startswith("+KEYS_AT") for p in plus):
        args.append("+KEYS_AT=2000000")
    if not any(p.startswith("+OSDVID") for p in plus):
        args.append("+OSDVID=1")
    if not any(p.startswith("+OSDENTER") for p in plus):
        args.append("+OSDENTER_AT=1000000")
    if not any(p.startswith("+OM") for p in plus):
        args.append("+OM=0")
    open(base + ".vdu", "w").close()
    with open(base + ".in", "wb") as f:
        f.write(serial)
    with open(base + ".in") as i, open(base + ".out", "w") as o, open(base + ".err", "w") as e:
        p = subprocess.Popen(args, cwd=ROOT, stdin=i, stdout=o, stderr=e)
        while p.poll() is None:
            time.sleep(0.2)
            if until and re.search(until, video(base), re.S):
                p.terminate()                   # seen enough
                p.wait()
                break
    out, err = (open(base + x, encoding="latin1", newline="").read() for x in (".out", ".err"))
    if p.returncode not in ok:
        raise Fail("the model stopped with %d: %s" % (p.returncode, err[-200:]))
    return video(base), out, err


def video(base):
    vid = open(base + ".vdu", encoding="latin1", newline="").read()
    return re.sub(r"\x1b\[[0-9;]*m", "", vid)


def need(cond, what):
    if not cond:
        raise Fail(what)
