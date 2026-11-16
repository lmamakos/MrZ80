#!/usr/bin/env python3
"""fp_switch_interface.py -- draws Hardware/fp_switch_interface.svg, a representative
schematic of the front-panel switch interface: the clock-inactivity latch generator
and the first two 74HC165s (S0..S15) of the 9-chip chain, with a timing sketch and an
inset of the inputs that keep pull-downs (levers, encoder).  All logic +3.3 V; the
panel switches are SPDT between SW_HI (+3V3 through a limiting resistor) and GND, with
optional (DNP) pull-downs on the toggle inputs.

It documents the framing the FPGA side implements (ssp/rtl/fp_capture.v, R50) and
the assumptions it makes about the board (OQ-27 in doc/SSP_STATUS.md).  Component
values are illustrative -- check the 74HC123 datasheet curves at 3.3 V before building.

    python3 Hardware/fp_switch_interface.py      # -> Hardware/fp_switch_interface.svg
"""
import os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fp_switch_interface.svg")
W, H = 1700, 1660
INK, NET, NOTE, PWR = "#1f2328", "#0b5cad", "#57606a", "#b3261e"
DNP = "#8c959f"                                 # not fitted
el = []


def add(s):
    el.append(s)


def line(x1, y1, x2, y2, w=1.6, c=INK, dash=None):
    d = ' stroke-dasharray="%s"' % dash if dash else ""
    add('<line x1="%g" y1="%g" x2="%g" y2="%g" stroke="%s" stroke-width="%g"%s/>'
        % (x1, y1, x2, y2, c, w, d))


def wire(*pts, c=INK, w=1.6):
    add('<polyline points="%s" fill="none" stroke="%s" stroke-width="%g" '
        'stroke-linejoin="round"/>' % (" ".join("%g,%g" % p for p in pts), c, w))


def dot(x, y):
    add('<circle cx="%g" cy="%g" r="3.6" fill="%s"/>' % (x, y, INK))


def text(x, y, s, size=13, anchor="start", weight="normal", color=INK, italic=False):
    s = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    st = ' font-style="italic"' if italic else ""
    add('<text x="%g" y="%g" font-size="%g" text-anchor="%s" font-weight="%s" fill="%s"%s>%s</text>'
        % (x, y, size, anchor, weight, color, st, s))


def box(x, y, w, h, fill="#f6f8fa"):
    add('<rect x="%g" y="%g" width="%g" height="%g" rx="3" fill="%s" stroke="%s" '
        'stroke-width="2"/>' % (x, y, w, h, fill, INK))


def pin_l(bx, y, label, num, n=30):           # pin on a box's LEFT edge
    line(bx - n, y, bx, y)
    text(bx + 6, y + 4.5, label, 12)
    text(bx - 4, y - 4, num, 9.5, "end", color=NOTE)


def pin_r(bx, y, label, num, n=30):           # pin on a box's RIGHT edge
    line(bx, y, bx + n, y)
    text(bx - 6, y + 4.5, label, 12, "end")
    text(bx + 4, y - 4, num, 9.5, color=NOTE)


def pin_b(x, by, label, num, n=20):           # pin on a box's BOTTOM edge
    line(x, by, x, by + n)
    text(x, by - 7, label, 11, "middle")
    text(x + 4, by + 13, num, 9.5, color=NOTE)


def nc(x, y):
    line(x - 5, y - 5, x + 5, y + 5, 1.4)
    line(x - 5, y + 5, x + 5, y - 5, 1.4)


def gnd(x, y):                                 # ground symbol hanging from (x, y)
    line(x, y, x, y + 10)
    line(x - 9, y + 10, x + 9, y + 10, 1.8)
    line(x - 5.5, y + 14, x + 5.5, y + 14, 1.6)
    line(x - 2, y + 18, x + 2, y + 18, 1.4)


def gndsmall(x, y, c=INK):                     # compact ground for the switch rows
    line(x - 7, y, x + 7, y, 1.8, c)
    line(x - 4, y + 3.5, x + 4, y + 3.5, 1.5, c)
    line(x - 1.5, y + 7, x + 1.5, y + 7, 1.3, c)


