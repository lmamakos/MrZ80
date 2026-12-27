#!/usr/bin/env python3
"""live_test.py -- the monitor beside a running Z80, on the SSP's RTL (p1a model).

usage: sim/ssp/live_test.py [SCENARIO...]    (make -C sim ssp-live)
    enter  Enter SSP Monitor on the video terminal: the Z80 goes on at once, keeps its serial
           port, and the commands work; STOP, S, RUN, G
    hooks  breakpoint hooks served at the monitor's prompt and at the Forth prompt
    break  a breakpoint reported while the operator is doing nothing
    esc    the serial escape while the monitor is on the video terminal
    serial Enter SSP Monitor on the serial port parks the Z80
    error  a hook word that ends in QUIT
    load   a source file loaded beside the running Z80
    manual the examples of doc/SSP_MANUAL.md: its ```forth blocks, loaded as one file and used
Each takes a few seconds; at most four run at the same time.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "sim/ssp"))
import p1a                                      # noqa: E402
from p1a import need, simulate                  # noqa: E402

ROM = os.path.join(ROOT, "ssp/fw/build/mecrisp-ssp-app.hex")
END = ": fin 69 emit 78 emit 68 emit ; fin\r"       # prints END, which the input does not hold
FIN = r"fin END"
WAIT = ": ms 1000 * SSP_TICK_US @ begin pause SSP_TICK_US @ over - 2 pick u> until 2drop ;\r"
PARKED = "SSP_STATUS @ 1 and ."                  # STATUS.BUSACK


def enter(work, rom):
    keys = "E 0 4\rR\rMAP\rSTOP\rS\rRUN\rF\r%s\r%smon\rSTOP\rG\r" % (PARKED, WAIT)
    vid, out, err = simulate(work, "enter", rom, keys, "+DBG", "+RXAT=1500000", serial=b"hello",
                             cycles=15_000_000)
    need("Z80 RUNNING (STOP PARKS IT)" in vid, "banner: " + vid[:200])
    at = int(re.search(r"\[p1a-vdu @(\d+)\] OSD enter", out).group(1))
    free = min(int(c) for c, v in re.findall(r"\[p1a-ctrl @(\d+)\] CTRL <= ([0-9a-f]+)", out)
               if int(c) > at and not int(v, 16) & 2)
    for pat in (r"0000: C3 00 01 03", r"PC=0100 SP=FFFE", r"F3  page", r"STOPPED PC=0100",
                r"0100: C3 00 01 .. AF=", r"RUN *[\r\n]+Z80 RUNNING", r"and \. 0  ok"):
        need(re.search(pat, vid), "no /%s/ in %s" % (pat, vid[-900:]))
    need("NOT PARKED" not in vid and not re.search(r"^\r?\?", vid, re.M), "refused: " + vid[-500:])
    need(re.search(r"guest_rx=5\b", err), "serial input: " + err[-200:])
    need(out.count("show -> 0") == 1, "G did not give the screen back")
    return "Z80 parked for %.1f us at entry" % ((free - at) / 50)


def hooks(work, rom):
    keys = ("F\rdecimal 0 variable hits : tally 2drop 2drop drop 1 hits +! ;\r" + WAIT
            + "mon\rB 0 100 tally\rF\r5 ms hits @ . 5 ms hits @ .\rmon\r"
            + "MAP\rF\r5 ms hits @ .\rmon\rBC 0\rF\r%s\r" % PARKED + END)
    vid, out, err = simulate(work, "hooks", rom, keys, until=FIN)
    n = [int(x) for x in re.findall(r"hits @ \. 5 ms hits @ \. (\d+) (\d+)", vid)[0]]
    n += [int(x) for x in re.findall(r"\n\r?5 ms hits @ \. (\d+)  ok", vid)]
    need(len(n) == 3 and 50 < n[0] < n[1] < n[2], "hits %s: %s" % (n, vid[-600:]))
    need("and . 0  ok" in vid, "parked afterwards: " + vid[-300:])
    return "%.0f us a hit" % (5000 / (n[1] - n[0]))


def brk(work, rom):
    # the Z80 stops at 0600 by itself: nothing is typed after RUN until the report
    keys = "STOP\rR PC 603\rB 1 600\rRUN\r"
    vid, out, err = simulate(work, "break", rom, keys, until=r"BREAK.*PC=0600\s+\.$")
    need(re.search(r"Z80 RUNNING *[\r\n]+\.[\r\n]+BREAK 1 X @EEFC600 PC=0600", vid), vid[-300:])
    return ""


def esc(work, rom):
    vid, out, err = simulate(work, "esc", rom, "E 0 4\r", "+OM=1", "+RXAT=5000000", "+PAUSE=300000",
                             serial=b"ab\x1d\x01\x01E 0 4\r", cycles=8_500_000)
    need("Z80 RUNNING" in vid, "video: " + vid[-200:])
    need("MrZ80 SSP MONITOR" in out and "RUNNING" not in out and "0000: C3" in out,
         "serial: " + out[-300:])
    need(re.search(r"guest_rx=2\b", err), "serial input: " + err[-200:])
    return ""


def serial(work, rom):
    vid, out, err = simulate(work, "serial", rom, "", "+OSDVID=0", "+RXAT=2000000",
                             serial=b"R\rG\r", cycles=5_000_000)
    need("MrZ80 SSP MONITOR" in out and "RUNNING" not in out and "PC=0100" in out, out[-300:])
    return ""


def error(work, rom):
    keys = ("F\rdecimal 0 variable hits : tally 2drop 2drop drop 1 hits +! ;\r"
            ": bad 2drop 2drop drop quit ;\r" + WAIT + "mon\rB 0 100 bad\r1 .\rmon\rBC 0\r"
            "B 0 100 tally\rRUN\rF\r5 ms hits @ .\r" + END)
    vid, out, err = simulate(work, "error", rom, keys, until=FIN)
    need(vid.count("TASK STOPPED") == 1 and "BREAK 0 X @EEFC100" in vid, "no message: " + vid[-400:])
    n = re.findall(r"5 ms hits @ \. (\d+)  ok", vid)
    need(n and int(n[0]) > 20, "hooks dead afterwards: " + vid[-400:])
    return ""


def load(work, rom):
    text = b": sq dup * ;\n\\ " + b"-" * 200 + b"\n" + b"\\ a line of a comment\n" * 60 + b"12 sq .\n"
    path = os.path.join(work, "src.hex")
    with open(path, "w") as h:
        h.write("\n".join("%02x" % b for b in text) + "\n")
    vid, out, err = simulate(work, "load", rom, "F\r0 loadt\r%s\r" % PARKED + END, "+DBG",
                             "+FILE=" + path, "+FILE_LEN=%d" % len(text), "+FILE_AT=1100000", until=FIN)
    need("144" in vid and "and . 0  ok" in vid, vid[-300:])
    # how long each park lasted
    t, up = [], None
    for c, v in re.findall(r"\[p1a-ctrl @(\d+)\] CTRL <= ([0-9a-f]+)", out):
        if int(v, 16) & 2:
            up = up or int(c)
        elif up:
            t.append((int(c) - up) / 50)
            up = None
    need(t and max(t) < 400, "parks of %s us" % sorted(t)[-3:])
    return "%d parks, the longest %.0f us" % (len(t), max(t))


def manual(work, rom):
    text = "\n".join(re.findall(r"^```forth\n(.*?)^```", open(os.path.join(ROOT, "doc/SSP_MANUAL.md")).read(),
                                re.M | re.S)).encode()
    path = os.path.join(work, "manual.hex")
    with open(path, "w") as h:
        h.write("\n".join("%02x" % b for b in text) + "\n")
    keys = ("F\r0 loadt\r5 7 + .\rmon\rSTOP\rD 1234\r4\r.\rR PC 600\rR BC 1202\r"
            "B 0 600 TALLY\rB 1 603 BDOS-CALL\rB 2 1235 W STOP-ON-5\rRUN\rF\r"
            "5 ms hits @ . $600 zw@ . calls.\r$1234 watch 30 ms w-count @ .\r5 $1234 gc! .\r"
            "30 ms w-count @ .\rz-op @ .\rwatcher idle\r" + END)
    vid, out, err = simulate(work, "manual", rom, keys, "+FILE=" + path, "+FILE_LEN=%d" % len(text),
                             "+FILE_AT=1100000", until=FIN + ".*PC=0606", cycles=250_000_000)
    need("not found" not in vid and "STOPPED IN" not in vid and "12  ok." in vid, "load: " + vid[:900])
    hits = re.search(r"calls\. (\d+) %d *[\r\n]+2 : (\d+)" % 0x343A, vid)
    need(hits and int(hits.group(1)) > 5 and abs(int(hits.group(1)) - int(hits.group(2))) < 3,
         "hooks: " + vid[-900:])
    need(re.search(r"w-count @ \. 1  ok", vid) and re.search(r"w-count @ \. 2  ok", vid), "watch: " + vid[-600:])
    need(re.search(r"BREAK 2 W @[0-9A-F]+ BY 0603 PC=0606", vid) and "z-op @ . 1 " in vid, "stop: " + vid[-600:])
    return "%s hits" % hits.group(1)


ALL = dict(enter=enter, hooks=hooks, esc=esc, serial=serial, error=error, load=load, manual=manual)
ALL["break"] = brk


def main():
    if not os.path.exists(p1a.MODEL):
        sys.exit("model missing -- run: make -C sim p1a")
    subprocess.run(["make", "-C", os.path.join(ROOT, "ssp/fw"), "image"], check=True,
                   stdout=subprocess.DEVNULL)
    work = os.environ.get("WORK") or tempfile.mkdtemp(prefix="live_test.")
    bad = 0
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        jobs = {n: ex.submit(ALL[n], work, ROM) for n in sys.argv[1:] or ALL}
        for n, j in jobs.items():
            try:
                print("%-6s PASS  %s" % (n, j.result()))
            except Exception as e:                      # noqa: BLE001
                bad += 1
                print("%-6s FAIL: %s" % (n, e))
    print("live_test: %s   (%s)" % ("FAIL" if bad else "PASS", work))
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
