# ESP32-S3 board: header view and pin allocation

Board: ESP32-S3-N16R8 module (16 MB flash, 8 MB **octal** PSRAM) on a dev board
with two USB-C connectors, a BOOT and a reset button and an RGB LED. Its
header labels differ from Espressif's DevKitC-1 (`G13`/`G14` are on the
top row, `G19`/`G20` on the bottom), so use this table, not a DevKitC-1
drawing. Read from a photo of the board; check against the silkscreen before
ordering the PCB.

Orientation: antenna end on the left, USB-C connectors on the right, pin 1 at
the left. Same signal names as `esp32/include/muxlink_pins.h`.

## Top header (left to right, 21 pins)

| # | Label | Use |
|---|-------|-----|
| 1 | GND | |
| 2 | G1 | pool |
| 3 | G2 | pool |
| 4 | TX0 (G43) | UART0 console, wired to the top USB-C's bridge; keep off the PCB |
| 5 | RX0 (G44) | UART0, as above |
| 6 | G42 | pool |
| 7 | G41 | pool |
| 8 | G40 | pool |
| 9 | G39 | pool |
| 10 | G38 | free (maybe the RGB LED) |
| 11-13 | G37, G36, G35 | **reserved**: octal PSRAM |
| 14 | G0 | **BOOT button**; unused |
| 15 | G45 | strapping; unused |
| 16 | G48 | free (maybe the RGB LED) |
| 17 | G47 | pool |
| 18 | G21 | pool |
| 19 | G14 | `LED_DATA` |
| 20 | G13 | `UB_CTS` |
| 21 | 5VIN | 5 V for the LED level shifter and the board |

## Bottom header (left to right, 21 pins)

| # | Label | Use |
|---|-------|-----|
| 1 | GND | |
| 2 | 3V3 | |
| 3 | EN | reset |
| 4 | G4 | `UA_TX` |
| 5 | G5 | `UA_RX` |
| 6 | G6 | `UA_RTS` |
| 7 | G7 | `UA_CTS` |
| 8 | G15 | pool |
| 9 | G16 | pool |
| 10 | G17 | `LINK_TX` (to FPGA `LINK_RX` through 330 ohm) |
| 11 | G18 | `LINK_RX` (from FPGA `LINK_TX`) |
| 12 | G8 | `PULLUP_EN` |
| 13-14 | G19, G20 | native USB (lower USB-C): two CDC ports |
| 15 | G3 | strapping; unused |
| 16 | G46 | strapping; unused |
| 17 | G9 | `VBUS_SENSE` |
| 18 | G10 | `UB_TX` (see UARTs) |
| 19 | G11 | `UB_RX` |
| 20 | G12 | `UB_RTS` (faces G13 `UB_CTS` across the board) |
| 21 | 3V3 | |

## Rules behind the allocation

- **Never used:** G26-G32 (flash), G33-G37 (octal PSRAM; G35-G37 are on the
  header but dead), and the strapping pins G0, G3, G45, G46.
- **Fixed-function pins avoided for link signals.** The ESP32-S3 routes UARTs
  through the GPIO matrix, so any free pin carries 1 Mbaud; the link needs no
  special pin.
- **JTAG pads G39-G42** are plain GPIO unless the JTAG-select eFuse is
  burned; they serve the pool (USB-Serial-JTAG is not available: the native port runs TinyUSB).
- **Link group** G17, G18, G8 are adjacent on the bottom header with G9 (the
  link's only other signal) a few pins on, so the adapter circuit (pull-up,
  330 ohm, divider) sits at one spot. `PULLUP_EN` needs a 100 kohm pull-down:
  a GPIO floats during reset and would otherwise feed the FPGA's pin.
- **LED:** G14 is next to `5VIN`, where the 74AHCT125 level shifter takes its
  supply. The LED string needs its own 5 V feed, not through the board.
- **Pool:** 10 pins (G1, G2, G15, G16, G21, G39-G42, G47), what the board leaves after everything else. Strapping pins are left alone.

## USB and UARTs

- **Top USB-C:** a USB-UART bridge on UART0 (G43/G44): boot log and first
  flash. Keep G43/G44 off the PCB.
- **Lower USB-C:** wired to G19/G20. The firmware runs two CDC serial ports on
  it with TinyUSB (one a general endpoint for the Z-80, one for the SSP
  console), which excludes the built-in USB-Serial-JTAG block. If a bad image
  leaves the native port unusable, flash through the top connector.
- **UARTs:** the S3 has three. UART0 console, UART1 link, UART2 hardware
  serial A. UART B (G10-G13) stays wired on the PCB but cannot run until the
  console gives up UART0.

## To verify on the real board

- **On-board RGB LED:** on G48 or G38 depending on board revision, so neither
  is in the pool. Once found, it can serve as a link-status light.
