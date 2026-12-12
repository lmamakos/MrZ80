# MuxLink: multiplexed serial expansion to an ESP32-S3

Status: **design proposal, nothing implemented.** Port numbers, ESP32 pin
choices and timer values are proposals until checked on hardware.

MuxLink turns two pins of the MiSTer user port into a reliable, multiplexed
1 Mbaud link to an ESP32-S3. The Z-80 sees four extra 6850 ACIA serial ports
and a block of GPIO; the ESP32 maps each port to a hardware UART, a TCP
connection or a browser terminal.

## 1. Requirements

| # | Requirement |
|---|-------------|
| R1 | Use only user-port pins `USER_IO[2]` (was RTS) and `USER_IO[3]` (was CTS). The primary console keeps TX/RX on `USER_IO[1]`/`[0]` and works with no ESP32 attached. Hardware flow control on that console is given up. |
| R2 | Four logical serial ports, each a 6850 ACIA to the Z-80 with the same register layout and master-reset behaviour as `$82/$83`, so RomWBW's multi-instance ACIA driver adopts them. |
| R3 | Default bindings: port 1 to the ESP32 hardware UART, port 2 to the USB CDC data port, port 3 to a TCP connection, port 4 to the web console. Any port can be rebound to any endpoint in configuration. |
| R4 | Hardware flow control (RTS/CTS) is available on the two ESP32 hardware UARTs, driven end-to-end from the ACIA and the link's own flow control. |
| R5 | General-purpose I/O: as many ESP32 pins as the board leaves free (10 at present), which the Z-80 can configure, drive and read. |
| R6 | The link is reliable: errors are detected and frames retransmitted (in V1). No byte is lost or duplicated while the link stays up. |
| R7 | The ESP32 is not powered from the user port. In the MrZ80 enclosure one 5 V supply feeds the MiSTer, the front panel and the ESP32, but the circuit still allows either side to be powered without the other, without damage or back-powering. |
| R8 | The ESP32 is managed over Wi-Fi through a web interface: live status, configuration and firmware upgrade (OTA). No management depends on the Z-80. |
| R9 | The web interface includes a serial terminal for the MrZ80 (the web console of R3), usable from an ordinary browser. |
| R10 | The Z-80 machine boots and runs normally when the ESP32 is absent, unpowered or mid-upgrade; software writing to a dead port must not hang. |
| R11 | Reserve room in the protocol for a later FujiNet device and for an SSP monitor console channel (channel 12). |
| R13 | The ESP32's native USB port presents two CDC serial devices: one bindable to any ACIA port like any other endpoint, one carrying the SSP monitor console (channel 12) as an alternative to the OSD-selected serial or video console. |
| R12 | `sys/` is not modified. All new logic runs on `clk_sys` (50 MHz). |

## 2. Physical layer

| Signal | User-port pin | Direction | Drive |
|--------|---------------|-----------|-------|
| `LINK_TX` | `USER_IO[2]` (AH12) | FPGA to ESP32 | open-drain (see below) |
| `LINK_RX` | `USER_IO[3]` (AH11) | ESP32 to FPGA | push-pull from the ESP32 |
| GND | pin 4 | | common ground is required even though supplies are separate |