def tag(x, y, label, side="left", color=PWR):  # power / net tag at a wire end
    if side == "left":
        text(x - 5, y + 4.5, label, 12, "end", "bold", color)
    elif side == "right":
        text(x + 5, y + 4.5, label, 12, "start", "bold", color)
    elif side == "up":
        line(x - 8, y, x + 8, y, 1.8, color)
        text(x, y - 6, label, 12, "middle", "bold", color)
    else:  # down
        line(x - 8, y, x + 8, y, 1.8, color)
        text(x, y + 16, label, 12, "middle", "bold", color)


def res_v(x, y1, y2, label=None, lside="right", half=14, c=INK, dash=None):
    m = (y1 + y2) / 2
    zig = [(x, y1), (x, m - half)]
    for i in range(6):
        zig.append((x + (6 if i % 2 == 0 else -6), m - half + (i + 0.5) * 2 * half / 6))
    zig += [(x, m + half), (x, y2)]
    d = ' stroke-dasharray="%s"' % dash if dash else ""
    add('<polyline points="%s" fill="none" stroke="%s" stroke-width="1.5" '
        'stroke-linejoin="round"%s/>' % (" ".join("%g,%g" % q for q in zig), c, d))
    if label:
        text(x + (11 if lside == "right" else -11), m + 4, label, 11,
             "start" if lside == "right" else "end", color=NOTE if c == INK else c)


def res_h(x1, x2, y, label=None):
    m = (x1 + x2) / 2
    zig = [(x1, y), (m - 14, y)]
    for i in range(6):
        zig.append((m - 14 + (i + 0.5) * 28 / 6, y + (6 if i % 2 == 0 else -6)))
    zig += [(m + 14, y), (x2, y)]
    wire(*zig, w=1.5)
    if label:
        text(m, y - 11, label, 11, "middle", color=NOTE)


def cap_h(x1, x2, y, label=None):
    m = (x1 + x2) / 2
    line(x1, y, m - 4, y)
    line(m + 4, y, x2, y)
    line(m - 4, y - 10, m - 4, y + 10, 2.2)
    line(m + 4, y - 10, m + 4, y + 10, 2.2)
    if label:
        text(m, y + 26, label, 11, "middle", color=NOTE)


def buf_right(x, y, w=56):                     # triangle, input x, output x+w
    add('<polygon points="%g,%g %g,%g %g,%g" fill="#f6f8fa" stroke="%s" stroke-width="2"/>'
        % (x, y - 22, x, y + 22, x + w, y, INK))


def buf_left(x, y, w=56):                      # triangle pointing left, input x, out x-w
    add('<polygon points="%g,%g %g,%g %g,%g" fill="#f6f8fa" stroke="%s" stroke-width="2"/>'
        % (x, y - 22, x, y + 22, x - w, y, INK))


def switch(x1, x2, y, label):                  # SPST toggle between x1 and x2
    add('<circle cx="%g" cy="%g" r="3" fill="white" stroke="%s" stroke-width="1.5"/>' % (x1 + 3, y, INK))
    add('<circle cx="%g" cy="%g" r="3" fill="white" stroke="%s" stroke-width="1.5"/>' % (x2 - 3, y, INK))
    line(x1 + 5, y - 1, x2 - 6, y - 13, 1.8)
    text((x1 + x2) / 2, y - 16, label, 11.5, "middle", "bold")


def spdt(x, y, label, centre=False):         # common at x (left), throws at x+57, y-/+12
    add('<circle cx="%g" cy="%g" r="3" fill="white" stroke="%s" stroke-width="1.5"/>' % (x, y, INK))
    for dy in (-12, 12):
        add('<circle cx="%g" cy="%g" r="3" fill="white" stroke="%s" stroke-width="1.5"/>'
            % (x + 54, y + dy, INK))
    if centre:
        line(x + 3, y, x + 44, y, 1.8)
    else:
        line(x + 3, y - 1, x + 50, y - 10, 1.8)
    text(x + 22, y - 18, label, 11.5, "middle", "bold")


