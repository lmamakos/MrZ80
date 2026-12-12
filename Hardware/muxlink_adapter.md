# MuxLink adapter: MiSTer user port to ESP32-S3

Electrical design for phase 1 of `doc/MUXLINK_DESIGN.md`. Status: **proposal,
not built or measured.** Component values are calculated, not verified.

## Circuit

```
MiSTer user port                                        ESP32-S3 (own 5 V supply)

pin 8  USER_IO[2]  LINK_TX  ---------------+----------- GPIO18  link RX
       (FPGA open-drain out)               |
                                          R1 470R
                                           |
                                           +----------- GPIO8   PULLUP_EN

pin 7  USER_IO[3]  LINK_RX  ------ R2 330R ------------ GPIO17  link TX

pin 1  +5 V  ------ R3 10k ------+---------------------- GPIO9   VBUS_SENSE
                                 |
                          R4 15k = C1 100n
                                 |
pin 4  GND  ---------------------+---------------------- GND
```

| Part | Value | Purpose |
|------|-------|---------|
| R1 | 470 Ω | pull-up that forms the rising edges of the FPGA's open-drain output. Fed from a GPIO, not the 3.3 V rail, so the firmware can remove it |
| R2 | 330 Ω | limits current into the FPGA pin if the ESP32 drives it while the FPGA is unpowered or still configuring |
| R3, R4 | 10 kΩ, 15 kΩ | divide the user port's 5 V to 3.0 V so the ESP32 can tell the MiSTer is powered |
| C1 | 100 nF | filters the sense line |

Nothing draws power from user-port pin 1 except the 0.2 mA sense divider.
The ESP32 takes its 5 V from the LED supply; the two grounds must be joined
through pin 4.

Pin numbers are those in the table at the top of `MrZ80.sv`. USB 3 breakout
boards often label the pins from the B-connector's point of view; confirm
each with a meter against the FPGA pin function before connecting.

## Why each value

- **R1.** The FPGA pin is set to maximum drive (`MrZ80.qsf`), so sinking
  3.3 V / 470 Ω = 7 mA is well inside its rating, and 7 mA is also a light
  load for the ESP32 pin feeding the resistor. With about 50 pF of cable and
  pin capacitance the time constant is 24 ns, a 10–90 % rise of about 52 ns:
  5 % of a bit at 1 Mbaud, 10 % at 2 Mbaud. The FPGA's own weak pull-up
  (roughly 25 kΩ) would give a rise of several hundred nanoseconds, which is
  why it cannot be relied on.
- **R2.** With 60 pF it adds a 20 ns time constant on the ESP32-to-FPGA line,
  which is negligible, and caps fault current at 10 mA.
- **R3/R4.** 5 V × 15/(10+15) = 3.0 V; at 4.75 V it is 2.85 V, above the
  ESP32's 2.5 V input-high threshold.

## Power sequencing

| MiSTer | ESP32 | What happens |
|--------|-------|--------------|
| on | on | normal operation |
| off | on | `VBUS_SENSE` low: firmware floats `PULLUP_EN` and its link TX, so nothing feeds the FPGA's pins |
| on | off | the FPGA's output only ever pulls low; its weak pull-ups can pass about 0.13 mA per pin into the ESP32, which is harmless |
| powering up | on | firmware attaches 50 ms after `VBUS_SENSE` rises; R2 covers the interval before the FPGA is configured |

## Build notes

- Keep the cable under about 30 cm, with the ground wire alongside the two
  signal wires.
- MiSTer I/O board DIP switch SW[1] must be off; on, it puts HDMI audio on
  `USER_IO[2]`.
- The ESP32 pin numbers match `esp32/linktest/main/linktest.c` and can be
  changed there. Board header view: `Hardware/esp32_pinout.md`. Avoid GPIO 0, 3, 45 and 46 (boot straps), 19 and 20 (native USB),
  43 and 44 (console) and 26–37 (flash and PSRAM).
- Give the ESP32 board its own bulk capacitor (470 µF or more) close to its
  5 V input, since it shares a supply with the LED string.

## Loopback test

1. Build the core and set OSD **User Port ESP Link** to **Loopback Test**.
   No boot ROM needs to be loaded. The FPGA now echoes every byte.
2. Flash `esp32/linktest` and open its console (the board's upper USB-C connector, the one with the USB-UART bridge). It prints totals once a
   second.
3. With a scope on GPIO18 at the ESP32, check:
   - rise time (10–90 %) under 150 ns;
   - low level under 0.4 V;
   - no ringing that crosses mid-rail.
4. Leave it running for an hour. At roughly 70 kB/s that is about 2 × 10⁹
   bits; **pass is zero short bursts and zero bit errors**, which bounds the
   error rate below about 1.5 × 10⁻⁹.
5. Power-cycle each side on its own while the other stays up; the test must
   resume without intervention.
6. Repeat at 2 Mbaud (`LINK_BAUD` in the firmware, `CLK_DIV(25)` on
   `mux_linktest` in `MrZ80.sv`). This is informative; 1 Mbaud is the
   requirement.

Reading failures:

| Symptom | Likely cause |
|---------|--------------|
| MiSTer user LED flashes | the FPGA saw a framing error: the ESP32-to-FPGA line is bad |
| bit errors, LED dark | the FPGA-to-ESP32 line: check R1 and the rise time |
| every burst short, nothing received | wiring, OSD option off, or SW[1] on |
| "link pins floated" on the console | `VBUS_SENSE` is not seeing the MiSTer's 5 V |
