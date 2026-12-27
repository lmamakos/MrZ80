#!/usr/bin/env python3
"""profile_test.py -- the profiler (ssp/fw/apps/profile.fs) on the SSP's RTL.

Runs the monitor with the profiler compiled into a test image on the p1a model
(real ssp_top, a model of the Z80 and of the SSP's video terminal), entered from
the OSD on the video terminal.  The Z80 model runs the loop at $0600,
    LD A,(1234)   LD (1235),A   JP 0600
of 25, 25 and 15 clocks (measured in the model), so the instruction counts must be equal
and the time samples 38.5, 38.5 and 23.1 %.

usage: sim/ssp/profile_test.py [SCENARIO...]    (make -C sim ssp-profile)
    run    PROFILE and its keys; the SSP keeps the screen and the Z80 keeps running
    back   sampling behind the prompts, the listings and the Z80's own console; PROF-OFF
    arm    PROF-ARM with BP-PROF-START and BP-PROF-STOP
    break  an ordinary breakpoint closes the view and is reported; RUN goes on sampling
    esc    the Z80 gets its serial input; the escape there closes the view
    osd    Enter SSP Monitor takes the view to the video terminal; the Z80 runs on
    range  PROF-RANGE
    halt   a halted Z80 is seen as such; the totals of conditional instructions
    room   the real file compiles into RAM, or into ROM if that is chosen, and leaves room; without
           the room it is refused (emulator, seconds)
    again  loading the file when the profiler is there already is refused; no counts yet
    reset  all of it on the serial port; after a Reset SSP the words are there, the counts not
    load   the real file, compiled by the monitor's loader and run.  Only when named: it is
           some ten seconds of simulated time, about ten minutes
The scenarios run at the same time, at most three together.
"""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path[:0] = [os.path.join(ROOT, "tools"), os.path.join(ROOT, "sim/ssp")]
import ssp_image                                # noqa: E402
import ssp_loadable                             # noqa: E402
from p1a import MODEL, Fail, need, screen, simulate   # noqa: E402

SOURCE = os.path.join(ROOT, "ssp/fw/apps/profile.fs")
DUMPED = r"prof-dump.* ok\."
WAIT = ": ms 1000 * SSP_TICK_US @ begin pause SSP_TICK_US @ over - 2 pick u> until 2drop ;\r"


def parks(out):
    """How long the Z80 was parked each time, in us, longest first"""
    t, up = [], None
    for c, v in re.findall(r"\[p1a-ctrl @(\d+)\] CTRL <= ([0-9a-f]+)", out):
        if int(v, 16) & 2:
            up = up or int(c)
        elif up:
            t.append((int(c) - up) / 50)
            up = None
    return sorted(t, reverse=True)


def dump(text):
    """{logical address: (time, instructions, not followed, bytes, class)}"""
    out = {}
    for m in re.finditer(r"^\r?([0-9A-F]{4}) [0-9A-F]{7} +(\d+) +(\d+) +(\d+) ([0-9A-F]{8}) +(\d+)\r?$",
                         text, re.M):
        a, t, n, j, b, c = m.groups()
        out[int(a, 16)] = (int(t), int(n), int(j), b, int(c))
    return out


def emulate(work, tag, lines):
    """Type lines at the kernel in the emulator; the lines of its output."""
    src = os.path.join(work, tag)
    with open(src + ".src", "w") as f:
        f.write("\r".join(["compiletoflash"] + lines) + "\r")
    r = subprocess.run([ssp_image.EMU, ssp_image.KERNEL, src + ".src", src + ".bin"],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=100)
    need(r.returncode == 0, "emulator: %s" % r.stderr[-200:])
    return r.stdout.decode("latin1").replace("\r", "").strip().split("\n")


def share(d, i):
    total = sum(v[i] for v in d.values())
    return {a: 100.0 * v[i] / total for a, v in d.items()} if total else {}


