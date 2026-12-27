# The RomWBW port, for developers

How RomWBW is fitted to the MrZ80: how to build it, how it maps onto the hardware,
which drivers it uses, and the traps worth knowing about before you change
anything. If you only want to *run* RomWBW, see [`USER.md`](../USER.md) §9.1.

The port lives in a fork of the RomWBW tree, expected at `~/RomWBW`, with platform
id `PLT_MRZ80` (29). That tree's own `AGENTS.md` covers the same ground from the
RomWBW side.

## Building and loading it

```
cd ~/RomWBW
make -C Source clean                          # after moving to a new RomWBW version
make tools && make -C Source prop shared      # once, and after a new RomWBW version
make -B -C Source/HBIOS ROM=MRZ80_std         # -> Binary/MRZ80_std.rom (+ .upd, .com)
```

The port is based on RomWBW `v3.7.0-dev.28`. `-B` rebuilds everything, because RomWBW's
makefile does not know which files `hbios.asm` includes.

Do not leave out the `clean`: some of RomWBW's makefiles, CP/M 3's for one, never rebuild a
file that exists, and the disk images would keep the old version's CP/M 3. Do not use `-B`
instead: with `shared` it hangs. The `clean` leaves `Binary/` alone.

`MRZ80_std.rom` **is** the `.BIN` the core loads: pick it as the **Boot Rom
Image** in the OSD and the machine boots RomWBW. It is 512 KB: four 32 KB HBIOS
banks (HBIOS, loader/OS, apps, utilities) followed by a 384 KB ROM disk. There
is also an `MRZ80_debug` configuration that turns HBIOS diagnostics and driver
tracing up and waits five seconds before booting, for bring-up.

Configuration is RomWBW's usual cascade: `cfg_MASTER.asm` defines every setting,
`cfg_MRZ80.asm` holds the MrZ80 defaults, and `Config/MRZ80_std.asm` /
`MRZ80_debug.asm` are the builds. Override with `.SET` in a config file, never
by editing the master.

`make romwbw` in this repository builds both ROMs, after copying the current CamelFORTH
into the RomWBW tree.

### CamelFORTH in the ROM

The MrZ80 ROMs have their own CamelFORTH on the boot loader's `F` key
([`forth/README.md`](../forth/README.md), "The RomWBW version"). Other platforms' ROMs do
not change.

- The kernel, `camel80wbw.bin`, is at the end of ROM bank 3 (`FTM_xxx` in `layout.inc`,
  10 KB reserved, checked by the HBIOS `Makefile`). `romldr.asm` points the `F` entry
  there when `PLATFORM` is `PLT_MRZ80`; the loader copies all 10 KB to `0200h` and jumps
  there. RomWBW's own CamelForth is still in bank 2, where the layout is shared by all
  platforms, but nothing starts it.
- The ROM disk is `rom384_mrz80.dat` instead of `rom384_wbw.dat`: without `FDU.COM` and
  `FLASH.COM`, and with `FORTH.LIB`, 37 KB, copied last so that it is in one piece.
  `chkdisk.py` stops the build if it is not. About 8 KB is free.
- Both files, committed in `Source/Forth/MrZ80/`, come from this repository. After
  changing them here, `make romwbw` (or `make -C forth wbw-install`) copies them.

`tools/wbwsim.py` boots a ROM image in an emulator with the MrZ80's MMU, consoles, timer
interrupt, clock and disk devices, and types at it:
`tools/wbwsim.py -e f -e '1 2 + .'`. `forth/romwbw/wbw_check.py` uses it to test the
standard ROM. The debug ROM works too, but its trace messages do not match what
the check expects.

## Memory

