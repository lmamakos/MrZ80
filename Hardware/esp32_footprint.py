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
ROW_SPACING = 25.4          # centre to centre across the two rows; checked on the board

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
    ("G14", 14, "led", "LED_DATA", "to 74AHCT125 input (10k pull-down); 330R series at the string"),
    ("G13", 13, "uartb", "UB_CTS", "parked: to a 4-pin header, nothing else"),
    ("5VIN", None, "pwr", "+5V_ESP", "from +5V_SUPPLY; optional diode footprint, bridged by a jumper"),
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
    H = top + px(ROW_SPACING) + 270 + 230
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" '
         f'font-family="Helvetica,Arial,sans-serif">',
         f'<rect width="100%" height="100%" fill="white"/>',
         f'<text x="20" y="30" font-size="20" font-weight="bold">ESP32-S3 board footprint: pin functions</text>',
         f'<text x="20" y="52" font-size="12" fill="#444">Top view (component side), '
         f'USB-C ends to the right, pin 1 at the left of each row. 2 x 21 pins at 2.54 mm; '
         f'row spacing {ROW_SPACING} mm (checked on the board).</text>']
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
    ly = H - 215 + 15
    notes = ["External parts (values from Hardware/muxlink_adapter.md):",
             "LINK_TX: 330R to user-port pin 7.   LINK_RX: user-port pin 8; 470R from PULLUP_EN pulls it up.",
             "PULLUP_EN: feeds the 470R; 100k to GND so it is off during reset.",
             "VBUS_SENSE: 10k from user-port +5 V, 15k to GND, 100n to GND.",
             "LED_DATA: 74AHCT125 on +5V_SUPPLY, 10k pull-down on its input, 330R in series at the string.",
             "UA_*: 3.3 V logic header.  UB_*: 4-pin header, no firmware yet.  POOL0-9: Z-80 GPIO connector.",
             "Power: +5V_SUPPLY -> optional diode footprint, bridged by a solder jumper -> +5V_ESP, wired from the supply terminals.",
             "  Break VBUS in the USB cables from the internal hub.  Do not drive the 3V3 pins.  Join GND to user-port pin 4."]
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


# ---- KiCad library output ------------------------------------------------
LIB = "MrZ80_ESP32"
PART = "ESP32-S3-N16R8_Board"
FP = "ESP32-S3-N16R8_Board_2x21_P2.54mm"


def all_pins():
    """(pad number, header, label, gpio, group, net, note) for all 42 pads.
    Top row is pads 1-21, bottom row 22-42, both left to right."""
    out = []
    for i, p in enumerate(TOP):
        out.append((i + 1, "top", *p))
    for i, p in enumerate(BOTTOM):
        out.append((i + 22, "bottom", *p))
    return out


def sym_pin_name(label, gpio, net):
    if net:
        return f"{net} (G{gpio})" if gpio is not None and net not in ("GND", "+5V_ESP") else net
    if gpio is not None:
        return f"NC (G{gpio})"
    return label