def check_loop(d, sd=4):
    """Shares within sd standard deviations"""
    need(set(d) == {0x600, 0x603, 0x606}, "addresses %s" % [hex(a) for a in d])
    need([d[a][3][:6] for a in sorted(d)] == ["3A3412", "323512", "C30006"], "bytes %s" % d)
    need([d[a][4] for a in sorted(d)] == [72, 137, 5], "classes %s" % d)
    need(d[0x600][2] == 0 and d[0x603][2] == 0 and d[0x606][2] == d[0x606][1],
         "jumps %s" % d)
    t, n = share(d, 0), share(d, 1)
    nt, ni = (sum(v[i] for v in d.values()) for i in (0, 1))
    need(nt > 200 and ni > 500, "only %d and %d samples" % (nt, ni))
    tol = sd * 49 / nt ** 0.5
    for a, want in ((0x600, 38.5), (0x603, 38.5), (0x606, 23.1)):
        need(abs(t[a] - want) < tol, "time of %04X: %.1f %%, not %.1f" % (a, t[a], want))
        need(abs(n[a] - 33.3) < sd * 47 / ni ** 0.5, "instructions of %04X: %.1f %%" % (a, n[a]))


def scenario(name, work, rom, rom0):
    f = "STOP\rR PC 600\rF\r"
    if name == "run":
        vid, out, err = simulate(work, name, rom, f + "profile\r" + "x" * 50 + "it" + "x" * 50 + "pxp" + "q"
                                 + "prof-dump\r", "+DBG", "+RXAT=6000000", serial=b"hello", until=DUMPED)
        need("[p1a-vdu" in out and out.count("show -> 1") == 1 and "show -> 0" not in out,
             "the SSP did not keep the screen")
        need("PAUSED" in vid, "P did not pause")
        check_loop(dump(vid))
        i = vid.index("THE SAMPLING GOES ON")
        p = parks(out)                          # the longest is the STOP
        need(len(p) > 3 and p[1] < 400, "parks of %s us" % p[:4])
        s = screen(vid[:i])
        return "\n".join(s + ["parks: %d, longest %s us" % (len(p) - 1, p[1:4])])
    if name == "arm":
        vid, out, err = simulate(work, name, rom, "B 0 600 bp-prof-start\rB 1 606 bp-prof-stop\r" + f
                                 + "prof-arm prof-view\r" + "x" * 40 + "q" + "prof-dump\r", until=DUMPED)
        d = dump(vid)
        need(set(d) == {0x600, 0x603}, "addresses %s" % d)
        need(d[0x600][1] > 20 and d[0x600][1] == d[0x603][1] or abs(d[0x600][1] - d[0x603][1]) < 3,
             "counts %s" % d)
        return str(d)
    if name == "back":
        ts = "pr-ts @ .\r"
        keys = (f + "prof-clear prof-on\r" + WAIT + "20 ms " + ts + "mon\rE 0 100\rU 600 3\r"
                "T 6\rF\r" + ts + "20 ms " + ts + "mon\rSTOP\rF\r" + ts + "20 ms " + ts + "mon\rRUN\rF\r"
                "20 ms prof-off " + ts + "5 ms " + ts + "prof-dump\r")
        vid, out, err = simulate(work, name, rom, keys, "+KEYS_GAP=150000", until=DUMPED, cycles=60_000_000)
        n = [int(x) for x in re.findall(r"pr-ts @ \. (\d+)  ok", vid)]
        need(len(n) == 7, "counts %s: %s" % (n, vid[-300:]))
        need(n[0] > 40 and n[1] > n[0] and n[2] > n[1] + 40, "not sampling: %s" % n)
        need(n[4] == n[3] and n[5] > n[4] + 40 and n[6] == n[5], "stopped, running, off: %s" % n)
        d = dump(vid)
        check_loop(d)
        need("0600: 3A 34 12" in vid and "LD A, (1234h)" in vid, "listings: " + vid[-900:])
        return "time samples %s" % n
    if name == "break":
        vid, out, err = simulate(work, name, rom, "B 2 603\r" + f + "profile\r" + "x" * 20
                                 + "\rBC 2\rmon\rBC 2\rRUN\rF\r" + WAIT + "20 ms prof-dump\r", until=DUMPED)
        need("STOPPED" in vid and "BREAK 2 X @EEFC603 PC=0603" in vid, "it did not stop: " + vid[-300:])
        need(dump(vid).get(0x606, (0,))[0] > 5, "not sampling after RUN: " + vid[-300:])
        return ""
    if name == "esc":
        vid, out, err = simulate(work, name, rom, f + "profile\r", "+OM=1", "+PAUSE=1000000",
                                 "+RXAT=6000000", serial=b"ab\x1d\x01\x01\rmon\rR\r", cycles=16_000_000)
        need("MrZ80 SSP MONITOR" in out and "PC=060" in out, "serial port: " + out[-300:])
        need("show -> 0" in out, "the screen was not given back")
        need(re.search(r"guest_rx=2\b", err), "serial input: " + err[-200:])
        return ""
    if name == "osd":
        # on the serial port first; the OSD entry moves the view to the video terminal
        vid, out, err = simulate(work, name, rom, "qSSP_STATUS @ 1 and .\r", "+OM=1", "+OSDENTER_AT=17000000",
                                 "+KEYS_AT=24000000", "+PAUSE=1000000",
                                 serial=b"\x1dR PC 600\rF\r\x01\x01profile\r", cycles=70_000_000,
                                 until=r"\. +\d  ok\.")
        need("SAMPLING" in out, "serial: " + out[-200:])
        # the banner comes some ms after the view closes, so it may fall into the typed line
        need("THE SAMPLING GOES ON" in vid and "MrZ80 SSP MONITOR" in vid and re.search(r"\. +0  ok\.", vid),
             "video: " + vid[-300:])
        return ""
    if name == "range":
        vid, out, err = simulate(work, name, rom, f + "$603 $605 prof-range\r"
                                 + "profile\r" + "x" * 60 + "q" + "prof-dump\r", until=DUMPED)
        d = dump(vid)
        need(set(d) == {0x603}, "addresses %s" % d)
        m = re.findall(r"(\d+) +time samples", vid)[-1]
        o = re.findall(r"no room +(\d+) +out of range", vid)[-1]
        need(0.15 < int(m) / (int(m) + int(o)) < 0.6, "in %s, out %s" % (m, o))
        return "in %s out %s" % (m, o)
    if name == "halt":
        # afterwards, one made-up entry: JR NZ at $0700, 100 times, 40 of them not followed
        vid, out, err = simulate(work, name, rom, "D 600\r76\r.\r" + f + "profile\r" + "x" * 30 + "q"
                                 + "$1C000700 pr-find 100 over 8 + ! 40 over 12 + ! $20 over 16 + !"
                                 + " dup @ $80000000 or swap !\r"
                                 + "pr-mix pr-ct @ . pr-cx @ . pr-gi 24 + @ .\r" + "prof-dump\r",
                                 until=DUMPED)
        d = dump(vid)
        need(d[0x600][0] > 100 and d[0x600][1] == 0 and d[0x600][3][:2] == "76", "HALT: %s" % d)
        need("40 100 100  ok." in vid, "conditional totals")
        return str(d)
    if name == "load":
        text = open(os.path.join(work, "profile.fs"), "rb").read()
        with open(os.path.join(work, "file.hex"), "w") as h:
            h.write("\n".join("%02x" % b for b in text) + "\n")
        vid, out, err = simulate(work, name, rom0, f + "0 loadt\rprofile\rq: w 9000 0 do pause loop ; w prof-dump\r",
                                 "+FILE=" + os.path.join(work, "file.hex"),
                                 "+FILE_LEN=%d" % len(text), "+FILE_AT=1200000",
                                 cycles=1_500_000_000, until=DUMPED + "|not found|STOPPED IN")
        need("PROF-DUMP" in vid.split("0 loadt")[-1], "not loaded: " + vid[-300:])
        check_loop(dump(vid))
        return str(dump(vid))
    if name == "room":
        base, _ = REAL(ssp_image.REGS, ssp_image.APP)
        text = open(os.path.join(work, "profile.fs")).read().split("\n")
        text = [l for l in text if l and not l.startswith("\\")]
        ask = ["decimal", "compiletoflash unused . compiletoram unused ."]
        left = {}
        for where in "ram", "flash":
            log = emulate(work, "room", base + ["compileto" + where] + text + ask)
            bad = [l for l in log[1:] if l.strip() and not l.endswith(" ok.") and "PROF-" not in l]
            need(not bad, "did not compile: %s" % bad[:3])
            left[where] = tuple(map(int, log[-1].split()[-3:-1]))
        need(left["ram"][0] > 40000 and left["ram"][1] > 40000, "left: %s" % left)
        need(left["flash"][0] > 24000 and left["flash"][1] > 56000, "left: %s" % left)
        upto = text[:text.index("pr-load") + 1]
        for fill in (["42000 buffer: pad1"], ["compiletoflash", "32000 allot"],
                     ["58000 buffer: pad1", "compiletoflash"]):
            log = emulate(work, "full", base + ["compiletoram", "decimal"] + fill + upto)
            need("NOT ENOUGH ROOM" in "\n".join(log[-3:]), "not refused after %s: %s" % (fill, log[-3:]))
        return "left (ROM, RAM): %s" % left
    if name == "reset":
        p = b"\x01"                             # a pause of 1M clocks
        keys = (b"\x1dR PC 600\rF\r" + p * 2 + b"profile\r" + p * 14 + b"q" + p * 11 + b"prof-dump\r"
                + p * 5 + b"\x1dF\r" + p + b"prof-dump\rprof-range\r")
        vid, out, err = simulate(work, name, rom, "", "+OM=1", "+OSDENTER_AT=-1", "+PAUSE=1000000",
                                 "+RVRST", "+RVRST_AT=32500000", serial=keys, cycles=38_500_000)
        out = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", out)
        parts = out.split("MrZ80 SSP MONITOR")
        need(len(parts) == 3, "%d banners: %s" % (len(parts) - 1, out[-300:]))
        need(len(dump(parts[1])) == 3, "before the reset: " + parts[1][-300:])
        need(not dump(parts[2]) and "prof-dump" in parts[2] and "not found" not in parts[2],
             "after the reset: " + parts[2][-300:])
        return parts[2][-200:]
    if name == "again":
        text = open(os.path.join(work, "profile.fs"), "rb").read()
        with open(os.path.join(work, "again.hex"), "w") as h:
            h.write("\n".join("%02x" % b for b in text) + "\n")
        vid, out, err = simulate(work, name, rom, f + "$40000600 pr-t !\rprof-dump\r0 loadt\r5 7 + .\r",
                                 "+FILE=" + os.path.join(work, "again.hex"),
                                 "+FILE_LEN=%d" % len(text), "+FILE_AT=1200000",
                                 until=r"12  ok\.|not found|STOPPED IN")
        need("LOADED ALREADY" in vid and "12  ok." in vid and "STOPPED IN" not in vid, vid[-200:])
        need(not dump(vid), "counts before any profile: %s" % dump(vid))
        return ""
    raise Fail("no such scenario")