def flag(x1, x2, y, label):                    # off-sheet connector, pointing right
    add('<polygon points="%g,%g %g,%g %g,%g %g,%g %g,%g" fill="#eef4fb" stroke="%s" '
        'stroke-width="1.4"/>' % (x1, y - 11, x2 - 10, y - 11, x2, y, x2 - 10, y + 11,
                                   x1, y + 11, NET))
    text((x1 + x2 - 10) / 2, y + 4.5, label, 11, "middle", color=NET)


def bar(s):                                    # overline every character
    return "".join(ch + "\u0305" for ch in s)


def netlabel(x, y, s, anchor="start"):
    text(x, y, s, 12, anchor, "bold", NET)


# ============================================================ title
add('<rect width="%d" height="%d" fill="white"/>' % (W, H))
text(40, 44, "MrZ80 front-panel switch interface — latch generation and the first 16 switches",
     22, weight="bold")
text(40, 70, "Representative schematic (R50).  All logic +3.3 V, no level shifting; panel switches are SPDT.  "
     "Framing as implemented by ssp/rtl/fp_capture.v: 72 clock pulses at 500 kHz, then ≥ 40 µs "
     "released; the board loads all switches while the clock is quiet.", 13, color=NOTE)

# ============================================================ J1 user port
box(40, 100, 160, 550, "#fbfbfb")
text(120, 124, "J1", 15, "middle", "bold")
text(120, 141, "MiSTer USER_IO", 11.5, "middle", color=NOTE)
for y, lab, num in ((180, "SCLK", "IO10 · USER_IO[5]"), (255, "+5V", "SNAC 5 V → LDO"),
                    (560, "SDATA", "IO11 · USER_IO[4]"), (610, "GND", "")):
    pin_r(200, y, lab, "", 30)
    text(194, y + 20, num, 9.5, "end", color=NOTE)
text(60, 300, "FPGA drives IO10", 11, color=NOTE)
text(60, 315, "open-drain: 0 = low,", 11, color=NOTE)
text(60, 330, "1 = released", 11, color=NOTE)
text(60, 360, "DIP SW[1] must be", 11, color=NOTE)
text(60, 375, "OFF on the DE10", 11, color=NOTE)
wire((230, 255), (250, 255))
add('<rect x="250" y="243" width="56" height="24" rx="2" fill="#f6f8fa" stroke="%s" stroke-width="1.6"/>' % INK)
text(278, 259, "LDO", 11, "middle", "bold")
wire((306, 255), (330, 255))
tag(330, 255, "+3V3", "right")
gnd(230, 610)

# ============================================================ clock input: pull-up + buffer
wire((230, 180), (300, 180))
dot(300, 180)
res_v(300, 105, 180, "R1 1 kΩ", "left")
tag(300, 105, "+3V3", "up")
wire((300, 180), (340, 180))
buf_right(340, 180, 58)
text(369, 150, "U1", 12, "middle", "bold")
text(369, 220, "74LVC1G17 (Schmitt)", 10.5, "middle", color=NOTE)
text(336, 176, "2", 9.5, "end", color=NOTE)
text(402, 174, "4", 9.5, color=NOTE)
add('<path d="M 356 185 h 6 v -10 h 6" fill="none" stroke="%s" stroke-width="1.2"/>' % INK)
wire((398, 180), (900, 180), c=INK)
netlabel(560, 173, "CLK")
text(410, 112, "R1: stiff pull-up for the open-drain pin (R49 P2); U1 squares the slow", 11, color=NOTE)
text(410, 127, "edges of a long cable before they clock nine chips (not a level shifter).", 11, color=NOTE)

# ============================================================ U2A: clock-quiet detector
dot(440, 180)
wire((440, 180), (440, 270))
box(470, 240, 150, 160)
text(545, 232, "U2A ½ 74HC123", 12.5, "middle", "bold")
pin_l(470, 270, "B", "2")
pin_l(470, 315, "/A", "1")
pin_l(470, 360, "/CLR", "3")
wire((440, 315), (425, 315))
gnd(425, 315)
tag(440, 360, "+3V3", "left")
pin_r(620, 270, "Q", "13")
pin_r(620, 380, "/Q", "4")
nc(650, 380)
text(545, 330, "retriggered by", 10.5, "middle", color=NOTE)
text(545, 344, "every CLK rise", 10.5, "middle", color=NOTE)
pin_b(510, 400, "Cext", "14")
pin_b(580, 400, "Rx/Cx", "15")
wire((510, 420), (510, 440))
wire((580, 420), (580, 440))
cap_h(510, 580, 440)
text(503, 444, "C1 1 nF", 11, "end", color=NOTE)
dot(580, 440)
res_v(580, 440, 505, "R3 47 kΩ", "left")
tag(580, 505, "+3V3", "down")
text(440, 540, "Tos ≈ 20 µs (values: 74HC123 curves at 3.3 V)", 11, color=NOTE)