def kicad_sym():
    """Symbol: link, serial A and power on the left; LED, serial B and the pool
    on the right; unconnected pins along the bottom."""
    left_order = ["GND", "+5V_ESP", None, "LINK_TX", "LINK_RX", "PULLUP_EN", "VBUS_SENSE",
                  None, "UA_TX", "UA_RX", "UA_RTS", "UA_CTS"]
    right_order = ["LED_DATA", None, "UB_TX", "UB_RX", "UB_RTS", "UB_CTS", None] + \
                  [f"POOL{i}" for i in range(10)]
    pins = all_pins()
    by_net = {}
    for pad, hdr, lab, gpio, grp, net, note in pins:
        by_net.setdefault(net, []).append((pad, hdr, lab, gpio, grp, net, note))
    rows = max(len(left_order), len(right_order))
    half_h = (rows + 1) * 2.54 / 2
    half_h = round(half_h / 2.54) * 2.54
    bottom = [p for p in pins if p[5] in ("nc",) or p[4] == "nc"]
    bottom = [p for p in pins if p[6] == "nc" or (p[6] == "" and p[5] is None) or p[5] in ("3V3", "EN")]
    bottom = [p for p in pins if p[6] == "nc"]
    half_w = 22.86

    def pin(kind, x, y, ang, name, num):
        return (f'      (pin {kind} line (at {x:.2f} {y:.2f} {ang}) (length 2.54)\n'
                f'        (name "{name}" (effects (font (size 1.27 1.27))))\n'
                f'        (number "{num}" (effects (font (size 1.27 1.27)))))\n')

    def kind(grp, net, gpio):
        if net in ("GND", "+5V_ESP"):
            return "power_in"
        if grp == "nc" and net == "":
            return "no_connect" if gpio is not None else "passive"
        if net == "PULLUP_EN":
            return "output"
        return "bidirectional"

    body = ""
    used = set()
    y = half_h - 2.54
    for net in left_order:
        if net is None:
            y -= 2.54
            continue
        for pad, hdr, lab, gpio, grp, n, note in by_net[net]:
            body += pin(kind(grp, n, gpio), -(half_w + 2.54), y, 0, sym_pin_name(lab, gpio, n), pad)
            used.add(pad)
            y -= 2.54
    y = half_h - 2.54
    for net in right_order:
        if net is None:
            y -= 2.54
            continue
        for pad, hdr, lab, gpio, grp, n, note in by_net[net]:
            body += pin(kind(grp, n, gpio), half_w + 2.54, y, 180, sym_pin_name(lab, gpio, n), pad)
            used.add(pad)
            y -= 2.54
    rest = [p for p in pins if p[0] not in used]       # NC, 3V3, EN
    x0 = -(len(rest) - 1) * 2.54 / 2
    for k, (pad, hdr, lab, gpio, grp, n, note) in enumerate(rest):
        nm = sym_pin_name(lab, gpio, n)
        body += pin(kind(grp, n, gpio), x0 + k * 2.54, -(half_h + 2.54), 90, nm, pad)
    props = [("Reference", "U", 0, half_h + 3.0), ("Value", PART, 0, half_h + 5.5),
             ("Footprint", f"{LIB}:{FP}", 0, 0), ("Datasheet", "", 0, 0),
             ("Description", "ESP32-S3-N16R8 dev board (two USB-C) on two 1x21 headers; "
              "pin names are the MuxLink nets, see Hardware/esp32_pinout.md", 0, 0)]
    out = ['(kicad_symbol_lib\n  (version 20231120)\n  (generator "esp32_footprint.py")\n'
           '  (generator_version "1.0")\n',
           f'  (symbol "{PART}"\n    (exclude_from_sim no)\n    (in_bom yes)\n    (on_board yes)\n']
    for name, val, x, yy in props:
        hide = "" if name in ("Reference", "Value") else " hide"
        out.append(f'    (property "{name}" "{val}" (at {x} {yy:.2f} 0)\n'
                   f'      (effects (font (size 1.27 1.27)){hide}))\n')
    out.append(f'    (symbol "{PART}_0_1"\n      (rectangle (start {-half_w} {half_h}) (end {half_w} {-half_h})\n'
               f'        (stroke (width 0.254) (type default)) (fill (type background))))\n')
    out.append(f'    (symbol "{PART}_1_1"\n{body}    )\n  )\n)\n')
    return "".join(out)