def test_image(work):
    """The monitor with the profiler in its ROM: starts at once."""
    text = ssp_loadable.build(SOURCE)
    open(os.path.join(work, "profile.fs"), "w").write(text)
    lines = [l for l in text.split("\n") if l and not l.startswith("\\")]
    lines = lines[lines.index("pr-load") + 1:lines.index(": pr-hello ( -- )")]
    global REAL
    REAL = real = ssp_image.build_lines

    def build(regs, app):
        out, n = real(regs, app)
        return out + lines, n
    ssp_image.build_lines = build
    rom = ssp_image.compile_monitor()
    path = os.path.join(work, "test")
    open(path + ".bin", "wb").write(rom)
    subprocess.run([sys.executable, os.path.join(ROOT, "tools/bin2hex.py"), path + ".bin",
                    path + ".hex", hex(len(rom))], check=True, stdout=subprocess.DEVNULL)
    return path + ".hex"


def main():
    names = sys.argv[1:] or ["room", "run", "arm", "back", "break", "esc", "osd", "range", "halt", "again", "reset"]
    if not os.path.exists(MODEL):
        sys.exit("model missing -- run: make -C sim p1a")
    subprocess.run(["make", "-C", os.path.join(ROOT, "ssp/fw"), "image"], check=True,
                   stdout=subprocess.DEVNULL)
    work = os.environ.get("WORK") or tempfile.mkdtemp(prefix="profile_test.")
    rom0 = os.path.join(ROOT, "ssp/fw/build/mecrisp-ssp-app.hex")
    rom = test_image(work)
    bad = 0
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        jobs = {n: ex.submit(scenario, n, work, rom, rom0) for n in names}
        for n, j in jobs.items():
            try:
                info = j.result()
                print("%-6s PASS" % n)
                if os.environ.get("VERBOSE"):
                    print(info)
            except Exception as e:                      # noqa: BLE001
                bad += 1
                print("%-6s FAIL: %s" % (n, e))
    print("profile_test: %s   (%s)" % ("FAIL" if bad else "PASS", work))
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
