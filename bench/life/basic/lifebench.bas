10 REM =================================================
11 REM  LIFE BENCH - Conway's Game of Life for the MrZ80
12 REM  NASCOM BASIC v4.7b under BASMON (monitor + BASIC)
13 REM
14 REM  Hardware: Dazzler 64x64 mono window, front panel
15 REM  32x8 with an LED framebuffer, BenchTimer ms channel
16 REM  0 ($C0-$C3).
17 REM
18 REM  Memory map: the CP/M CCP/BDOS starts at $D300 (CP/M
19 REM  3 + Z3PLUS), so everything above $D000 is left alone.
20 REM  Boards are byte-per-cell at fixed addresses; cold-
21 REM  start the monitor (B then C) and answer "Memory
22 REM  top?" with 53249, so BASIC's RAM ends at $CFFF and
23 REM  strings/stack never reach $D000.  Checked at startup.
24 REM
25 REM    0000  monitor + BASIC image     8000  B board
26 REM    30B0  workspace, program text   9000  C board
27 REM    CFFF  BASIC memory top         A000  P panel board
28 REM                                    A200  Dazzler window
29 REM                                    D000  CP/M system
30 REM
31 REM  Commands: A suite, G<n> gens/run, P<n> plant, R run,
32 REM  S soup, F panel suite, V checksums, H help, Q end.
33 REM  (The Z-80 asm bench runs its suite on an empty line;
34 REM   BASIC's INPUT cannot detect an empty line, so A does.)
35 REM
36 REM  Timing: the ms counter is 24 bits; one timed run must
37 REM  stay under 16777216 ms (~4.6 h).  The ms/gen figure
38 REM  stays exact regardless.
39 REM =================================================
40 L = 100
41 BB = &H8000
42 CB = &H9000
43 PB = &HA000
44 WB = &HA200
46 REM LSTRAM ($315F) must be $CFFF: strings and the stack
48 REM then stay below $D000, where the CP/M system lives.
50 IF DEEK(&H315F) = &HCFFF THEN 60
52 PRINT "SET RAM TOP: COLD START (C), ANSWER 53249"
54 END
60 REM VAREND ($3188) = end of program + variables; it must
62 REM stay below the boards at $8000.  DEEK returns signed
63 REM 16-bit, so any address < $8000 reads as >= 0.
64 IF DEEK(&H3188) >= 0 THEN 70
66 PRINT "PROGRAM REACHES THE BOARDS"
68 END
70 PRINT "LIFE BENCH - Conway Game of Life, MrZ80"
72 PRINT "Dazzler 64x64 + front panel 32x8, BenchTimer ms timing"
74 PRINT "H or ? for help.  A runs the default suite."
80 GOTO 1000
1000 REM ==== command interpreter ====
1010 C$ = ""
1012 REM INPUT cannot detect an empty line (the variable keeps
1014 REM its old value), so clear C$ first: an empty line then
1016 REM just re-prompts.
1020 INPUT C$
1030 IF C$ = "" THEN 1010
1040 CM$ = LEFT$(C$, 1)
1050 IF CM$ = "A" THEN 2000
1060 IF CM$ = "G" THEN 2100
1070 IF CM$ = "P" THEN 2200
1080 IF CM$ = "R" THEN 2300
1090 IF CM$ = "S" THEN 2400
1100 IF CM$ = "F" THEN 2500
1110 IF CM$ = "V" THEN 2600
1120 IF CM$ = "H" THEN 2700
1130 IF C$ = "?" THEN 2700
1140 IF CM$ = "Q" THEN END
1150 PRINT "unknown command (H for help)"
1160 GOTO 1010
2000 REM ==== A: the default suite (patterns 1-7 + soup) ====
2002 REM (the Z-80 bench uses an empty line; INPUT cannot)
2010 GOSUB 6000
2020 GOTO 1010
2100 REM ==== G<n>: generations per timed run (default 100) ====
2110 L = INT(VAL(MID$(C$, 2)))
2120 IF L <= 0 THEN L = 1
2130 GOTO 1010
2200 REM ==== P<n>: plant pattern n (1-7) on Dazzler board ====
2210 PT = INT(VAL(MID$(C$, 2)))
2220 IF PT < 1 THEN 2270
2230 IF PT > 7 THEN 2270
2260 OX = 32
2262 OY = 32
2264 GOSUB 5200
2266 GOSUB 5300
2268 GOTO 1010
2270 PRINT "bad pattern"
2272 GOTO 1010
2300 REM ==== R: run L timed gens on the Dazzler board ====
2310 GOSUB 6200
2320 GOTO 1010
2400 REM ==== S: 1200-cell soup + timed run (RND, unseeded) ====
2410 GOSUB 5200
2412 GOSUB 5600
2414 PRINT "soup "; NG; " "
2416 GOSUB 6200
2418 GOTO 1010
2500 REM ==== F: front-panel suite (32x8) ====
2510 GOSUB 6100
2520 GOTO 1010
2600 REM ==== V: board checksums (weighted cell sums) ====
2610 S = 0
2612 FOR Y = 0 TO 63
2614   FOR X = 0 TO 63
2616     S = S + (Y * 64 + X + 1) * PEEK(BB + Y * 64 + X)
2618   NEXT X
2620 NEXT Y
2622 PRINT "chk64 "; S
2624 S = 0
2626 FOR Y = 0 TO 7
2628   FOR X = 0 TO 31
2629     I = Y * 32 + X
2630     S = S + (I + 1) * PEEK(PB + PF * 256 + I)
2632   NEXT X
2634 NEXT Y
2636 PRINT "chkfp "; S
2638 GOTO 1010
2700 REM ==== H / ?: help ====
2710 PRINT "Commands:"
2720 PRINT "  A        run the default suite (1-7 + soup)"
2730 PRINT "  G<n>     generations per timed run (default 100)"
2740 PRINT "  P<n>     plant pattern n (1-7) on Dazzler board"
2750 PRINT "  R        run L timed gens on the Dazzler board"
2760 PRINT "  S        1200-cell soup + run (RND, unseeded)"
2770 PRINT "  F        front-panel suite (32x8)"
2780 PRINT "  V        print board checksums"
2790 PRINT "  H or ?   this help"
2800 PRINT "  Q        end (back to BASIC ready)"
2810 PRINT "Note: empty line undetectable; A runs the suite."
2820 GOTO 1010
5000 REM ==== STEP64: one 64x64 generation, B -> C -> B ====
5002 REM  torus wrap, B3/S23.  The copy back into B redraws
5004 REM  every changed cell into the Dazzler window.
5010 FOR Y = 0 TO 63
5020   FOR X = 0 TO 63
5030     N = 0
5040     FOR DY = -1 TO 1
5042       NY = Y + DY
5044       IF NY < 0 THEN NY = NY + 64
5046       IF NY > 63 THEN NY = NY - 64
5048       FOR DX = -1 TO 1
5050         NX = X + DX
5052         IF NX < 0 THEN NX = NX + 64
5054         IF NX > 63 THEN NX = NX - 64
5056         N = N + PEEK(BB + NY * 64 + NX)
5058       NEXT DX
5060     NEXT DY
5061 REM  subtract self from the 3x3 sum
5062     SF = PEEK(BB + Y * 64 + X)
5063     N = N - SF
5064     NV = 0
5066     IF N = 3 THEN NV = 1
5068     IF SF = 1 AND N = 2 THEN NV = 1
5070     POKE CB + Y * 64 + X, NV
5072   NEXT X
5074 NEXT Y
5076 REM copy C back into B; changed cells redrawn (window)
5080 FOR Y = 0 TO 63
5082   FOR X = 0 TO 63
5084     I = Y * 64 + X
5086     NV = PEEK(CB + I)
5088     IF NV = PEEK(BB + I) THEN 5094
5090     DV = NV
5091     GOSUB 5110
5092     POKE BB + I, NV
5094   NEXT X
5096 NEXT Y
5098 RETURN
5110 REM ==== DRAW64: draw cell (X,Y) = DV into the window ====
5112 REM  window at WB ($A200); quadrant formula from
5114 REM  doc/DAZZLER.md:  q = 2*[y>=32] + [x>=32];
5116 REM  off = q*512 + yq*16 + xq/2;  nybble low if xq
5118 REM  even, else high;  live = $F.
5120 WQ = 0
5122 IF Y >= 32 THEN WQ = 2
5124 IF X >= 32 THEN WQ = WQ + 1
5126 WX = X
5128 IF X < 32 THEN 5130
5129 WX = X - 32
5130 WY = Y
5132 IF Y < 32 THEN 5134
5133 WY = Y - 32
5134 WO = WQ * 512 + WY * 16 + INT(WX / 2)
5136 OB = PEEK(WB + WO)
5138 IF INT(WX / 2) * 2 = WX THEN 5142
5140 NW = (OB AND 15) OR (240 * DV)
5141 GOTO 5144
5142 NW = (OB AND 240) OR (15 * DV)
5144 POKE WB + WO, NW
5146 RETURN
5200 REM ==== DZINIT: Dazzler on, window + boards cleared ====
5202 REM  OUT $0E = $D1: enable, base $A200.  $0F = $28: mono.
5210 OUT &HF, &H30
5212 OUT &HE, &HD1
5214 OUT &HF, &H28
5216 FOR K = 0 TO 2047
5218   POKE WB + K, 0
5220 NEXT K
5222 FOR I = 0 TO 4095
5224   POKE BB + I, 0
5226   POKE CB + I, 0
5228 NEXT I
5230 RETURN
5300 REM ==== PLANT: pattern PT at origin (OX,OY), drawn ====
5302 REM  data at 9000+: count, then (dx,dy) pairs per pattern
5310 RESTORE
5314 REM PT=1 skips 0 patterns, but this
5315 REM BASIC runs FOR 1 TO 0 once; guard.
5316 IF PT < 2 THEN 5340
5320 FOR PS = 1 TO PT - 1
5322   READ CN
5324   FOR K = 1 TO CN * 2
5326     READ DX
5328   NEXT K
5330 NEXT PS
5340 READ CN
5342 FOR K = 1 TO CN
5344   READ DX, DY
5346   X = OX + DX
5348   Y = OY + DY
5350   GOSUB 5360
5352 NEXT K
5354 RETURN
5360 REM ==== plant one Dazzler cell (X,Y): wrap, set, draw ====
5362 IF X < 0 THEN X = X + 64
5364 IF X > 63 THEN X = X - 64
5366 IF Y < 0 THEN Y = Y + 64
5368 IF Y > 63 THEN Y = Y - 64
5370 POKE BB + Y * 64 + X, 1
5372 DV = 1
5374 GOSUB 5110
5376 RETURN
5400 REM ==== FPSTEP: one 32x8 generation on the panel board ====
5402 REM  PB..PB+255 and PB+256..PB+511 are the two boards;
5404 REM  PF picks the current one (BA); BO is the other.
5406 REM  Only changed cells touch the LED framebuffer.
5410 BA = PB + PF * 256
5412 BO = PB + (1 - PF) * 256
5420 FOR Y = 0 TO 7
5430   FOR X = 0 TO 31
5440     N = 0
5450     FOR DY = -1 TO 1
5452       NY = Y + DY
5454       IF NY < 0 THEN NY = NY + 8
5456       IF NY > 7 THEN NY = NY - 8
5458       FOR DX = -1 TO 1
5460         NX = X + DX
5462         IF NX < 0 THEN NX = NX + 32
5464         IF NX > 31 THEN NX = NX - 32
5466         N = N + PEEK(BA + NY * 32 + NX)
5468       NEXT DX
5470     NEXT DY
5471 REM  subtract self from the 3x3 sum
5472     SF = PEEK(BA + Y * 32 + X)
5473     N = N - SF
5474     NV = 0
5476     IF N = 3 THEN NV = 1
5478     IF SF = 1 AND N = 2 THEN NV = 1
5480     POKE BO + Y * 32 + X, NV
5482     IF NV = SF THEN 5490
5484       OUT &HA2, Y * 32 + X
5486       OUT &HA6, NV
5490   NEXT X
5492 NEXT Y
5494 PF = 1 - PF
5496 RETURN
5500 REM ==== FPINIT: panel mode, brightness, LED colours ====
5502 REM  mode 7 (fb writes on), brightness $FF, then the
5504 REM  256-LED colour stream: on = white, off = dark blue
5510 OUT &HA4, 7
5512 OUT &HA0, &HFF
5514 OUT &HA2, 0
5516 FOR K = 1 TO 256
5518   OUT &HA3, &HFF
5520   OUT &HA3, &HFF
5522   OUT &HA3, &HFF
5524   OUT &HA3, 0
5526   OUT &HA3, 0
5528   OUT &HA3, 9
5530 NEXT K
5532 GOSUB 5550
5534 RETURN
5550 REM ==== FPCLEAR: panel boards + LED fb cleared ====
5552 REM  pointer 0, then 256 fb-bit writes (auto-increment)
5554 PF = 0
5556 FOR I = 0 TO 511
5558   POKE PB + I, 0
5560 NEXT I
5562 OUT &HA2, 0
5564 FOR K = 0 TO 255
5566   OUT &HA6, 0
5568 NEXT K
5570 RETURN
5600 REM ==== SOUP64: 1200 random cells on the Dazzler board ====
5602 REM  rejection sampling like SPARK64.  RND is not seedable
5604 REM  under BASMON, so this soup differs from the other
5606 REM  targets' seed-1234 reference board.
5610 K = 0
5612 NG = 0
5614 IF NG >= 1200 THEN 5670
5616 K = K + 1
5618 IF K > 100000 THEN 5672
5620 X = INT(RND(1) * 64)
5622 Y = INT(RND(1) * 64)
5624 IF PEEK(BB + Y * 64 + X) = 0 THEN 5630
5626 GOTO 5614
5630 GOSUB 5360
5632 NG = NG + 1
5634 GOTO 5614
5670 RETURN
5672 PRINT "soup stuck"
5674 END
5700 REM ==== FPSOUP: 64 random cells on the panel board ====
5710 K = 0
5712 NG = 0
5714 IF NG >= 64 THEN 5750
5716 K = K + 1
5718 IF K > 100000 THEN 5752
5720 X = INT(RND(1) * 32)
5722 Y = INT(RND(1) * 8)
5724 I = Y * 32 + X
5726 IF PEEK(PB + PF * 256 + I) = 0 THEN 5730
5728 GOTO 5714
5730 GOSUB 5860
5732 NG = NG + 1
5734 GOTO 5714
5750 RETURN
5752 PRINT "soup loops"
5754 END
5800 REM ==== FPPLANT: pattern PT at (OX,OY) on the panel ====
5802 REM  same count-first DATA as PLANT; mirrors the LEDs
5810 RESTORE
5814 REM PT=1 skips 0 patterns, but this
5815 REM BASIC runs FOR 1 TO 0 once; guard.
5816 IF PT < 2 THEN 5840
5820 FOR PS = 1 TO PT - 1
5822   READ CN
5824   FOR K = 1 TO CN * 2
5826     READ DX
5828   NEXT K
5830 NEXT PS
5840 READ CN
5842 FOR K = 1 TO CN
5844   READ DX, DY
5846   X = OX + DX
5848   Y = OY + DY
5850   GOSUB 5860
5852 NEXT K
5854 RETURN
5860 REM ==== plant one panel cell (X,Y): wrap, set, LED on ====
5862 IF X < 0 THEN X = X + 32
5864 IF X > 31 THEN X = X - 32
5866 IF Y < 0 THEN Y = Y + 8
5868 IF Y > 7 THEN Y = Y - 8
5870 I = Y * 32 + X
5872 POKE PB + PF * 256 + I, 1
5874 OUT &HA2, I
5876 OUT &HA6, 1
5878 RETURN
6000 REM ==== SUITE: Dazzler suite, patterns 1-7 + soup ====
6002 REM  each pattern: clear, plant at (32,32), run L gens
6010 PRINT "=== LIFE BENCH: DAZZLER 64x64, MONOCHROME ==="
6020 FOR PN = 1 TO 7
6022   OX = 32
6024   OY = 32
6026   PT = PN
6028   GOSUB 5200
6030   GOSUB 5300
6032   PRINT "pattern "; PN; " "
6034   GOSUB 6200
6036 NEXT PN
6040 GOSUB 5200
6042 GOSUB 5600
6044 PRINT "soup "; NG; " "
6046 GOSUB 6200
6048 RETURN
6100 REM ==== FPSUITE: panel suite, patterns 1-7 + soup ====
6102 REM  pattern 6 (pulsar, 13x13) does not fit 32x8: empty
6110 PRINT "=== LIFE BENCH: FRONT PANEL 32x8 ==="
6112 GOSUB 5500
6114 FOR PN = 1 TO 7
6116   GOSUB 5550
6118   PRINT "pattern "; PN; " "
6120   PT = PN
6122   OX = 16
6124   OY = 4
6126   IF PT = 6 THEN 6130
6128   GOSUB 5800
6130   GOSUB 6300
6132 NEXT PN
6134 GOSUB 5550
6136 GOSUB 5700
6138 PRINT "soup "; NG; " "
6140 GOSUB 6300
6142 RETURN
6200 REM ==== RUN64: L timed gens on the Dazzler board ====
6202 REM  BenchTimer ms channel 0 ($C0-$C3): OUT latches, IN
6204 REM  reads the latched bytes LSB first.  24-bit wrap: add
6206 REM  16777216 once if the subtraction goes negative.
6210 OUT &HC0, 0
6212 T0 = INP(&HC0) + INP(&HC1) * 256 + INP(&HC2) * 65536
6214 FOR G = 1 TO L
6216   GOSUB 5000
6218 NEXT G
6220 OUT &HC0, 0
6222 T1 = INP(&HC0) + INP(&HC1) * 256 + INP(&HC2) * 65536
6224 D = T1 - T0
6226 IF D >= 0 THEN 6230
6228 D = D + 16777216
6230 PRINT D; " ms total, "; INT(D / L); " ms/gen"
6232 RETURN
6300 REM ==== RUNFP: L timed gens on the panel board ====
6310 OUT &HC0, 0
6312 T0 = INP(&HC0) + INP(&HC1) * 256 + INP(&HC2) * 65536
6314 FOR G = 1 TO L
6316   GOSUB 5400
6318 NEXT G
6320 OUT &HC0, 0
6322 T1 = INP(&HC0) + INP(&HC1) * 256 + INP(&HC2) * 65536
6324 D = T1 - T0
6326 IF D >= 0 THEN 6330
6328 D = D + 16777216
6330 PRINT D; " ms total, "; INT(D / L); " ms/gen"
6332 RETURN
9000 REM ==== pattern data: cell count, then (dx,dy) pairs ====
9005 DATA 3, 0,0, 1,0, 2,0
9010 DATA 6, 1,0, 2,0, 3,0, 0,1, 1,1, 2,1
9015 DATA 8, 0,0, 1,0, 0,1, 1,1, 2,2, 3,2, 2,3, 3,3
9020 DATA 5, 1,0, 2,1, 0,2, 1,2, 2,2
9025 DATA 9, 1,0, 2,0, 3,0, 4,0, 0,1, 4,1, 4,2, 0,3, 3,3
9030 DATA 48, -4,-6, -3,-6, -2,-6, -1,-6, 2,-6, 3,-6
9032 DATA 4,-6, -6,-4, -5,-4, -3,-4, -6,-3, -4,-3
9034 DATA -3,-3, -1,-3, -6,-2, -1,-2, 1,-2, 6,-2
9036 DATA -4,-1, -3,-1, -2,-1, 2,-1, 3,-1, 4,-1
9038 DATA -4,1, -3,1, -2,1, 2,1, 3,1, 4,1
9039 DATA -6,2, -1,2, 1,2, 6,2, -6,3, -1,3
9040 DATA 1,3, 6,3, -6,4, -1,4, 1,4, 6,4
9042 DATA -4,6, -3,6, -2,6, 2,6, 3,6, 4,6
9045 DATA 5, 1,0, 2,0, 0,1, 1,1, 1,2