def kicad_mod():
    """Footprint: two rows of 21 through-hole pads, origin at pad 1.  The dev
    board plugs into two 1x21 female headers soldered here."""
    L = []
    a = L.append
    a(f'(footprint "{FP}"\n  (version 20240108)\n  (generator "esp32_footprint.py")\n'
      f'  (generator_version "1.0")\n  (layer "F.Cu")\n'
      f'  (descr "ESP32-S3-N16R8 dev board with 2 x 21 pins at 2.54 mm, plugged into female headers. '
      f'Row spacing {ROW_SPACING} mm, checked on the board; outline traced from a photo.")\n'
      f'  (tags "ESP32-S3 devkit header 2x21")\n')
    font = '(effects (font (size 1 1) (thickness 0.15)))'
    a(f'  (property "Reference" "REF**" (at 25.4 -4 0) (layer "F.SilkS") {font})\n')
    a(f'  (property "Value" "{FP}" (at 25.4 {ROW_SPACING + 4:.1f} 0) (layer "F.Fab") {font})\n')
    a('  (attr through_hole)\n')

    def line(x1, y1, x2, y2, layer, w=0.12, typ="solid"):
        a(f'  (fp_line (start {x1:.3f} {y1:.3f}) (end {x2:.3f} {y2:.3f}) '
          f'(stroke (width {w}) (type {typ})) (layer "{layer}"))\n')

    def rect(x1, y1, x2, y2, layer, w=0.12, typ="solid"):
        a(f'  (fp_rect (start {x1:.3f} {y1:.3f}) (end {x2:.3f} {y2:.3f}) '
          f'(stroke (width {w}) (type {typ})) (fill none) (layer "{layer}"))\n')

    xr = 20 * PITCH
    # silkscreen: the two header strips, with a pin 1 notch
    for y in (0, ROW_SPACING):
        rect(-1.27, y - 1.27, xr + 1.27, y + 1.27, "F.SilkS")
    a(f'  (fp_text user "1" (at -2.6 0 0) (layer "F.SilkS") {font})\n')
    a(f'  (fp_text user "USB-C ends" (at {xr + 8:.1f} {ROW_SPACING / 2:.1f} 90) (layer "F.SilkS") {font})\n')
    a(f'  (fp_text user "ANTENNA" (at -5.7 {ROW_SPACING / 2:.1f} 90) (layer "F.SilkS") {font})\n')
    # board outline (approximate, from a photo): fab and courtyard
    x0, x1, y0, y1 = -9.4, xr + 5.8, -2.0, ROW_SPACING + 0.7
    rect(x0, y0, x1, y1, "F.Fab", 0.1, "dash")
    rect(x0 - 0.25, y0 - 0.25, x1 + 0.25, y1 + 0.25, "F.CrtYd", 0.05)
    # antenna: keep copper and ground pour out of this region
    rect(x0, 3.0, -2.0, 21.5, "Dwgs.User", 0.1, "dash")
    a(f'  (fp_text user "ANTENNA KEEP-OUT: no copper, no pour" (at -5.7 12.2 90) (layer "Dwgs.User") {font})\n')
    for pad, hdr, lab, gpio, grp, net, note in all_pins():
        i = (pad - 1) % 21
        y = 0 if hdr == "top" else ROW_SPACING
        shape = "rect" if i == 0 else "circle"
        a(f'  (pad "{pad}" thru_hole {shape} (at {i * PITCH:.2f} {y:.2f}) (size 1.7 1.7) '
          f'(drill 1.0) (layers "*.Cu" "*.Mask"))\n')
    a(')\n')
    return "".join(L)


def write_kicad():
    d = os.path.join(HERE, "kicad")
    pretty = os.path.join(d, f"{LIB}.pretty")
    os.makedirs(pretty, exist_ok=True)
    open(os.path.join(d, f"{LIB}.kicad_sym"), "w").write(kicad_sym())
    open(os.path.join(pretty, f"{FP}.kicad_mod"), "w").write(kicad_mod())


def main():
    bad = check_header()
    if bad:
        print("pin data disagrees with muxlink_pins.h:\n  " + "\n  ".join(bad))
        if "--check" in sys.argv:
            sys.exit(1)
    elif "--check" in sys.argv:
        print("pins agree with esp32/include/muxlink_pins.h")
    write_kicad()
    open(os.path.join(HERE, "esp32_footprint.svg"), "w").write(svg() + "\n")
    with open(os.path.join(HERE, "esp32_pins.csv"), "w", newline="\n") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["header", "position", "silkscreen", "gpio", "net", "group", "note"])
        for name, pins in (("top", TOP), ("bottom", BOTTOM)):
            for i, (lab, gpio, grp, net, note) in enumerate(pins):
                w.writerow([name, i + 1, lab, "" if gpio is None else gpio,
                            net or "NC", grp, note])


main()