# BUSY net between the two halves
wire((650, 270), (690, 270))
netlabel(655, 262, "BUSY")

# ============================================================ U2B: load pulse
box(720, 240, 130, 160)
text(785, 232, "U2B ½ 74HC123", 12.5, "middle", "bold")
pin_l(720, 270, "/A", "9")
pin_l(720, 315, "B", "10")
pin_l(720, 360, "/CLR", "11")
tag(690, 315, "+3V3", "left")
tag(690, 360, "+3V3", "left")
pin_r(850, 270, "Q", "5")
nc(880, 270)
pin_r(850, 350, "/Q", "12")
text(785, 330, "fires when the", 10.5, "middle", color=NOTE)
text(785, 344, "clock goes quiet", 10.5, "middle", color=NOTE)
pin_b(760, 400, "Cext", "6")
pin_b(820, 400, "Rx/Cx", "7")
wire((760, 420), (760, 440))
wire((820, 420), (820, 440))
cap_h(760, 820, 440)
text(753, 444, "C2 470 pF", 11, "end", color=NOTE)
dot(820, 440)
res_v(820, 440, 505, "R4 10 kΩ", "left")
tag(820, 505, "+3V3", "down")
text(720, 540, "Tld ≈ 2 µs", 11, color=NOTE)

# /LOAD net
wire((880, 350), (920, 350))
dot(920, 350)

# ============================================================ shift registers
def hc165(top, name, first_bit, chain_text):
    bx = 985
    box(bx, top, 180, 416)
    text(bx + 90, top - 10, name + "  74HC165", 13, "middle", "bold")
    pin_l(bx, top + 50, "SH/" + bar("LD"), "1")
    pin_l(bx, top + 100, "CLK", "2")
    pin_l(bx, top + 150, "CLK INH", "15")
    pin_l(bx, top + 250, "SER", "10")
    pin_l(bx, top + 320, "QH", "9")
    pin_l(bx, top + 370, bar("QH"), "7")
    nc(955, top + 370)
    gnd(955, top + 150)
    text(bx + 90, top + 200, chain_text, 10.5, "middle", color=NOTE)
    text(bx + 90, top + 214, "VCC +3V3 (16), GND (8)", 10.5, "middle", color=NOTE)
    text(bx + 90, top + 228, "100 nF at pin 16", 10.5, "middle", color=NOTE)
    letters = "ABCDEFGH"
    nums = ["11", "12", "13", "14", "3", "4", "5", "6"]
    for i in range(8):
        y = top + 40 + i * 48
        pin_r(bx + 180, y, letters[i], nums[i])
        sw = first_bit + 7 - i              # H = lowest bit (first out)
        wire((bx + 210, y), (1292, y))
        # optional pull-down, not fitted (DNP) with SPDT toggles
        line(1245, y, 1245, y + 2, 1.5, DNP)
        res_v(1245, y + 2, y + 28, "100 kΩ DNP" if i == 0 else None, "left", half=8,
              c=DNP, dash="3,2")
        gndsmall(1245, y + 28, DNP)
        dot(1245, y)
        spdt(1295, y, "S%d" % sw)
        wire((1352, y - 12), (1420, y - 12))
        if i < 7:
            dot(1420, y - 12)
        wire((1352, y + 12), (1372, y + 12), (1372, y + 17))
        gndsmall(1372, y + 17)
    y0, y1 = top + 40, top + 40 + 7 * 48
    line(1420, y0 - 34, 1420, y1 - 12, 2.2, NET)
    if first_bit == 0:                         # SW_HI: +3V3 through the limiting resistor
        res_v(1420, y0 - 86, y0 - 34, "R5 100 Ω (or PTC)", "left")
        tag(1420, y0 - 86, "+3V3", "up")
        netlabel(1428, y0 - 40, "SW_HI")
    else:
        tag(1420, y0 - 34, "SW_HI", "up", NET)
    text(1440, top + 150, "S%d–S%d" % (first_bit + 7, first_bit), 15, weight="bold")
    text(1440, top + 172, "SPDT toggles: up = SW_HI = 1,", 12, color=NOTE)
    text(1440, top + 188, "down = GND = 0; pull-down DNP", 12, color=NOTE)
    text(1440, top + 210, "frame bits %d–%d" % (first_bit, first_bit + 7), 12, color=NOTE)
    if first_bit == 0:
        text(1440, top + 232, "S7..S0 = data byte", 12, color=NOTE)
        text(1440, top + 248, "for DEPOSIT / PORT", 12, color=NOTE)
    else:
        text(1440, top + 232, "address S15..S8", 12, color=NOTE)