| | |
|--|--|
| **MMU** | RomWBW's stock `MM_Z2` memory manager, unmodified. Frame registers `MPGSEL_0..3` are ports `$B0`–`$B3`. The Z2 "MMU enable" write is skipped for this platform because the MrZ80 MMU is always on, and `MPGENA` is pointed at `$BD`, a reserved write-ignored port, as belt and braces. |
| **ROM** | `ROMSIZE=512`: the `.BIN` the core preloads into SDRAM at physical address 0. The core starts the Z80 at `$0000` with the boot ROM already disabled, so RomWBW never writes the `$38` ROM-disable port. |
| **RAM** | `RAMSIZE=2048`: the SDRAM directly above the ROM image. |
| **Banks** | 16 ROM banks (12 are the 384 KB ROM disk), 64 RAM banks (48 are the 1536 KB RAM disk), 11 application banks. The common top 32 KB is the last two pages of RAM. |
| **CPU** | `CPUOSC=10000000` (50 MHz ÷ 5) is only the speed of a core without the CPU speed port. With the port HBIOS follows the real speed, described under "The CPU speed". |
| **Bank copy, peek, poke** | `MRZ80DAENABLE` (on in `cfg_MRZ80.asm`, off for every other platform): `HB_BNKCPY` maps the destination bank and pulls the source through the MMU direct-access port with `INIR`, with no bounce buffer; `HBX_PEEK`/`HBX_POKE` are one pointer load and one `IN`/`OUT`. The copy returns like `LDIR` (HL/DE past the data, BC = 0), which CP/M 3's `?MOVE` depends on. Measured on hardware with `testing/bnktest.asm`: 1992 µs/KB against 4160 for the bounce copy (2.09×); a peek through HBIOS 108 µs against 119. |

## Drivers and ports

Everything is a stock RomWBW driver except the block device, the timer and some changes to the ACIA driver.

`mrz80sd.asm` uses RomWBW's standard device data block and its common disk routines. The
block number in the data block has HBIOS's LBA flag in bit 31, which the driver masks before
it compares or sends the number. The driver has its own geometry routine because the common
one wraps above 8 GB. HBIOS prints a line for each disk access that fails, such as
`MRZ80SD0: READ-ONLY [WRITE @ LBA=0x00001388]`; the loader's `V` command sets how much HBIOS
reports (below 4: nothing).

| Function | Ports | RomWBW driver and notes |
|----------|-------|-------------------------|
| Console 0, serial | `$82`/`$83` | **ACIA** (6850) driver, unit 0, the boot console (`BOOTCON=0`). The `bufferedUART` follows the 6850 master-reset semantics the driver's detection relies on. The baud rate is set in the OSD, so `DEFSERCFG` is report-only. |
| Console 1, screen and keyboard | `$80`/`$81` | ACIA driver, unit 1 (the video terminal). `AUTOCON` lets a key pressed on any console at the loader prompt take the console. |
| Console 2, the other serial port | `$84`/`$85` | ACIA driver, unit 2. The OSD's **Serial at $82** exchanges the two serial ports; HBIOS does not notice. See "Three ACIAs" below. |
| ROM and RAM disks | MMU | Stock **MD** driver. |
| Disk, HPS image | `$90`–`$97` | **`mrz80sd.asm`** (`MRZ80SDENABLE`), unit 1 of that driver: the mounted image. 512-byte blocks moved with `INIR`/`OTIR`. |
| Disk, SPI SD card | `$88`–`$8F` | `mrz80sd.asm`, unit 2 (`MRZ80SDCNT=2`). The driver asks both devices for their capacity with the same command (control `$02`) and uses at most 1 TB of a card. An FPGA build without that command leaves the card's size unknown; the driver then uses `MRZ80SD1BLKS` (default `$3B00000`, 62 million blocks, sized for a 32 GB card). **For such a build, set it no larger than the real card**: a read past the end of the card hangs the older controller until reset. Status bit 4 is "init busy" and stays set with no card; the driver times out and reports no media. |
| Clock/calendar | `$70`/`$71` | Stock **DS12RTC** driver for the DS12887 (`DS12RTC_BASE=$70`), seeded from the MiSTer Linux host at power-up. |
| Front panel LEDs | `$FF` | Stock **FP** driver on the output latch (`FPLED_IO=$FF`): HBIOS progress codes and disk activity show on the LEDs. |
| System tick | `$D0`–`$D3` | **`itim.asm`** (`ITIMENABLE`, `ITIMIO`), described next. |
| Sound | `$50`/`$51` | Stock **AY** driver (`ay.asm`), `AYENABLE=TRUE`, `AYMODE=AYMODE_COLECO`, `AY_CLK=1789772`: PSG device 1's ports are exactly the Coleco layout. Boot banner `AY: MODE=COLECO IO=0x50`. RomWBW drives one AY; device 2 (`$68`/`$60`) is for software such as vibetune. |

## The system tick: `itim.asm`

