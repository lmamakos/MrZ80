# Checks to do on the board

What has been built and simulated but not yet run on the hardware. Work through it from the top: the
later parts rely on the earlier ones. When a part passes, delete it here and note it in
[`HISTORY.md`](../HISTORY.md) (or [`SSP_STATUS.md`](SSP_STATUS.md) for the SSP), with the date.

## 0. Install

Core, monitor, profiler and ROM belong together:

- the new monitor (`mrz80-ssp.mrz`) needs the new core, and says so on the console if it is not there;
- the new `ssp/profile.fs` needs the new monitor;
- the new ROM runs on the old core, and the old ROM on the new core, each with two consoles.

```bash
make deploy
```

`make deploy` leaves `.img` disk images on the MiSTer alone. Keep a copy of the core that works now.

- [ ] The OSD shows the version (build date) of the new core.
- [ ] The machine boots RomWBW as before, with the OSD settings it had.

## 1. Two serial ports

Needs: a cable on the USER connector, and an SSH session on the MiSTer.

**First: which device is it?** The documents used to say `/dev/ttyS0`; they now say `/dev/ttyS1`, after the
documentation of MiSTer's Altair 8800 core. Not confirmed here.

- [ ] `screen /dev/ttyS1 115200,crtscts` on the MiSTer talks to the MrZ80. If not, try `/dev/ttyS0`, and correct
  `USER.md` §4, §6.2 and §16, `HARDWARE.md`, `README.md`, `doc/OVERVIEW.md` and the web page.
- [ ] `stty -F /dev/ttyS1 -a` works while nothing else has the port. If something holds it, `uartmode 0` on the MiSTer
  should free it; then `USER.md` §6.2 has to say so.

**RomWBW**

- [ ] The banner lists `ACIA0: IO=0x82`, `ACIA1: IO=0x80`, `ACIA2: IO=0x84`.
- [ ] Settings → **Serial at $82** = User Port: the console is on the cable. A key pressed in the SSH session at
  the boot loader's prompt takes the console there.
- [ ] The same with HPS Port, the other way round.
- [ ] Change **Serial at $82** while a CP/M prompt is waiting: the prompt goes on at the other port, and nothing hangs.
- [ ] Console on `$82`, CP/M 2.2: `STAT PUN:=UP1:`, then `PIP PUN:=` and a text file: the text arrives at the port at `$84`, complete.

**Flow control of the HPS port**, which has to cover what does not fit in 1,023 characters of buffer

- [ ] In `screen /dev/ttyS1 115200,crtscts`, paste 5,000 or more characters at the CamelFORTH prompt (or into `PIP X.TXT=CON:`) at
  115200 baud: nothing is lost. **This is the important one.** If characters are lost, Linux does not
  stop within some 900 characters. Check that the port has `crtscts` (next item).
- [ ] While `screen` runs, `stty -F /dev/ttyS1 -a` in a second SSH session shows `crtscts`, not `-crtscts`. (`screen` 4.9.1 and
  5.0.2 were tried on a PC; the MiSTer's own version is not known. A plain `screen /dev/ttyS1 115200` switches it off, whatever `stty` set before.)
- [ ] Without `crtscts`: 900 characters arrive complete; of 5,000 some are lost, and nothing worse happens.
- [ ] **Flow Control** = RTS/CTS and no program in Linux has the port open: boot with **Serial at $82** = HPS Port. All three
  ACIAs are found and the boot does not hang. (If it hangs, the sense of DTR, `UART_DSR` in `rtl/serial_route.v`, is wrong.)
- [ ] The same with the port open: output is complete when Linux is slow, for example `cat /dev/ttyS1 | (sleep 20; wc -c)`
  while the MrZ80 prints a long file.
- [ ] `RZ` and `SZ` on the HPS port at 115200 baud, both directions, a file of 100 KB or more.

**The User port**

- [ ] Works as before at `$82`, without flow control: paste about 4,000 characters, nothing lost.
- [ ] Nothing connected, **Flow Control** None: `ACIA2` is found, and a boot is as fast as before.
- [ ] LED panel and 500 kHz clock on the same connector are not disturbed by output on the port at `$84`.

**The monitor on the serial port**, **SSP Enable** and **Serial Escape** on

- [ ] `^]` enters the monitor on the port at `$82`, for both settings of **Serial at $82**. On the port at `$84` it is an ordinary character.
- [ ] HPS port with `crtscts`; a program that does not read (`: X BEGIN AGAIN ; X`); type 200 characters or paste them, then
  **Enter SSP Monitor** with **SSP Console** = Serial: the monitor answers what you type.

## 2. 96 KB of RAM for the SSP

- [ ] In a fresh monitor, `F`, then `compiletoram unused .` shows 92376.
- [ ] With the *old* core, once, if convenient: the new monitor repeats `THIS SSP MONITOR NEEDS A NEWER MrZ80 CORE`, and the Z80 runs.

## 3. The monitor beside a running program

A program that prints all the time on a serial port, **SSP Console** = Video.

- [ ] **Enter SSP Monitor**: the output does not pause.
- [ ] `E`, `U`, `R` and `T` work while it runs. `STOP`, `S`, `RUN` and `G` do what `SSP_MANUAL.md` §2 says.
- [ ] A hook (`tally`) counts while you are at the `F` prompt; `BP-PROF-START` and `-STOP` around a routine work.
- [ ] `^]` on the serial port while the monitor is on the video terminal moves it to the serial port, with the Z80 stopped.

## 4. The profiler

- [ ] Load `ssp/profile.fs` while the program prints: the output goes on.
- [ ] `profile`, `Q`, `mon`, `G`; enter the monitor again, `prof-view`: the counts went on growing.
- [ ] Loading it a second time is refused. After **Reset SSP** it loads again.
- [ ] The view agrees with what you know of the program, for example a waiting loop at the top.

## 5. Older items

- [ ] Text pasted at the CamelFORTH prompt in the RomWBW ROM, and `RZ`, `SZ` at 115200 baud on the User port
  without flow control (`sz -l 1024`). `HISTORY.md`, "Serial input: polled ACIAs".
- [ ] A ZMODEM transfer with **SSP Enable** on and **Serial Escape** off.

## 6. Before the web page is published

`web/index.html` (built by `python3 web/build.py`) says that everything on it works today. The section "Too Much Is Never
Enough" relies on parts 1 and 4 above.

- [ ] Parts 1 and 4 have passed, and the name of the device in Linux is settled.