hc165(150, "U3", 0, "first chip: QH → FPGA")
hc165(640, "U4", 8, "second chip")

# CLK bus
wire((900, 180), (900, 740), (955, 740))
dot(900, 250)
wire((900, 250), (955, 250))
# /LOAD bus
wire((920, 200), (920, 690), (955, 690))
wire((920, 200), (955, 200))
netlabel(926, 580, bar("LOAD"))
# chain continues
wire((900, 740), (900, 1085))
wire((920, 690), (920, 1085))
dot(900, 740)
dot(920, 690)
text(910, 1104, "CLK, " + bar("LOAD") + " → U5…U11", 11.5, "middle", color=NET)
# U4.QH -> U3.SER
wire((955, 960), (940, 960), (940, 400), (955, 400))
# U4.SER <- next chip
flag(730, 880, 890, "QH of U5 (next)")
wire((880, 890), (955, 890))

# U3.QH -> level shifter -> SDATA
wire((955, 470), (860, 470), (860, 560), (330, 560))
res_h(330, 260, 560, "R2 100 Ω")
wire((260, 560), (230, 560))
netlabel(640, 578, "QH")
text(300, 590, "series R damps ringing on the cable", 10.5, color=NOTE)

# ============================================================ timing sketch
tx0, ty0 = 40, 700
add('<rect x="%g" y="%g" width="660" height="350" rx="4" fill="#fcfcfd" stroke="#d0d7de"/>'
    % (tx0, ty0))
text(tx0 + 14, ty0 + 24, "Timing (one frame, not to scale)", 13.5, weight="bold")
rows = [("SCLK (IO10)", 780), ("U2A Q", 860), (bar("LOAD"), 940), ("SDATA (QH)", 1015)]
for lab, y in rows:
    text(tx0 + 14, y + 4, lab, 12, weight="bold")
HI, LO = -14, 14


def wave(y, pts):
    wire(*[(x, y + (HI if v else LO)) for x, v in pts], c=NET, w=1.8)


# SCLK: idle high, burst, gap, next burst
p = [(150, 1), (190, 1)]
x = 190
for k in range(4):
    p += [(x, 0), (x + 15, 0), (x + 15, 1), (x + 30, 1)]
    x += 30
p += [(x, 1)]
wave(780, p)
text(x + 13, 785, "…", 16, "middle", color=NET)
x2 = x + 26
p = [(x2, 1)]
for k in range(2):
    p += [(x2, 0), (x2 + 15, 0), (x2 + 15, 1), (x2 + 30, 1)]
    x2 += 30
last_rise = x2 - 15
p += [(600, 1), (600, 0), (615, 0), (615, 1), (645, 1), (645, 0), (660, 0), (660, 1), (680, 1)]
wave(780, p)
text((190 + x2) / 2, 755, "72 pulses, 2 µs each", 11, "middle", color=NOTE)
first_rise = 205
# sample marks: end of each low phase
for k in range(4):
    add('<path d="M %g %g l -4 -7 l 8 0 z" fill="%s"/>' % (190 + 30 * k + 15, 800, PWR))
text(190, 812, "FPGA samples at the end of each low phase", 10.5, color=PWR)