- **Format:** asynchronous, 8N1, idle high. Default **1 000 000 baud**
  (`clk_sys`/50, exact; also exact from the ESP32's 80 MHz clock). 2 Mbaud
  (`clk_sys`/25) can be negotiated later.
- **Open-drain transmit.** `sys/sys_top.v` drives every `USER_IO` pin as
  `0 = pull low, 1 = release`. The FPGA's weak internal pull-up is far too
  slow for 1 Mbaud, so the ESP32 board carries a **470 Ω–1 kΩ pull-up** on
  `LINK_TX`. `USER_OUT[3]` is held at 1 so the ESP32 owns `LINK_RX`.
- **Board DIP SW[1] must be off** (on, it puts HDMI I2S on `USER_IO[2]`).
- **Separate supplies (R7).** With the ESP32 powered and the MiSTer off, a
  pull-up to the ESP32's 3.3 V rail and the ESP32's TX pin would both feed the
  unpowered FPGA through its clamp diodes. So:
  - the pull-up is fed from an **ESP32 GPIO** (`PULLUP_EN`), not from the rail;
  - a divider from the user port's 5 V pin to an ESP32 input (`VBUS_SENSE`)
    tells the firmware whether the MiSTer is powered;
  - while `VBUS_SENSE` is low the firmware floats `PULLUP_EN` and its link TX;
  - a 330 Ω series resistor in `LINK_RX` limits current during the transitions.
- The LED string shares the ESP32's 5 V supply; give the ESP32 board its own
  bulk and high-frequency decoupling.
- In the enclosure the ESP32's USB ports go to an internal hub; VBUS is
  broken in those cables so the supply never meets a computer's 5 V. The
  supply-side diode is then optional (footprint with a bypass jumper).
  Details: `Hardware/esp32_pinout.md`.

OSD: a new option, **User Port ESP Link**, alongside the existing *Flow
Control*. When it is on, the link owns `USER_IO[2]`/`[3]` and the user-port
console runs without hardware flow control whatever *Flow Control* says. In
phase 1 its only other setting is *Loopback Test*.

The adapter circuit, component values and the loopback test procedure are in
`Hardware/muxlink_adapter.md`.

## 3. Link protocol

### 3.1 Framing

HDLC-style asynchronous framing: frames are delimited by `7E`; inside a frame
`7E` and `7D` are sent as `7D` followed by the byte XOR `20`. It needs no
look-ahead, so the FPGA frames and deframes in a streaming pipeline.

```
7E | TYPE:4 CHAN:4 | NS:4 NR:4 | payload 0..64 bytes | CRC16 lo, hi | 7E
```

- `CRC16` is CRC-16/X-25 over everything between the flags, before stuffing.
- `NS` is this frame's send sequence number (sequenced frames only, else 0).
- `NR` is the next sequence number the sender expects to receive. Every frame
  carries it, so acknowledgements ride on traffic in the other direction.
- A frame with a bad CRC, a bad length or an unknown type is dropped silently.

### 3.2 Frame types

| Type | Name | Sequenced | Payload |
|------|------|-----------|---------|
| `0` | DATA | yes | 1..64 stream bytes for `CHAN` |
| `1` | MODEM | yes | 1 byte of signal state (bit 0 RTS/CTS, 1 DTR/DCD, 2 break) |
| `2` | LINE | yes | baud (32-bit LE) + format byte; FPGA to ESP32 |
| `3` | GPIO | yes | FPGA to ESP32: OUT, DIR, PULL (16 bits each). ESP32 to FPGA: IN (16 bits) |
| `8` | ACK | no | none; exists only to carry `NR` |
| `9` | REJ | no | none; `NR` is the frame the receiver wants next |
| `A` | CREDIT | no | 16-bit absolute receive limit for `CHAN` |
| `B` | STATUS | no | keepalive: 16-bit channel mask, then the 16-bit receive limit of each channel in the mask, lowest first |
| `C` | HELLO | no | protocol version, session id, MTU, window, channel count, baud capabilities |
| `D` | HELLO_ACK | no | the same fields, as accepted |

MODEM, GPIO and CREDIT always carry whole state, never changes, so a repeated
frame is harmless.

### 3.3 Channels

| Channel | Use |
|---------|-----|
| 0 | link control (HELLO, STATUS, ACK, REJ) |
| 1–4 | serial ports 1–4 |
| 8 | GPIO |
| 12 | SSP monitor console (the ESP32's second USB CDC port) |
| 13–15 | reserved: FujiNet |

### 3.4 Retransmission (R6)

Go-back-N at link level, one sequence space per direction shared by all
channels.

- Sequence numbers are modulo 16; the send **window is 7 frames**.
- The sender keeps each sequenced frame in a retransmit buffer until `NR`
  passes it.
- The receiver accepts a sequenced frame only if `NS` equals the number it
  expects. Anything else is dropped; the first out-of-order frame after a gap
  triggers one REJ.
- The sender goes back to the oldest unacknowledged frame on a REJ or when
  the retransmit timer expires.
- **Acknowledgement:** piggybacked on any outgoing frame. If nothing is going
  out, a bare ACK follows within 1 ms (the FPGA sends it as soon as its
  transmitter is free), or immediately once 4 frames are unacknowledged.
- **Retransmit timer:** 10 ms. **Retry limit:** 8, then the link is declared
  down.
- **Keepalive:** a STATUS frame every 20 ms, whether or not other traffic
  flows: it is the only repeat of the credit limits, so a lost CREDIT is
  recovered within 20 ms even when neither side is idle. No valid frame for
  100 ms also declares the link down.

### 3.5 Link establishment

A side that is down sends HELLO with a fresh session id every 10 ms, starting
at power-up or the moment it declares the link down; while down it ignores
everything but HELLO and HELLO_ACK.

- Receiving a HELLO, a side answers HELLO_ACK carrying the HELLO's session id,
  resets and is up, even if it was already up (the peer has restarted).
- Receiving a HELLO_ACK that carries its own current session id, a side that
  is down resets and is up. Any other HELLO_ACK is ignored.
- A HELLO with the same session id as the one that last brought the link up
  means the HELLO_ACK was lost: it is answered again without a reset.
  Frames sent in the meantime are recovered by retransmission.

Resetting zeroes the sequence numbers and the per-channel byte counts and
empties the retransmit buffer; the application then resends its MODEM, LINE
and GPIO state, and the codec its CREDIT state. Bytes that were in
unacknowledged frames at that moment are lost and counted; this is the only
way the link loses data.

Session ids must not repeat from one power-up to the next, or a restarted side
is mistaken for a lost HELLO_ACK and recovery waits for the retry limit (about
90 ms). The ESP32 uses its hardware random number generator. The FPGA comes
out of configuration in the same state every time, so it samples a
free-running counter at the first byte received from the ESP32, which arrives
asynchronously.

### 3.6 Flow control

Per-channel credit, needed because there are no handshake wires and because a
slow consumer on one channel must not stall the shared retransmission window.

- Each side counts the bytes it has sent and received on a channel (16-bit,
  wrapping). Both counts restart at zero whenever the link is (re)established.
- The receiver advertises `limit = bytes received + free FIFO space`. After a
  reset this is just the free space, so bytes still in the FIFO from before
  the reset are never counted twice.
- The sender may send while its count is below the limit; the limit is
  compared with signed 16-bit arithmetic, so it never moves backwards.
- A CREDIT frame goes out when the limit has advanced by half the FIFO; every
  STATUS frame repeats the limits of all channels that use credit.

Because the receiver never advertises more than it can hold, an accepted DATA
frame always fits, and the link itself never blocks.

### 3.7 Performance

A single keystroke is a 7-byte frame, 70 µs on the wire. With 64-byte frames
the link carries about 85 kB/s of payload (measured in the codec's host test), shared by all channels; that is
several times what a 10 MHz Z-80 can move through polled ACIAs.

## 4. FPGA design

New directory `Components/MUXLINK/`, instantiated from `MicrocomputerZ80CPM`
with the two pins brought out to `MrZ80.sv`. Everything is on `clk_sys`.

| Module | Job |
|--------|-----|
| `mux_phy` | UART transmitter and receiver; 2-FF synchroniser, majority-of-3 sampling at mid-bit, baud divider |
| `mux_deframer` | unstuffing, CRC check, header parse. Payload is written into the destination FIFO speculatively; the write pointer commits on a good CRC and expected `NS`, and rolls back otherwise |
| `mux_framer` | header, stuffing and CRC generation, streaming |
| `mux_arq` | sequence numbers, retransmit buffer (8 slots of 128 bytes, one M10K), timers, HELLO state machine, link up/down |
| `mux_sched` | picks the next frame: link control, then CREDIT, MODEM/LINE, GPIO, then DATA round-robin over channels with credit and data |
| `mux_acia` ×4 | 6850 register face and FIFOs for one channel |
| `mux_gpio` | shadow registers, change detection, interrupt |
| `mux_regs` | link status and index/data registers |

### 4.1 `mux_acia`

The register face of `bufferedUART.vhd` with the shift registers replaced by
FIFOs (TX 256 bytes, RX 512 bytes, block RAM).

| Status bit | Meaning here |
|------------|--------------|
| 0 RDRF | RX FIFO not empty |
| 1 TDRE | TX FIFO has room |
| 2 nDCD | from the peer's MODEM frame (TCP connected, browser attached, or the UART's DCD pin); high when the link is down |
| 3 nCTS | from the peer's MODEM frame; low when the endpoint has no CTS |
| 7 IRQ | as the 6850, from the control register's interrupt enables |

- Control-register master reset (`03`) behaves as on `$82/$83` and also
  empties both FIFOs.
- The control register's RTS field is sent to the peer as a MODEM frame; a
  hardware UART endpoint drives its RTS pin from it (R4).
- Word format bits and the per-channel baud register (section 4.3) are sent
  as a LINE frame.
- **Link down (R10):** transmitted bytes are discarded and TDRE stays set, so
  software never hangs on a dead port. A sticky status bit records it.
- Interrupt outputs join the existing `n_INT` AND chain, on the same footing
  as `n_int1`/`n_int2` once those are wired.

### 4.2 Port map

One free 16-port block, `$40`–`$4F` (owner-approved 2026-11-16). (`$40` is also where RC2014 software
expects a second ACIA.)

| Ports | Device |
|-------|--------|
| `$40/$41` | ACIA port 1: control-status / data (ESP32 UART A by default) |
| `$42/$43` | ACIA port 2 (ESP32 UART B) |
| `$44/$45` | ACIA port 3 (TCP) |
| `$46/$47` | ACIA port 4 (web console) |
| `$48` | link status (R) / control (W) |
| `$49` | link error counter, clears on read |
| `$4A/$4B` | channel register index / data |
| `$4C/$4D` | GPIO register index / data |
| `$4E/$4F` | reserved (FujiNet) |

`$48` read: bit 0 link up, 1 peer version accepted, 2 sticky CRC error,
3 sticky retransmission, 4 sticky link-reset, 7 interrupt pending.
`$48` write: bit 0 link enable, 1 force link reset, 2 clear sticky bits,
6 GPIO interrupt enable, 7 link-change interrupt enable.

### 4.3 Channel registers (`$4A/$4B`)

Index is `channel × 8 + register`.

| Reg | Contents |
|-----|----------|
| 0–2 | baud rate, 24-bit little-endian; 0 means "use the ESP32's configured rate". Writing reg 2 sends the LINE frame |
| 3 | modem outputs override (DTR, break) |
| 4 | modem inputs as last reported |
| 5 | endpoint type the ESP32 has bound (read-only: none, UART, TCP, web, USB) |
| 6 | TX FIFO fill / 2, 7 = RX FIFO fill / 4 |

### 4.4 GPIO registers (`$4C/$4D`)

| Index | Register |
|-------|----------|
| 0, 1 | OUT low / high byte |
| 2, 3 | DIR (1 = output) |
| 4, 5 | PULL (1 = pull-up on) |
| 6, 7 | IN (read-only, as last reported) |
| 8, 9 | interrupt mask on input change |
| 10, 11 | changed flags, clear on read |

Writes change a local shadow and schedule one GPIO frame; several writes in
quick succession collapse into a single frame carrying the final state. Reads
return the shadow immediately. Input changes reach the Z-80 in about 1–2 ms.

### 4.5 Changes to existing files

- `MrZ80.sv`: OSD option (status bit 27); `USER_OUT[2]` and `[3]` muxed
  between the old RTS/CTS functions and the link; `serial_cts` forced to
  "clear to send" in link mode. **Done in phase 1.**
- `MicrocomputerZ80CPM.vhd`: `n_muxCS` decode for `$40`–`$4F`, data-bus mux,
  interrupt chain.
- `MrZ80.qsf`: the new source files. No pin changes.
- `HARDWARE.md` port map and `doc/architecture/block.dot`.

## 5. ESP32-S3 firmware

ESP-IDF, in a new top-level directory `esp32/`. The native USB port (GPIO 19/20)
runs the USB OTG peripheral with TinyUSB as a composite device of two CDC
serial ports (R13). That excludes the chip's USB-Serial-JTAG block, which
shares those pins, so the boot log and first flashing use UART0 through the
board's USB-UART bridge (top USB-C connector). Later updates go by OTA.

UART budget: the S3 has three. UART0 is the console, UART1 the link, UART2
hardware UART A. A second hardware UART is given up: the Z-80 already has its
own console port, and USB CDC and TCP supply more serial endpoints than there
are ports to bind. Pins 10-13 stay wired to a header on the PCB for future
use, which would need the console moved off UART0.

### 5.1 Components

| Component | Job |
|-----------|-----|
| `muxlink_codec` | framing, CRC, retransmission and credit logic in portable C with no IDF calls. Also compiled into the simulation lanes |
| `link_drv` | one UART at 1 Mbaud on the link pins; RX task (highest priority), TX task, timers; `VBUS_SENSE` and `PULLUP_EN` handling |
| `chan_router` | channel table; binds each channel to one endpoint |
| `ep_uart` | hardware UART A with optional RTS/CTS pins |
| `ep_usb` | the two USB CDC ports: a data port as a general endpoint, and the SSP console |
| `ep_tcp` | TCP listener (raw or telnet) and TCP client |
| `ep_web` | web console endpoint (WebSocket) |
| `gpio_svc` | applies OUT/DIR/PULL; reports IN on change, at most once per ms |
| `net` | Wi-Fi station, fallback access point for first-time setup, mDNS name |
| `web` | HTTP server: status, configuration, OTA, terminal page |
| `config` | settings in NVS |

Every endpoint implements the same small interface: write bytes, deliver
received bytes, set line parameters, set and report modem signals, and report
how many bytes it can accept.

### 5.2 Endpoint behaviour

| Endpoint | Data | DCD | Flow control |
|----------|------|-----|--------------|
| UART A/B | pins, at the baud from LINE or config | pin, or always on | ESP32 RTS pin dropped when the channel has no credit; CTS pin honoured by the UART and reported in MODEM |
| USB CDC data port | bytes both ways | host DTR/RTS reported in MODEM; the Z-80's modem outputs go back as CDC serial-state (DCD, DSR). Host-set baud is accepted and ignored: the pipe is USB full speed | no credit: NAKs the OUT endpoint, so the host stalls |
| USB CDC SSP port | channel 12, fixed binding | host attached (DTR) | as above |
| TCP listener | one client per port; later connections refused | client connected | no credit: stop reading the socket, TCP's own window does the rest |
| TCP client | Hayes-style dialer (`ATDT host:port`, `+++`, `ATH`) so CP/M terminal programs work unchanged | connected | as listener |
| Web console | WebSocket, binary | at least one browser attached | output is never blocked: with no browser it goes to the scrollback only |

### 5.3 Web interface (R8, R9)

| Path | Function |
|------|----------|
| `/` | status: link up/down, session count, CRC errors, retransmissions, per-channel binding, byte counts and modem state, GPIO state, Wi-Fi signal, uptime, firmware version |
| `/term` | browser terminal (xterm.js, served gzip-compressed from the firmware image) on the web console channel; a selector attaches it to another channel bound to a web endpoint |
| `/ws/term/<n>` | the terminal's WebSocket |
| `/config` | Wi-Fi, channel bindings, default baud rates, TCP ports, GPIO pin map, admin password |
| `/ota` | firmware upload |
| `/api/status`, `/api/config` | the same data as JSON |

- **Terminal:** a 16 kB scrollback ring is replayed to a browser when it
  attaches, so a reconnect shows recent output. Several browsers may attach;
  all see the output and any may type.
- **OTA:** two application partitions with rollback. A new image is marked
  good only after it has brought Wi-Fi up and served a page; otherwise the
  bootloader returns to the previous one. During the reboot the link drops and
  re-establishes; the Z-80 sees DCD drop on all four ports.
- **Access:** configuration and OTA require the admin password. The server is
  plain HTTP, intended for a home network.
- **First-time setup:** with no stored Wi-Fi credentials the ESP32 starts an
  access point serving `/config`.

### 5.4 Pins

Board: an ESP32-S3-N16R8 dev board with two USB-C connectors. The full header
view, reserved pins and reasoning are in `Hardware/esp32_pinout.md`; the
constants are in `esp32/include/muxlink_pins.h`.

| Function | GPIO |
|----------|------|
| link TX to FPGA `LINK_RX` / link RX from FPGA `LINK_TX` | 17 / 18 |
| `PULLUP_EN` / `VBUS_SENSE` | 8 / 9 |
| UART A: TX, RX, RTS, CTS | 4, 5, 6, 7 |
| UART B: TX, RX, RTS, CTS | 10, 11, 12, 13 |
| LED string data | 14 |
| GPIO pool (10 pins) | 1, 2, 15, 16, 21, 39-42, 47 |
| native USB: CDC data + CDC SSP | 19 (D-), 20 (D+) |
| console and flashing (bridge, UART0) | 43 / 44 |

Never used: 0, 3, 45, 46 (strapping), 26-37 (flash and octal PSRAM). 38 and
48 are left free because one of them drives the board's RGB LED.

## 6. Verification

| Stage | What it proves |
|-------|----------------|
| Host unit tests of `muxlink_codec` | framing, CRC, window arithmetic, credit wrap-around |
| Verilator: RTL against the same C codec, with a channel model that corrupts, drops and inserts bytes | interoperability; no loss or duplication under errors; recovery through link reset |
| GHDL: `mux_acia` on the Z-80 bus | 6850 behaviour, master reset, RomWBW's detection sequence |
| Hardware: pseudo-random loopback at 1 and 2 Mbaud for an hour | the electrical layer and pull-up value |
| Hardware: file transfer on each port with flow control stressed | end to end |

## 7. Phases

1. Electrical: adapter board, pull-up and power-sequencing circuit, loopback
   error test. *RTL (`mux_phy`, `mux_linktest`), bench (`make -C sim
   muxlink-phy`), test firmware (`esp32/linktest`) and adapter design
   written 2026-11-16; board not yet built, nothing run on hardware.*
2. Codec, retransmission and the Verilator lane, on both sides.
   *`muxlink_codec` (`esp32/components/muxlink_codec/`) written and passing
   its host tests (`make -C sim muxlink-codec`): framing, CRC, go-back-N,
   HELLO, credit, recovery from link loss, and a channel that corrupts, drops
   and inserts bytes. The FPGA side (`mux_deframer`, `mux_framer`, `mux_arq`)
   and the Verilator lane are not started.*
3. One ACIA port to hardware UART A; RomWBW sees the unit.
4. All four ports; UART B, TCP listener and client; modem signals and flow
   control.
5. Wi-Fi, web status, configuration and OTA.
6. Web console terminal.
7. GPIO.
8. Later: SSP console channel, 2 Mbaud, FujiNet.

## 8. Later: FujiNet

Not designed here. FujiNet's device protocol is command frames with a
checksum and ACK/NAK, which needs message boundaries and reliable delivery;
the link now provides the second, and channels 13–15 and ports `$4E/$4F` are
held for it. Keeping `muxlink_codec` free of IDF dependencies is what would
let the link become a bus inside the FujiNet firmware instead of porting
FujiNet into this one.

## 9. Decisions (owner, 2026-11-16)

1. The port block is `$40`-`$4F`.
2. Link down: transmitted bytes are discarded and TDRE stays set.
3. Channel bindings are changed only from the web interface; the Z-80 can
   read the bound endpoint type (channel register 5) but not change it.
4. Plain HTTP with an admin password is sufficient for configuration and OTA.

No questions are open.