HBIOS keeps time with a periodic interrupt that increments `HB_TICKS`, rolls
into `HB_SECS`, and feeds SYSGET TIMER, the boot timeout and the drivers that
check `SYSTIM`. On the MrZ80 that interrupt comes from the **IntervalTimer**
(`Components/TIMER/IntervalTimer.vhd`; registers in `HARDWARE.md`). It shares the Z80
`INT` pin with the three ACIAs' interrupt outputs (the four active-low requests
are ANDed); each handler checks its own device, as described below.

**Why a separate file.** Every RomWBW tick source (`sctim.asm`, `ctc.asm`,
`ez80tmr.asm`) is its own HBIOS module with PREINIT and INIT phases, and
`hbios.asm` only includes it under a config switch. `itim.asm` follows that
pattern, so the register spec, probe code and handler stay out of the 9,700-line
`hbios.asm`. The hook-up is one `#IF (ITIMENABLE) #INCLUDE "itim.asm"` block in
`hbios.asm`, a `TM_ITIM` system-timer type in `std.asm`, and the
`ITIMENABLE`/`ITIMIO` settings in `cfg_MASTER.asm`, `cfg_TEMPLATE.asm` and
`cfg_MRZ80.asm`.

**How it works.**

* **PREINIT** stops the timer and acknowledges anything pending first, because a
  Z80 reset clears the timer but an HBIOS restart in place does not. It then
  probes the device by writing different patterns to the two INTERVAL bytes and
  reading them back (an empty bus cannot return both). If the timer is there it
  adds `ITIM_INT` to HBIOS's interrupt-mode-1 call list.
* **INIT** programs INTERVAL = `1000 / TICKFREQ` ms and starts the timer
  **periodic** (RUN + IE + AUTO), so ticks do not drift. It prints
  `ITIM: IO=0xD0 INTERVAL=20MS`, or `NOT PRESENT` with no hardware.
* **`ITIM_INT`** checks STATUS bit 3 (INTREQ). If it is not set the interrupt is
  somebody else's and the handler returns "not handled" so the next entry in the
  list gets its turn. Otherwise it writes ACK (COMMAND bit 1), which releases the
  level request before the return, and chains to `HB_TIMINT`.

**Settings.** `INTMODE=1`, `TICKFREQ=50` (20 ms), `ITIMIO=$D0`. `TICKFREQ` must
divide 1000 because the interval is a whole number of milliseconds (10, 20, 25,
40, 50, 100 …); 60 Hz is not possible. The module refuses to assemble with
`INTMODE` other than 1 or with a `TICKFREQ` that does not divide 1000.

**Limits.** If interrupts stay masked for more than one interval the timer sets
its sticky OVERFLOW status bit, but the missed tick is not made up, so
`HB_TICKS` would lag a little. While the SSP single-step sequencer is armed `INT`
is masked at the CPU, so ticks are not delivered during a trace; the timer keeps
counting and the next interrupt arrives when stepping ends.

## The CPU speed

`MRZ80SPENABLE` (on in `cfg_MRZ80.asm`, off for every other platform) has HBIOS use the
CPU speed port `MRZ80SPIO` = `$D8` (`HARDWARE.md`, "CPU speed").

- **Following.** The speed can change at any time, in the OSD or by a program that writes
  the port. `HB_SPDSYNC` in `hbios.asm` reads the port on every tick, at start-up and
  when a program asks for the speed. If it has changed, it updates `CB_CPUMHZ` and
  `CB_CPUKHZ` in the HCB and the scaler of `DELAY`, `VDELAY` and `LDELAY`. So HBIOS is at most
  one tick (20 ms) behind.
- **Reporting.** `SYSGET CPUINFO` returns 10, 17 or 25 MHz, and 10000, 16667 or 25000 kHz; the
  oscillator is 50000 kHz. `SYSGET CPUSPD` returns 0, 1 or 2 for 10, 16.7 and 25 MHz, which
  RomWBW calls half, full and double, and `$FF` for both wait states (unknown).
- **Setting.** `SYSSET CPUSPD` takes 0, 1 or 2, or `$FF` for no change, and ignores the wait states;
  3 (quad) is an error. This is what `CPUSPD.COM` calls. It cannot give the speed back to
  the OSD: write 0 to the port for that, or change the OSD's item.
- **Timeouts.** `mrz80sd.asm` scales its polling loops by `CB_CPUMHZ`.
- **SSP data breakpoints** hold the CPU at 10 MHz. HBIOS goes on using the speed that is set,
  so its delays are longer than asked for meanwhile, never shorter.
