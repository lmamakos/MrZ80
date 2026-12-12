#!/usr/bin/env python3
"""Generate the ESP32-S3 board footprint drawing and pin/net table.

    python3 Hardware/esp32_footprint.py          # writes esp32_footprint.svg, esp32_pins.csv
    python3 Hardware/esp32_footprint.py --check  # also fail if the pin data disagrees
                                                 # with esp32/include/muxlink_pins.h

The tables below are the single source for the drawing and the CSV.  View is
from the top (component side) with the USB-C ends to the right, pin 1 at the
left of each row; the board plugs into two 1x21 female headers, so the PCB
footprint has the same orientation.
"""
import csv, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PITCH = 2.54
ROW_SPACING = 25.4          # nominal for this board family; MEASURE before layout

# group -> (colour, meaning)
G = {
    "link":  ("#1f6fd1", "MuxLink to FPGA"),
    "uarta": ("#2a9d3f", "hardware serial A"),
    "uartb": ("#9bd3a5", "serial B, parked (wired, no firmware)"),
    "led":   ("#e08a00", "LED string"),
    "pool":  ("#17a2b8", "GPIO pool"),
    "pwr":   ("#d62828", "power"),
    "gnd":   ("#222222", "ground"),
    "nc":    ("#b0b0b0", "leave unconnected"),
}

# (header label, GPIO or None, group, net, note)
TOP = [
    ("GND", None, "gnd", "GND", ""),
    ("G1", 1, "pool", "POOL0", "to Z-80 GPIO connector"),
    ("G2", 2, "pool", "POOL1", "to Z-80 GPIO connector"),
    ("TX0", 43, "nc", "", "UART0 console; wired to the board's USB-UART bridge"),
    ("RX0", 44, "nc", "", "UART0 console; wired to the board's USB-UART bridge"),
    ("G42", 42, "pool", "POOL8", "JTAG pad, plain GPIO here"),
    ("G41", 41, "pool", "POOL7", "JTAG pad, plain GPIO here"),
    ("G40", 40, "pool", "POOL6", "JTAG pad, plain GPIO here"),
    ("G39", 39, "pool", "POOL5", "JTAG pad, plain GPIO here"),
    ("G38", 38, "nc", "", "free; may be the on-board RGB LED"),
    ("G37", 37, "nc", "", "octal PSRAM, unusable"),
    ("G36", 36, "nc", "", "octal PSRAM, unusable"),
    ("G35", 35, "nc", "", "octal PSRAM, unusable"),
    ("G0", 0, "nc", "", "BOOT button, strapping"),
    ("G45", 45, "nc", "", "strapping"),
    ("G48", 48, "nc", "", "free; may be the on-board RGB LED"),
    ("G47", 47, "pool", "POOL9", "to Z-80 GPIO connector"),
    ("G21", 21, "pool", "POOL4", "to Z-80 GPIO connector"),
    ("G14", 14, "led", "LED_DATA", "to 74AHCT125 input; 330R series at the string"),
    ("G13", 13, "uartb", "UB_CTS", "parked: to a 4-pin header, nothing else"),
    ("5VIN", None, "pwr", "+5V_ESP", "supply from the 5 V that feeds the LED string"),
]
BOTTOM = [
    ("GND", None, "gnd", "GND", "join to MiSTer user-port pin 4 ground"),
    ("3V3", None, "nc", "", "board regulator output; not used"),
    ("EN", None, "nc", "", "reset; optional test point or button"),
    ("G4", 4, "uarta", "UA_TX", "to serial A header, 3.3 V logic"),
    ("G5", 5, "uarta", "UA_RX", "to serial A header, 3.3 V logic"),
    ("G6", 6, "uarta", "UA_RTS", "to serial A header, 3.3 V logic"),
    ("G7", 7, "uarta", "UA_CTS", "to serial A header, 3.3 V logic"),
    ("G15", 15, "pool", "POOL2", "to Z-80 GPIO connector"),
    ("G16", 16, "pool", "POOL3", "to Z-80 GPIO connector"),
    ("G17", 17, "link", "LINK_TX", "ESP to FPGA: 330R (R2) to user-port pin 7"),
    ("G18", 18, "link", "LINK_RX", "FPGA to ESP: user-port pin 8, 470R (R1) pull-up to PULLUP_EN"),
    ("G8", 8, "link", "PULLUP_EN", "feeds R1 470R; add 100k pull-down to GND"),
    ("G19", 19, "nc", "", "native USB D-; wired to the lower USB-C"),
    ("G20", 20, "nc", "", "native USB D+; wired to the lower USB-C"),
    ("G3", 3, "nc", "", "strapping"),
    ("G46", 46, "nc", "", "strapping"),
    ("G9", 9, "link", "VBUS_SENSE", "10k from user-port +5 V, 15k to GND, 100n to GND"),
    ("G10", 10, "uartb", "UB_TX", "parked: to a 4-pin header, nothing else"),
    ("G11", 11, "uartb", "UB_RX", "parked: to a 4-pin header, nothing else"),
    ("G12", 12, "uartb", "UB_RTS", "parked: to a 4-pin header, nothing else"),
    ("3V3", None, "nc", "", "board regulator output; not used"),
]
assert len(TOP) == 21 and len(BOTTOM) == 21


