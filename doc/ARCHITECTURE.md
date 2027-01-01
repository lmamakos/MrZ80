# MrZ80 architecture

## The whole machine in one diagram

![MrZ80 block diagram](architecture/block.svg)

The Z-80 and everything it talks to hang off one common bus. A block answers to
an I/O port range: the CPU puts the port number on the address bus with `IORQ`
active, and whichever block owns that range drives the data bus. That is why the
port numbers are printed on the blocks — they are the only coordinates most work
needs.

**What each block is**

| Block | Ports | What it does |
|-------|-------|--------------|
| Z-80 CPU | — | The processor, 25 MHz (16.7 or 10 MHz with *CPU Speed* in the on-screen menu). Runs CP/M 2.2 and 3 under RomWBW, and the CamelFORTH port. |
| Service monitor | — | A second, independent processor inside the same FPGA image, with its own Forth monitor. It can stop the Z-80 at an instruction boundary, single-step it, and read and write its memory while it is stopped. |
| Memory | `$B0-$BF` | 64 KB of on-chip RAM plus 128 MB of board SDRAM. The CPU sees 64 KB at a time as four 16 KB frames, each mapped to any page of the big space; `$B0-$BF` sets the mapping and also gives a direct window onto any physical byte. |
| Text screen and keyboard | `$80-$81` | 80 × 25 color text on HDMI, with the USB keyboard as its input. Also a Tektronix 4014: programs draw lines on a second screen, and read the position of a crosshair moved with the mouse. Its frame buffer is in the board's DDR3 memory. |
| Bitmap graphics | `$DC-$DF` | 320 × 200 or 320 × 180 pixels with 256 colors, in place of the text screen. The frame buffer is in the on-chip RAM, where the Z-80 draws it. See `doc/GRAPHICS.md`. |
| TMS9918A | `$98-$99` | The video chip of the MSX and the ColecoVision: 256 × 192 pixels, tiles and sprites. It shares the on-chip RAM with the bitmap graphics, and the one turned on last is shown. |
| Color graphics (TV Dazzler) | `$0E-$0F` | Cromemco Dazzler: up to 128 × 128 color cells drawn over the text screen from a memory window; the display is captured by watching the CPU's writes, so no DMA and no slow-down. See `doc/DAZZLER.md`. |
| Joysticks | `$18-$1F` | Two game controllers of the MiSTer, as Cromemco's joystick consoles. |
| Floating point | `$DA-$DB` | Calculates with single precision and decimal numbers, in less time than the Z-80 needs to send them. |
| Sound | `$50/$51`, `$68/$60` | Two 3-channel PSGs (six channels total) mixed to stereo. Each pair of ports is select/data for one chip. |
| Serial ports | `$82-$83`, `$84-$85` | Two: one to the MiSTer's Linux, one on the USER connector. The on-screen menu sets the baud rate and which one is at `$82`, the usual console address. |
| Real-time clock | `$70-$71` | Clock and calendar; the time of day comes from the MiSTer board. |
| Timers | `$C0-$CF`, `$D0-$D7` | Free-running counters at 1 ms and 1 µs, plus the programmable interrupt timer RomWBW uses as its system tick. |
| Front panel | `$A0-$A7`, `$F8-$FF` | LED panel: color and layout RAM for a strip of addressable LEDs, with CPU state captured live; the switches of the panel board (toggles readable at `$FC-$FF`, encoder at `$FB`, levers run by the SSP's panel engine) -- not connected until the board exists. Writes to `$F8-$FF` set eight output latches that the LEDs can show. |
| SD card | `$88-$8F` | The physical SD card socket, addressed directly. |
| Disk images | `$90-$97` | The same register layout, but the transfer is done by the MiSTer board on an image mounted from the on-screen menu. |

The MiSTer board itself is not part of the FPGA image — it is the framework every
MiSTer core shares, and it is where the SD card, keyboard, video, audio and
on-screen menu actually live. Boot code, disk images and the monitor firmware all
arrive through that menu.

**Memory**, in short: four 16 KB frames, each pointing at any 16 KB page of the
board's 128 MB of SDRAM, or at the 64 KB of on-chip RAM (`0x0800_0000`). Frame 0
comes out of the on-chip RAM until a boot image is loaded into SDRAM page 0, which
is the entire boot mechanism — there is no built-in boot ROM. RAM disks mounted
from the menu are placed at the top of the SDRAM, out of the way of program
memory.

## Reference tables

The port map, as the FPGA decodes it. A device answers only when the whole
window matches and `IORQ` is active; anything else reads `$FF`.

| Ports | Device | Notes |
|-------|--------|-------|
| `$0E`, `$0F` | Dazzler control / format | `$0E` enable + display base, reads status; `$0F` cell format + color word |
| `$18`–`$1F` | joysticks | buttons at `$18`, axes at `$19`–`$1C`; Cromemco D+7A and JS-1 |
| `$50`, `$51` | PSG 1 select / data | the mapping RomWBW calls `AYMODE_COLECO`; both ports read back the selected register |
| `$60`, `$68` | PSG 2 data / select | the second chip, so dual-PSG players work |
| `$70`, `$71` | real-time clock index / data | |
| `$80`, `$81` | screen and keyboard: status-control / data | |
| `$82`, `$83` | serial port: status-control / data | the usual console |
| `$84`, `$85` | the other serial port: status-control / data | *Serial at $82* in the menu exchanges the two |
| `$88`–`$8F` | SD card | raw card access |
| `$90`–`$97` | disk image drive | mounted images |
| `$98`, `$99` | TMS9918A data / control and status | *Graphics Device* in the menu can turn it off |
| `$A0`–`$A7` | front panel | |
| `$A8`–`$AF` | title line indicators | which signals they show |
| `$B0`–`$BF` | memory management | page mapping, direct physical window |
| `$C0`–`$CF` | free-running counters | |
| `$D0`–`$D7` | interval timer | can interrupt the CPU; tick count at `$D4` |
| `$D8` | CPU speed | 10, 16.7 or 25 MHz |
| `$D9` | performance counters | cache hits and misses, T-states, instructions, I/O |
| `$DA`, `$DB` | floating point unit: data / start and state | IEEE single precision, and North Star's decimal format |
| `$DC`–`$DF` | bitmap graphics control, status, first row | the frame buffer is in the on-chip RAM; *Graphics Device* in the menu can turn it off |
| `$FB` | front-panel encoder (read) | menu cursor; 0 without a panel board |
| `$FC`–`$FF` | front-panel switches (read) | toggles S7..S0 at `$FC` up to S31..S24 at `$FF`; 0 without a panel board |
| `$F8`–`$FF` | output latches (write) | eight bytes for programs to show on the LED panel |

Files loaded from the on-screen menu:

| File | Where it goes |
|------|---------------|
| `.BIN` boot ROM | the bottom of memory (on-chip RAM, if *Boot Load Target* says so) |
| `.RAM`/`.DSK` RAM-disk images | a RAM-disk slot near the top of the 128 MB |
| `.FPP` front-panel profiles | the panel's own RAM |
| `.MRZ` monitor firmware | the service monitor's memory; the Z-80 keeps running |
| Forth source for the monitor (any extension) | SDRAM at `0x7000000`; the monitor compiles it from there |

On-screen options that change machine behaviour: *Reset* (restarts the loaded
image), *Boot Load Target*, *Flow Control* (serial handshake), *Front Panel
Profile*, *SSP Monitor* and its friends (the service monitor), and *PSG Stereo*
(Mono / ABC / ACB channel panning).

`HARDWARE.md` remains authoritative for every port bit, the page-mapping rules,
boot and reset behaviour, the exact clock frequencies and the build macros that
select them, and the custom Z-80 instructions this core adds. The clocking, in
outline: one PLL, 50 MHz for the whole computer and a second, faster tap for the
SDRAM controller alone, with the Z-80 enabled one cycle in five, three or two to
give a 10, 16.7 or 25 MHz core.

## Regenerating the image

The source is `architecture/block.dot`, in [Graphviz](https://graphviz.org) format.
The rendered SVG is committed so the documentation reads without a toolchain; the
PNG is build output and is gitignored:

```sh
make -C doc/architecture      # needs graphviz (dot)
```

Change the `.dot` source, never the rendered image.

## Related documents

- [`HARDWARE.md`](../HARDWARE.md) — memory map, bit-level port detail, boot and reset behaviour, custom instructions.
- [`doc/OVERVIEW.md`](OVERVIEW.md) — narrative tour of the machine, its Forth and the service monitor.
- [`USER.md`](../USER.md) — the user guide: installing and running the machine.
- [`Components/FRONTPANEL/README.md`](../Components/FRONTPANEL/README.md) — panel datasheet and profile format.