# U2A.Q
t_os = 120
fall = last_rise + t_os
wave(860, [(150, 1), (fall, 1), (fall, 0), (615, 0), (615, 1), (680, 1)])
line(last_rise, 868, last_rise, 828, 1, NOTE, "3,3")
line(fall, 868, fall, 900, 1, NOTE, "3,3")
line(last_rise, 888, fall, 888, 1.2, NOTE)
text((last_rise + fall) / 2, 884, "Tos ≈ 20 µs after the last edge", 10.5, "middle", color=NOTE)

# /LOAD
t_ld = 34
wave(940, [(150, 1), (fall, 1), (fall, 0), (fall + t_ld, 0), (fall + t_ld, 1), (680, 1)])
text(fall + t_ld + 6, 960, "Tld ≈ 2 µs: switches → shift registers", 10.5, color=NOTE)

# SDATA
def seg(x1, x2, y, label):
    add('<polygon points="%g,%g %g,%g %g,%g %g,%g %g,%g %g,%g" fill="#eef4fb" stroke="%s" '
        'stroke-width="1.5"/>' % (x1, y, x1 + 5, y - 12, x2 - 5, y - 12, x2, y, x2 - 5, y + 12,
                                  x1 + 5, y + 12, NET))
    text((x1 + x2) / 2, y + 4, label, 10.5, "middle", color=NET)


seg(150, 190, 1015, "…")
seg(190, last_rise + 4, 1015, "bit k shifts out after rise k")
seg(last_rise + 4, fall + t_ld, 1015, "(SER = 1)")
seg(fall + t_ld, 615, 1015, "bit 0 = S0")
seg(615, 680, 1015, "bit 1")
# gap
line(x2, 742, 600, 742, 1.2, NOTE)
text((x2 + 600) / 2, 738, "≥ 40 µs released (GAP)", 10.5, "middle", color=NOTE)

# ============================================================ inset: inputs that keep pull-downs
iy = 1130
add('<rect x="40" y="%g" width="1620" height="250" rx="4" fill="#fcfcfd" stroke="#d0d7de"/>' % iy)
text(56, iy + 24, "Inputs that still need a pull-down (on chips U5…U11): anything that can be connected to nothing",
     13.5, weight="bold")


def pulled_input(x, y, label, jx=40):          # wire -> junction -> 10k to GND, -> 165 input
    wire((x, y), (x + 150, y))
    dot(x + jx, y)
    res_v(x + jx, y, y + 30, None, half=9)
    gndsmall(x + jx, y + 30)
    text(x + 154, y + 4, label, 11.5, color=NET)


# lever F1 (ON-OFF-ON momentary, centre off)
lx, ly = 80, iy + 110
text(lx, iy + 50, "Function lever F1 (one of F1…F9)", 12.5, weight="bold")
text(lx, iy + 66, "SPDT ON-OFF-ON momentary: at rest both throws are open", 11, color=NOTE)
tag(lx, ly, "SW_HI", "left", NET)
wire((lx, ly), (lx + 40, ly))
spdt(lx + 40, ly, "F1", centre=True)
wire((lx + 94, ly - 12), (lx + 120, ly - 12), (lx + 120, ly - 30))
wire((lx + 94, ly + 12), (lx + 120, ly + 12), (lx + 120, ly + 40))
pulled_input(lx + 120, ly - 30, "F1+  frame bit 36 (EXAMINE)")
pulled_input(lx + 120, ly + 40, "F1−  frame bit 37 (EXAMINE NEXT)")
text(lx + 170, ly + 92, "10 kΩ to GND on each lever line (18 in all)", 11, color=NOTE)

# encoder
ex, ey = 620, iy + 112
text(ex, iy + 50, "Rotary encoder with push switch", 12.5, weight="bold")
text(ex, iy + 66, "contacts open between detents / when released", 11, color=NOTE)
box(ex, ey - 20, 90, 110)
text(ex + 45, ey - 26, "ENC1", 11.5, "middle", "bold")
for i, (pn, lab) in enumerate((("A", "A  frame bit 34"), ("B", "B  frame bit 33"),
                               ("SW", "PRESS  frame bit 35"))):
    yy = ey + i * 34
    pin_r(ex + 90, yy, pn, "")
    pulled_input(ex + 120, yy, lab, 30 + 36 * i)