def check_header():
    """The nets above must match esp32/include/muxlink_pins.h."""
    src = open(os.path.join(HERE, "..", "esp32", "include", "muxlink_pins.h")).read()
    d = {m[0]: int(m[1]) for m in re.findall(r"#define\s+(PIN_\w+)\s+(\d+)", src)}
    want = {"LINK_TX": "PIN_LINK_TX", "LINK_RX": "PIN_LINK_RX",
            "PULLUP_EN": "PIN_PULLUP_EN", "VBUS_SENSE": "PIN_VBUS_SENSE",
            "UA_TX": "PIN_UA_TX", "UA_RX": "PIN_UA_RX", "UA_RTS": "PIN_UA_RTS",
            "UA_CTS": "PIN_UA_CTS", "UB_TX": "PIN_UB_TX", "UB_RX": "PIN_UB_RX",
            "UB_RTS": "PIN_UB_RTS", "UB_CTS": "PIN_UB_CTS", "LED_DATA": "PIN_LED_DATA"}
    nets = {p[3]: p[1] for p in TOP + BOTTOM if p[3]}
    bad = [f"{n}: drawing GPIO{nets.get(n)} header GPIO{d[k]}" for n, k in want.items()
           if nets.get(n) != d[k]]
    pool = [int(x) for x in re.search(r"MXL_POOL_PINS\s*\{([^}]*)\}", src).group(1).split(",")]
    got = [nets.get(f"POOL{i}") for i in range(len(pool))]
    if got != pool:
        bad.append(f"pool: drawing {got} header {pool}")
    return bad