- **No port** (it reads `$FF`): HBIOS counts on 10 MHz, and both `CPUSPD` calls return an error.

`forth/romwbw/wbw_check.py` tests all this on the finished ROM.

## Three ACIAs

RomWBW's ACIA driver handles two chips. Ours handles up to four: `ACIACNT` is 1 to 4, with
`ACIA2BASE`, `ACIA2CLK`, `ACIA2DIV`, `ACIA2CFG` and the same for `ACIA3`. `cfg_MASTER.asm` and
`cfg_TEMPLATE.asm` have defaults for them; `cfg_MRZ80.asm` sets `ACIACNT` to 3. Each chip takes 20 bytes of
data, plus 43 bytes for a handler and a ring buffer when receive is by interrupt.

Nothing else in RomWBW had to change:

- HBIOS has room for 32 character units and, in interrupt mode 1, for 8 interrupt handlers.
- The boot loader, `MODE`, `RZ`, `SZ` and CamelForth's `API` take any unit number.
- CP/M 2.2's CBIOS gives the console the name `TTY:` and the other units, in order, `UC1:`/`PTR:`/`PTP:`/`LPT:`,
  `UR1:`/`UP1:`/`UL1:` and `UR2:`/`UP2:`. CP/M 3 calls the units `COM0` to `COM11`. `AUX:` is `COM1`
  at first, the video terminal when the console is on the serial port.

The new port is the last one, so that the units of the others stay what they were. On an FPGA core without
it, port `$84` reads `$FF`: the driver does not find a chip there and goes on with two units.
A port whose CTS is off is not found either (OSD **Flow Control** RTS/CTS, nothing connected to the user port).

ROMs of other platforms are the same, byte for byte, as without this change.

## `ACIAINTS`: polled ACIA receive

RomWBW's ACIA driver normally ties **interrupt-driven receive** to `INTMODE`: with
`INTMODE=1` its interrupt handler moves each character into a ring buffer of 32
characters. The **`ACIAINTS`** setting in `acia.asm` separates the two. It is TRUE by
default and FALSE in `cfg_MRZ80.asm`: all ACIAs are polled, and a character stays in
the hardware's receive buffer (4,095 characters for the user port, 1,023 for the HPS port, whose
far end waits, and 64 for the keyboard) until a program asks for it. The interrupt timer still interrupts, so the
HBIOS tick is not affected.

Polling is the better choice here because an interrupt takes about 780 T-states and a
character arrives every 868 at 115200 baud and 10 MHz. The handler also discards what does
not fit in the ring, while the hardware's buffer stays empty, so flow control cannot help.

`BF_CIOBLKIN`, the block read that `RZ`, `SZ` and `XM` use, has its own version in the
polled driver (`ACIA_BLKIN`). It reads directly from the UART in about 66 T-states a
character. `BF_CIOBLKOUT` is RomWBW's common version: the transmitter holds only one
character, so there is nothing to gain. The buffer for either call must start at 8000h or
above and end below the HBIOS proxy at FE00h.

Related and worth knowing: with `INTMODE=1`, HBIOS and CP/M applications run with
interrupts enabled, so page zero needs the RST 38h vector in every bank.
RomWBW's boot loader and CBIOS already arrange that; bare-metal code you load as
a `.BIN` is not affected unless it executes `EI`.

## The MrZ80 utilities slice

The programs themselves are described in [`USER.md`](../USER.md) §9.2. The slice is
the Z3PLUS slice with the files from `Source/Images/d_mrz80/` added; user area 5
(`u5/`) holds `MZINFO`, `RTTTL`, the `.RTX` and `.PT3` tunes, VibeTune and a ReadMe.
`MZINFO` and `RTTTL` are built from `utils/` in this repository. The ringtone player
is one module, `utils/rtttl.inc`, included by both, and `utils/mzlib.inc` holds the
code they share. `utils/` also has a test that runs them in an emulator against a
model of the hardware.

`make -C utils slice` assembles the programs, copies them into RomWBW's
`Binary/Apps`, builds `Source/Images/hd1k_mrz80.img` from `hd_mrz80.txt` and
`d_mrz80/`, and copies it to `Binary/`. VibeTune comes from `make` in its own
repository. The result is a bare slice: to mount it by itself it needs RomWBW's 1 MB
partition prefix, which is what `hd_mrz80.img` in the distribution has.