pin_l(ex, ey + 15, "C", "")
pin_l(ex, ey + 70, "SW2", "")
wire((ex - 30, ey + 15), (ex - 45, ey + 15), (ex - 45, ey + 70), (ex - 30, ey + 70))
dot(ex - 45, ey + 15)
wire((ex - 45, ey + 15), (ex - 45, ey - 15))
tag(ex - 45, ey - 15, "SW_HI", "up", NET)
text(ex + 240, ey + 108, "common and switch return to SW_HI, so closed = 1", 11, color=NOTE)

# signature and escape
gx = 1180
text(gx, iy + 50, "Wired straight to the rails (no resistors)", 12.5, weight="bold")
text(gx, iy + 76, "ESCAPE toggle (frame bit 32): SPDT SW_HI/GND, like S0…S31", 11.5)
text(gx, iy + 100, "Signature, last chip U11:", 11.5)
text(gx, iy + 118, "bit 68 = +3V3, 69 = GND, 70 = +3V3, 71 = GND", 11.5, color=NET)
text(gx, iy + 136, "(frame[71:68] = 0101; an absent board reads 1111)", 11, color=NOTE)
text(gx, iy + 160, "Spare inputs (bits 54–67): tie to GND", 11.5)
text(gx, iy + 184, "U11.SER: tie to +3V3", 11.5)

# ============================================================ notes
ny = 1418
add('<rect x="40" y="%g" width="1620" height="227" rx="4" fill="#fffbe6" stroke="#d4a72c"/>' % (ny - 18))
text(56, ny + 4, "Notes", 14, weight="bold")
notes = [
    "1. Chain: U3.QH → FPGA, U3.SER ← U4.QH, U4.SER ← U5.QH … U11 (9 × 74HC165 = 72 bits). Frame bit k is the k-th bit out: U3.H = S0 = bit 0 (on QH right after the load), "
    "U3.A = S7, U4.H = S8 …",
    "2. U5…U11 carry S16–S31 (bit 31 = S31 PHYS), bit 32 ESCAPE toggle, 33/34/35 encoder B/A/PRESS, 36–53 levers F1+ F1- … F9+ F9- (two inputs per lever), 54–67 spare, 68–71 signature.",
    "3. Every switch common/throw that goes high goes to SW_HI: +3V3 through R5 (100 Ω or a small PTC), which limits the current of a miswired or make-before-break switch, "
    "or a short in the panel wiring,",
    "   to ~33 mA (a dead SW_HI reads as every switch off). Toggles are SPDT SW_HI/GND, so their inputs are always driven: the 100 kΩ pull-downs are DNP -- fit them for SPST "
    "switches, or if mid-travel float (a few ms,",
    "   hidden by the FPGA's ~5 ms debounce) proves a problem. With all 72 fitted at 100 kΩ, SW_HI carries ~2.4 mA worst case (R5 drop ~0.24 V). Lever and encoder pull-downs "
    "(10 kΩ) are always fitted.",
    "4. U2A is retriggered by every CLK rise, so Q stays high through a burst and falls Tos after the last pulse; that edge fires U2B, whose /LOAD pulse (Tld) parallel-loads every 165. "
    "Need Tos > 2 µs and Tos + Tld < 40 µs;",
    "   pick R3/C1 and R4/C2 from the 74HC123 curves at 3.3 V (K varies with VCC). All logic +3V3 from the board LDO; 100 nF at every IC. No level shifting: IO10/IO11 are 3.3 V.",
    "5. Unverified (OQ-27): the one-shot timing on the real board and the clock edges over the cable. Until checked, FP_LIVE = 0 in MrZ80.sv keeps the 500 kHz free-running clock on "
    "IO10 and all panel inputs inactive.",
]
for i, n in enumerate(notes):
    text(56, ny + 28 + i * 22, n, 11.5)

svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" '
       'font-family="DejaVu Sans, Helvetica, Arial, sans-serif">\n' % (W, H, W, H)
       + "\n".join(el) + "\n</svg>\n")
with open(OUT, "w") as f:
    f.write(svg)
print("wrote", OUT)