def svg():
    S = 12.0                                  # px per mm
    px = lambda mm: mm * S
    left, top = 150, 270
    W = left + px(20 * PITCH) + 330
    H = top + px(ROW_SPACING) + 270 + 215
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" '
         f'font-family="Helvetica,Arial,sans-serif">',
         f'<rect width="100%" height="100%" fill="white"/>',
         f'<text x="20" y="30" font-size="20" font-weight="bold">ESP32-S3 board footprint: pin functions</text>',
         f'<text x="20" y="52" font-size="12" fill="#444">Top view (component side), '
         f'USB-C ends to the right, pin 1 at the left of each row. 2 x 21 pins at 2.54 mm; '
         f'row spacing {ROW_SPACING} mm nominal, MEASURE the real board.</text>']
    # approximate board outline (from the photo): antenna overhang left, USB right
    x0, x1 = left - px(9.4), left + px(20 * PITCH + 5.8)
    y0, y1 = top - px(2.0), top + px(ROW_SPACING + 0.7)
    o.append(f'<rect x="{x0:.0f}" y="{y0:.0f}" width="{x1-x0:.0f}" height="{y1-y0:.0f}" rx="6" '
             f'fill="#f4f4f4" stroke="#777" stroke-dasharray="6 4"/>')
    o.append(f'<text x="{x0+8:.0f}" y="{(y0+y1)/2:.0f}" font-size="12" fill="#a00">'
             f'<tspan x="{x0+8:.0f}">ANTENNA END</tspan>'
             f'<tspan x="{x0+8:.0f}" dy="15">no copper or</tspan>'
             f'<tspan x="{x0+8:.0f}" dy="15">ground pour</tspan></text>')
    # board features, schematic only
    mx0, mx1 = left + px(3 * PITCH), left + px(8.6 * PITCH)
    o.append(f'<rect x="{mx0:.0f}" y="{top+px(4):.0f}" width="{mx1-mx0:.0f}" height="{px(17):.0f}" '
             f'fill="#d8d8d8" stroke="#999"/>'
             f'<text x="{(mx0+mx1)/2:.0f}" y="{top+px(ROW_SPACING/2):.0f}" font-size="13" '
             f'text-anchor="middle" fill="#555">ESP32-S3-N16R8 module</text>')
    ux = x1 - px(7.5)
    for name, yy in (("USB-C  UART0 bridge (console, flash)", top + px(3.5)),
                     ("USB-C  native USB (G19/G20)", top + px(15.5))):
        o.append(f'<rect x="{ux:.0f}" y="{yy:.0f}" width="{px(9):.0f}" height="{px(8):.0f}" '
                 f'fill="#cfd8e3" stroke="#789"/>')
        parts = name.split("  ")
        o.append(f'<text x="{ux-6:.0f}" y="{yy+px(4)-2:.0f}" font-size="11" text-anchor="end" '
                 f'fill="#345">{parts[0]}</text><text x="{ux-6:.0f}" y="{yy+px(4)+11:.0f}" '
                 f'font-size="11" text-anchor="end" fill="#345">{parts[1]}</text>')
    bx = left + px(9.4 * PITCH)
    o.append(f'<text x="{bx:.0f}" y="{top+px(ROW_SPACING/2):.0f}" font-size="11" fill="#777">'
             f'(RGB LED, BOOT and reset</text><text x="{bx:.0f}" y="{top+px(ROW_SPACING/2)+14:.0f}" '
             f'font-size="11" fill="#777">buttons are on the board)</text>')

    def row(pins, y, up, tag):
        for i, (label, gpio, grp, net, note) in enumerate(pins):
            x = left + px(i * PITCH)
            col = G[grp][0]
            o.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="7" fill="{col}" stroke="black"/>')
            if i == 0:
                o.append(f'<rect x="{x-9:.1f}" y="{y-9:.1f}" width="18" height="18" fill="none" '
                         f'stroke="black" stroke-width="2"/>')
            inner = y + (20 if up else -12)
            o.append(f'<text x="{x:.1f}" y="{inner:.0f}" font-size="9" text-anchor="middle" '
                     f'fill="#666">{tag}{i+1}</text>')
            name = net if net else "NC"
            sign = -1 if up else 1
            ty = y + sign * 16
            rot = -90 if up else 90
            o.append(f'<g transform="translate({x+4:.1f},{ty:.1f}) rotate({rot})">'
                     f'<text font-size="13" font-weight="bold" fill="{col if grp not in ("uartb","nc") else "#555"}">{name}</text>'
                     f'<text x="0" y="-0" font-size="10" fill="#555" '
                     f'transform="translate(118,0)">{label}</text></g>')
    row(TOP, top, True, "T")
    row(BOTTOM, top + px(ROW_SPACING), False, "B")

    # legend
    ly = H - 215
    notes = ["External parts (values from Hardware/muxlink_adapter.md):",
             "LINK_TX: 330R to user-port pin 7.   LINK_RX: user-port pin 8; 470R from PULLUP_EN pulls it up.",
             "PULLUP_EN: feeds the 470R; 100k to GND so it is off during reset.",
             "VBUS_SENSE: 10k from user-port +5 V, 15k to GND, 100n to GND.",
             "LED_DATA: 74AHCT125 on +5V_ESP, 330R in series at the string; give the string its own 5 V feed.",
             "UA_*: 3.3 V logic header.  UB_*: 4-pin header, no firmware yet.  POOL0-9: Z-80 GPIO connector.",
             "Power: +5V_ESP is the supply; do not back-feed the board's 3V3 pin.  Join GND to user-port pin 4."]
    for k, t in enumerate(notes):
        o.append(f'<text x="20" y="{ly-95+k*15}" font-size="11" fill="{"#000" if k else "#000"}" '
                 f'font-weight="{"bold" if k==0 else "normal"}">{t}</text>')
    ly += 60
    o.append(f'<text x="20" y="{ly}" font-size="13" font-weight="bold">Legend</text>')
    for k, (grp, (col, text)) in enumerate(G.items()):
        cx = 20 + (k % 4) * 230
        cy = ly + 22 + (k // 4) * 22
        o.append(f'<circle cx="{cx+7}" cy="{cy-4}" r="7" fill="{col}" stroke="black"/>'
                 f'<text x="{cx+20}" y="{cy}" font-size="12">{text}</text>')
    o.append(f'<text x="20" y="{ly+78}" font-size="11" fill="#555">Square pad = pin 1 of each '
             f'row. Outline is approximate, traced from a photo. Pin names after the net are the board silkscreen.</text>')
    o.append('</svg>')
    return "\n".join(o)


def main():
    bad = check_header()
    if bad:
        print("pin data disagrees with muxlink_pins.h:\n  " + "\n  ".join(bad))
        if "--check" in sys.argv:
            sys.exit(1)
    elif "--check" in sys.argv:
        print("pins agree with esp32/include/muxlink_pins.h")
    open(os.path.join(HERE, "esp32_footprint.svg"), "w").write(svg() + "\n")
    with open(os.path.join(HERE, "esp32_pins.csv"), "w", newline="\n") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["header", "position", "silkscreen", "gpio", "net", "group", "note"])
        for name, pins in (("top", TOP), ("bottom", BOTTOM)):
            for i, (lab, gpio, grp, net, note) in enumerate(pins):
                w.writerow([name, i + 1, lab, "" if gpio is None else gpio,
                            net or "NC", grp, note])


main()
