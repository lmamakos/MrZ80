; ============================================================================
; mzinfo.asm  -  MrZ80 hardware information utility for CP/M (RomWBW)
; ----------------------------------------------------------------------------
; MZINFO tells you where the program is running and what the MrZ80 hardware
; is doing, so that you can set an SSP breakpoint at the right place:
;
;   MZINFO              where am I: MMU map, HBIOS bank IDs, the program's
;                       physical address, and the SSP breakpoint to use
;   MZINFO ADDR hhhh    physical address of a logical address (current map)
;   MZINFO BANK bb oooo physical address of RomWBW bank bb, offset oooo
;   MZINFO PANEL        front-panel switches (sense ports F8h-FFh), controls
;   MZINFO PANEL BRIGHTNESS [n|+|-] LED brightness (A0h): 0-255, +/- by 20; none = show
;   MZINFO PANEL PROFILE [n|+|-]    panel profile (A7h): 0-7, +/- by 1; none = show
;   MZINFO PANEL LAMP [model|n|+|-] lamp model (A4h bits 3:2): SNAPSHOT, LED,
;                       INCANDESCENT (any prefix) or 0-2; none = show
;   MZINFO SYS          HBIOS version, platform, CPU clock, memory, banks
;   MZINFO SPEED [10|16.7|25|OSD|+|-] CPU speed (port D8h): select it, or go
;                       back to the OSD's; none = show
;   MZINFO PSG          both YM2149s: registers, tone, mixer, volumes
;   MZINFO PSG TONE d ch hz [vol] | OFF [d [ch]] | MIX d ch mode |
;               PAN d ch pos | MASTER n [n] | PLAY [d] [ch] [/vol] source
;                       (PSG ? prints the usage; PLAY is the RTTTL player,
;                       module rtttl.inc, also built alone as rtttl.com)
;   MZINFO TIMER        uptime counter, interval timer state
;   MZINFO RTC          DS12887 real-time clock
;   MZINFO ALL          all of the above
;   MZINFO DZOFF        Dazzler, bitmap graphics, TMS9918A off: back to the normal screen
;   MZINFO HELP
; Keywords may be shortened to any prefix (P = PANEL, PS = PSG, S = SYS).
;
; The physical address printed is the 28-bit form (7 hex digits) the SSP
; monitor uses after its PHY command, which is what its B command compares:
;     B 0 0270100 X            -- stop before the byte at 0270100 executes
; A logical address entered in the SSP monitor while the Z80 is parked in the
; HBIOS bank is translated through THAT bank's map, not the user bank's.
;
; Physical address of 32K bank index I, offset O:  I * 8000h + O, where
;     index = ROM bank ID, or RAM bank ID - 80h + (number of ROM banks).
; The MMU frame registers (B0h-B7h) are read back, never written, and
; the reports only read the other ports (the PSG select latch, the RTC
; index and the interval-timer tick latch are touched, with interrupts off).
; Only the SPEED, PANEL and PSG settings and DZOFF change anything.
;
; BUILD: make -C utils      (um80/ul80, origin 100h) -> utils/mzinfo.com
; ============================================================================

	.z80

BDOS	equ	0005h
TAIL	equ	0080h

MMU0	equ	0B0h		; frame 0..3 page, bits 7:0
MMU0H	equ	0B4h		; frame 0..3 page, bits 15:8
TMSC	equ	0C0h		; benchmark channel 0 (ms)
TIMRV	equ	0D0h		; interval timer INTERVAL lo/hi, STATUS at D2
TIMTK	equ	0D4h		; interval timer tick latch
RTCIX	equ	70h
DZCTL	equ	0Eh		; Dazzler: bit 7 = on, bits 6:0 = picture address
RTCDT	equ	71h
BMCTL	equ	0DCh		; bitmap graphics: bit 7 = on
VDPCTL	equ	99h		; TMS9918A: control (write), status (read)
CPUSPD	equ	0D8h		; CPU speed: bit 7 = by software, 6 = held, 1:0 = 0-2
FPA0	equ	0A0h		; front-panel control window A0h-A7h
FPSNS	equ	0F8h		; sense ports F8h-FFh

F_SYSGET equ	0F8h
G_CPUINF equ	0F0h
G_MEMINF equ	0F1h
G_BNKINF equ	0F2h
G_APPBNK equ	0F5h

; ----------------------------------------------------------------------------
start:	ld	(oldsp),sp
	ld	sp,stack
	call	mz_check
	jr	c,exit
	ld	bc,F_SYSGET*256+G_BNKINF
	rst	08h
	ld	a,d
	ld	(bidbios),a
	ld	a,e
	ld	(biduser),a
	ld	bc,F_SYSGET*256+G_MEMINF
	rst	08h
	ld	a,d
	ld	(nrom),a
	ld	a,e
	ld	(nram),a
	call	banner
	call	parse
exit:	ld	sp,(oldsp)
	ret

; a new number with every change in what the program does, also in utils/test_mzinfo.py
banner:	call	print
	db	'MZINFO 1.2 - MrZ80 hardware information',13,10,0
	ret

; ----------------------------------------------------------------------------
; command line: keyword (any prefix), then arguments
parse:	ld	hl,TAIL
	ld	b,(hl)
	inc	hl
	ld	de,cmdbuf
	ld	a,b
	or	a
	jr	z,pc9
pc1:	ld	a,(hl)
	call	upper
	ld	(de),a
	inc	hl
	inc	de
	djnz	pc1
pc9:	xor	a
	ld	(de),a
	ld	hl,cmdbuf
	call	skipsp
	ld	a,(hl)
	or	a
	jp	z,cmd_where
	call	toklen		; B = token length
	ld	e,b
	ld	d,0
	push	hl
	add	hl,de
	ld	(argp),hl	; arguments follow the keyword
	pop	hl
	call	lookup
	jr	c,badcmd
	jp	(hl)
badcmd:	call	print
	db	'Unknown command.  ',0
	jp	cmd_help

; HL -> token, B = its length.  Returns NC and HL = handler, or CF.
lookup:	ld	de,cmds
lookup2:
lk1:	ld	a,(de)
	or	a
	jr	z,lkfail
	push	hl
	ld	c,b
lk2:	ld	a,(de)
	or	a
	jr	z,lkno		; entry shorter than the token
	cp	(hl)
	jr	nz,lkno
	inc	hl
	inc	de
	djnz	lk2
lk3:	ld	a,(de)		; matched: skip the rest of the name
	inc	de
	or	a
	jr	nz,lk3
	ld	a,(de)
	ld	l,a
	inc	de
	ld	a,(de)
	ld	h,a
	pop	af		; discard the token pointer
	or	a
	ret
lkno:	ld	b,c
	pop	hl
lk4:	ld	a,(de)
	inc	de
	or	a
	jr	nz,lk4
	inc	de
	inc	de
	jr	lk1
lkfail:	scf
	ret

cmds:	db	'WHERE',0
	dw	cmd_where
	db	'MAP',0
	dw	cmd_where
	db	'ADDR',0
	dw	cmd_addr
	db	'BANK',0
	dw	cmd_bank
	db	'PANEL',0
	dw	cmd_panel
	db	'SYS',0
	dw	cmd_sys
	db	'SPEED',0
	dw	cmd_speed
	db	'PSG',0
	dw	cmd_psg
	db	'TIMER',0
	dw	cmd_timer
	db	'RTC',0
	dw	cmd_rtc
	db	'ALL',0
	dw	cmd_all
	db	'DZOFF',0
	dw	cmd_dzoff
	db	'HELP',0
	dw	cmd_help
	db	'?',0
	dw	cmd_help
	db	0

cmd_help:
	call	print
	db	'Usage: MZINFO [command]',13,10
	db	'  (none)|WHERE   MMU map, bank IDs, this program',27h,'s physical address',13,10
	db	'  ADDR hhhh      physical address of logical address hhhh',13,10
	db	'  BANK bb oooo   physical address of bank ID bb, offset oooo',13,10
	db	'  PANEL          front-panel switches and controls',13,10
	db	'  PANEL BRIGHTNESS [n|+|-] panel LED brightness 0-255 (+/-: 20); alone: show',13,10
	db	'  PANEL PROFILE [n|+|-]    panel profile 0-7 (+/-: 1); alone: show',13,10
	db	'  PANEL LAMP [m|n|+|-]     lamp model SNAPSHOT, LED, INCANDESCENT (0-2); alone: show',13,10
	db	'  SYS            HBIOS version, platform, CPU, memory, banks',13,10
	db	'  SPEED [10|16.7|25|OSD|+|-] CPU speed in MHz, or as set in the OSD; alone: show',13,10
	db	'  PSG            both YM2149 chips; TONE, OFF, MIX, PAN, MASTER, PLAY (PSG ? for usage)',13,10
	db	'  TIMER          uptime counter and interval timer',13,10
	db	'  RTC            real-time clock',13,10
	db	'  ALL            everything',13,10
	db	'  DZOFF          Dazzler, bitmap graphics, TMS9918A off: the normal screen',13,10
	db	'Commands may be shortened (P=PANEL, PS=PSG, S=SYS, SP=SPEED).',13,10
	db	'Addresses are hex.  Physical addresses are the 7-digit form the',13,10
	db	'SSP monitor uses after PHY:  B 0 0270100 X',13,10,0
	ret

; DZOFF: the picture address in bits 6:0 is not used while the display is off,
; so it does not matter what it was (the port does not read it back).
; The bitmap page and the TMS9918A: the OSD selects one, and the other one's ports do
; nothing.  Reading the VDP's status makes the next byte the first of a pair, which sets
; register 1 to 80h: display and interrupt off.
cmd_dzoff:
	xor	a
	out	(DZCTL),a
	out	(BMCTL),a
	in	a,(VDPCTL)
	ld	a,80h
	out	(VDPCTL),a
	inc	a		; register 1
	out	(VDPCTL),a
	call	print
	db	'Dazzler, bitmap graphics and TMS9918A off.',13,10,0
	ret

; ----------------------------------------------------------------------------
; SPEED [10 | 16.7 | 25 | OSD | + | -]   CPU speed, port D8h.  Write: bit 7 = 1
; selects the speed in bits 1:0 (0 = 10, 1 = 16.7, 2 = 25 MHz), 0 goes back to the
; OSD's.  Read: bit 7 as written, bit 6 = held at 10 MHz by an SSP data
; breakpoint, bits 5:2 = 0, bits 1:0 = the speed.
cmd_speed:
	call	getspd
	jr	c,sp_none
	call	print
	db	'CPU speed (D8h): ',0
	call	pspeed
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jp	z,crlf		; no argument: just report it
	call	toklen		; B = token length; nothing may follow it
	push	hl
	ld	e,b
	ld	d,0
	add	hl,de
	call	skipsp
	ld	a,(hl)
	pop	hl
	or	a
	jr	nz,sp_bad
	ld	a,b
	dec	a
	jr	nz,sp_nam
	ld	a,(hl)		; one character: + or - or the O of OSD
	cp	'+'
	jr	z,sp_up
	cp	'-'
	jr	z,sp_dn
	cp	'O'
	jr	nz,sp_bad	; not 1 or 2: it could mean a number of the list
sp_nam:	ld	de,spdnm
	call	lookup2
	jr	c,sp_bad
	ld	a,l
	jr	sp_go
sp_up:	ld	a,(speed)
	and	3
	cp	2
	jr	z,sp_sel
	inc	a
	jr	sp_sel
sp_dn:	ld	a,(speed)
	and	3
	jr	z,sp_sel
	dec	a
sp_sel:	or	80h
sp_go:	out	(CPUSPD),a
	call	print
	db	' -> ',0
	call	getspd
	call	pspeed
	jp	crlf
sp_bad:	call	print
	db	13,10,'Give 10, 16.7 or 25 (MHz), OSD, or + or - to step',13,10,0
	ret
sp_none: call	print
	db	'This core has no CPU speed port (D8h).',13,10,0
	ret

; the port -> (speed); CF if the core does not have it (it reads FFh then)
getspd:	in	a,(CPUSPD)
	ld	(speed),a
	and	3Ch
	scf
	ret	nz
	ld	a,(speed)
	and	3
	cp	3
	ccf
	ret

; print (speed): "25 MHz (software)"
pspeed:	ld	a,(speed)
	and	3
	jr	nz,psp1
	call	print
	db	'10',0
	jr	psp3
psp1:	dec	a
	jr	nz,psp2
	call	print
	db	'16.7',0
	jr	psp3
psp2:	call	print
	db	'25',0
psp3:	call	print
	db	' MHz (',0
	ld	a,(speed)
	rlca
	jr	c,psp4
	call	print
	db	'OSD)',0
	jr	psp5
psp4:	call	print
	db	'software)',0
psp5:	ld	a,(speed)
	and	40h
	ret	z
	call	print
	db	', held at 10 MHz by an SSP data breakpoint',0
	ret

spdnm:	db	'10',0
	dw	80h
	db	'16.7',0
	dw	81h
	db	'25',0
	dw	82h
	db	'OSD',0
	dw	0
	db	0
speed:	db	0

cmd_all:
	call	cmd_where
	call	crlf
	call	cmd_sys
	call	crlf
	call	pnl_show
	call	crlf
	call	psg_dump
	call	crlf
	call	cmd_timer
	call	crlf
	jp	cmd_rtc

; ----------------------------------------------------------------------------
; WHERE: the four MMU frames and this program's physical address
cmd_where:
	call	print
	db	13,10,'RomWBW bank IDs: HBIOS bank ',0
	ld	a,(bidbios)
	call	phex8
	call	print
	db	'h, user bank ',0
	ld	a,(biduser)
	call	phex8
	call	print
	db	'h (the TPA when a CP/M program runs)',13,10,13,10
	db	'MMU frames (read from ports B0h-B7h):',13,10
	db	'  Frame  Logical      Page  Physical   Bank',13,10,0
	xor	a
	ld	(frno),a
wf1:	call	print
	db	'    ',0
	ld	a,(frno)
	add	a,'0'
	call	putc
	call	print
	db	'    ',0
	ld	a,(frno)
	rrca
	rrca
	ld	h,a		; frame * 4000h
	ld	l,0
	push	hl
	call	phex16
	ld	a,'-'
	call	putc
	pop	hl
	ld	de,3FFFh
	add	hl,de
	call	phex16
	call	print
	db	'  ',0
	ld	a,(frno)
	call	getpage
	ld	de,0
	call	physcalc
	ld	hl,(papage)
	call	phex16
	call	print
	db	'  ',0
	call	pphys
	call	print
	db	'   ',0
	call	describe
	ld	a,(frno)
	cp	2
	jr	c,wf2
	call	print
	db	'  (common)',0
wf2:	call	crlf
	ld	hl,frno
	inc	(hl)
	ld	a,(hl)
	cp	4
	jr	c,wf1
	; this program
	call	print
	db	13,10,'This program runs at 0100h in frame 0:',13,10,'  physical ',0
	ld	hl,0100h
	call	logphys
	call	pphys
	call	print
	db	'  ',0
	call	describe
	call	print
	db	13,10,13,10
	db	'To break on it from the SSP monitor (^] or OSD Enter SSP Monitor):',13,10
	db	'  PHY',13,10
	db	'  B 0 ',0
	call	pphys
	call	print
	db	' X',13,10
	db	'An address typed without PHY is translated through whichever map the',13,10
	db	'Z80 is parked in (often the HBIOS bank), not this program',27h,'s.',13,10,0
	ret

; HL = logical address -> papage / paoff / pahi / palo
logphys: push	hl
	ld	a,h
	rlca
	rlca
	and	3
	call	getpage
	pop	de
	ld	a,d
	and	3Fh
	ld	d,a
	jp	physcalc

; A = frame 0..3 -> HL = page number from the MMU registers
getpage: ld	b,0
	add	a,MMU0
	ld	c,a
	in	a,(c)
	ld	l,a
	ld	a,c
	add	a,4
	ld	c,a
	in	a,(c)
	ld	h,a
	ret

; HL = page, DE = offset within the 16K page.  Sets papage, paoff, pahi
; (page >> 2) and palo ((page & 3) << 14 | offset): physical = pahi:palo.
physcalc:
	ld	(papage),hl
	ld	(paoff),de
	ld	a,l
	and	3
	rrca
	rrca
	ld	b,a
	ld	a,d
	and	3Fh
	or	b
	ld	d,a
	ld	(palo),de
	srl	h
	rr	l
	srl	h
	rr	l
	ld	(pahi),hl
	ret

; print the physical address as 7 hex digits
pphys:	ld	a,(pahi+1)
	and	0Fh
	call	phex4
	ld	a,(pahi)
	call	phex8
	ld	hl,(palo)
	jp	phex16

; Describe the page in papage: "RAM bank BEh +4100h  (user bank)" etc.
describe:
	ld	hl,(papage)
	srl	h
	rr	l		; HL = 32K index
	ld	(bcidx),hl
	ld	a,(nrom)
	ld	e,a
	ld	d,0
	or	a
	sbc	hl,de
	jr	c,dsrom
	push	hl
	ld	a,(nram)
	ld	e,a
	ld	d,0
	or	a
	sbc	hl,de
	pop	hl
	jr	nc,dsoth
	ld	a,l
	add	a,80h
	ld	(bcid),a
	call	print
	db	'RAM bank ',0
	jr	dsid
dsrom:	ld	hl,(bcidx)
	ld	a,l
	ld	(bcid),a
	call	print
	db	'ROM bank ',0
dsid:	ld	a,(bcid)
	call	phex8
	call	print
	db	'h +',0
	ld	a,(papage)	; page parity: lower or upper 16K of the bank
	and	1
	rrca
	rrca
	ld	h,a
	ld	l,0
	ld	de,(paoff)
	add	hl,de
	call	phex16
	call	print
	db	'h',0
	ld	a,(bcid)
	ld	hl,biduser
	cp	(hl)
	jr	nz,ds1
	call	print
	db	'  (user bank)',0
ds1:	ld	a,(bcid)
	ld	hl,bidbios
	cp	(hl)
	ret	nz
	call	print
	db	'  (HBIOS bank)',0
	ret
dsoth:	ld	hl,(papage)
	ld	de,2000h
	or	a
	sbc	hl,de
	jr	c,dso1
	call	print
	db	'block RAM (FPGA)',0
	ret
dso1:	ld	hl,(papage)
	ld	de,1E00h
	or	a
	sbc	hl,de
	jr	c,dso2
	call	print
	db	'SDRAM RAM-disk image area',0
	ret
dso2:	call	print
	db	'SDRAM, not a RomWBW bank',0
	ret

; ----------------------------------------------------------------------------
; ADDR hhhh
cmd_addr:
	ld	hl,(argp)
	call	gethex
	jp	c,needarg
	ld	(argv),de
	call	print
	db	13,10,'Logical ',0
	ld	hl,(argv)
	call	phex16
	call	print
	db	'h  frame ',0
	ld	a,(argv+1)
	rlca
	rlca
	and	3
	add	a,'0'
	call	putc
	call	print
	db	'  page ',0
	ld	hl,(argv)
	call	logphys
	ld	hl,(papage)
	call	phex16
	call	print
	db	'  physical ',0
	call	pphys
	call	print
	db	13,10,'  ',0
	call	describe
	call	crlf
	ret

; BANK bb oooo
cmd_bank:
	ld	hl,(argp)
	call	gethex
	jp	c,needarg
	ld	a,d
	or	a
	jp	nz,badarg
	ld	a,e
	ld	(argb),a
	call	gethex
	jp	c,needarg
	ld	a,d
	cp	80h
	jp	nc,badarg	; offset must be below 8000h
	ld	(argv),de
	ld	a,(argb)
	cp	80h
	jr	nc,cb1
	ld	hl,nrom		; ROM bank: index = id
	cp	(hl)
	jp	nc,badarg
	ld	l,a
	ld	h,0
	jr	cb2
cb1:	sub	80h
	ld	hl,nram
	cp	(hl)
	jp	nc,badarg
	ld	l,a
	ld	h,0
	ld	a,(nrom)
	ld	e,a
	ld	d,0
	add	hl,de
cb2:	add	hl,hl		; page = index * 2 + (offset >= 4000h)
	ld	de,(argv)
	bit	6,d
	jr	z,cb3
	inc	hl
cb3:	ld	a,d
	and	3Fh
	ld	d,a
	call	physcalc
	call	print
	db	13,10,'Bank ',0
	ld	a,(argb)
	call	phex8
	call	print
	db	'h +',0
	ld	hl,(argv)
	call	phex16
	call	print
	db	'h  page ',0
	ld	hl,(papage)
	call	phex16
	call	print
	db	'  physical ',0
	call	pphys
	call	crlf
	call	print
	db	'SSP:  PHY   then   B 0 ',0
	call	pphys
	call	print
	db	' X',13,10,0
	ret

needarg: call	print
	db	'Missing address.  MZINFO HELP lists the commands.',13,10,0
	ret
badarg:	call	print
	db	'No such bank or offset (RAM banks are 80h and up, offset below 8000h).',13,10,0
	ret

; ----------------------------------------------------------------------------
; PANEL
cmd_panel:
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,pnl_show
	call	toklen
	ld	e,b
	ld	d,0
	push	hl
	add	hl,de
	ld	(argp),hl
	pop	hl
	ld	de,pnlsub
	call	lookup2
	jr	c,pnlbad
	jp	(hl)
pnlbad:	call	print
	db	'PANEL: unknown subcommand (BRIGHTNESS, PROFILE or LAMP).',13,10,0
	ret

pnlsub:	db	'BRIGHTNESS',0
	dw	pnl_bri
	db	'PROFILE',0
	dw	pnl_pro
	db	'LAMP',0
	dw	pnl_lamp
	db	0

; PANEL BRIGHTNESS n | + | -   (0-255; + and - move by 20, clipped)
pnl_bri:
	ld	a,FPA0
	ld	(pn_port),a
	ld	a,255
	ld	(pn_max),a
	ld	a,20
	ld	(pn_step),a
	call	print
	db	'Brightness (A0h): ',0
	jr	pnl_set

; PANEL PROFILE n | + | -      (0-7; + and - move by 1, clipped)
pnl_pro:
	ld	a,FPA0+7
	ld	(pn_port),a
	ld	a,7
	ld	(pn_max),a
	ld	a,1
	ld	(pn_step),a
	call	print
	db	'Profile (A7h): ',0

; Read the register, work out the new value from the argument, write it.
pnl_set:
	ld	a,(pn_port)
	ld	c,a
	ld	b,0
	in	a,(c)
	ld	hl,pn_max
	ld	d,a
	ld	a,(hl)
	cp	7
	ld	a,d
	jr	nz,ps0
	and	7		; the profile register has 3 bits
ps0:	ld	(pn_old),a
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,ps_show	; no argument: just report the current value
	cp	'+'
	jr	z,ps_pm
	cp	'-'
	jr	z,ps_pm
	call	getdec
	jr	c,ps_bad
	ld	a,(hl)		; nothing but spaces may follow the number
	or	a
	jr	z,ps_n1
	cp	' '
	jr	nz,ps_bad
ps_n1:	ld	a,d
	or	a
	jr	nz,ps_bad
	ld	a,(pn_max)
	cp	e
	jr	c,ps_bad
	ld	a,e
	jr	ps_go
ps_pm:	ld	b,a		; the sign, which must stand alone
	inc	hl
	ld	a,(hl)
	or	a
	jr	z,ps_p1
	cp	' '
	jr	nz,ps_bad
ps_p1:	ld	a,b
	cp	'-'
	jr	z,ps_dn
ps_up:	ld	a,(pn_step)
	ld	b,a
	ld	a,(pn_old)
	add	a,b
	jr	c,ps_max
	ld	b,a
	ld	a,(pn_max)
	cp	b
	ld	a,b
	jr	nc,ps_go
ps_max:	ld	a,(pn_max)
	jr	ps_go
ps_dn:	ld	a,(pn_step)
	ld	b,a
	ld	a,(pn_old)
	sub	b
	jr	nc,ps_go
	xor	a
ps_go:	ld	(pn_new),a
	ld	a,(pn_port)
	ld	c,a
	ld	b,0
	ld	a,(pn_new)
	out	(c),a
	ld	a,(pn_old)
	call	pdec8
	call	print
	db	' -> ',0
	ld	a,(pn_new)
	call	pdec8
	call	crlf
	ret
ps_show: ld	a,(pn_old)
	call	pdec8
	call	crlf
	ret
ps_bad:	call	print
	db	13,10,'Give a number from 0 to ',0
	ld	a,(pn_max)
	call	pdec8
	call	print
	db	', or + or - to step by ',0
	ld	a,(pn_step)
	call	pdec8
	call	crlf
	ret

; PANEL LAMP model | n | + | -   lamp model in A4h bits 3:2 (0 SNAPSHOT,
; 1 LED, 2 INCANDESCENT; 3 is reserved and shown, and stepped, as LED).
; A read-modify-write: the mirror/framebuffer and refresh hold-off bits
; (1:0) are kept.  The OSD item Panel Lamps, unless set to Software,
; overrides what the LEDs show without changing A4h.
pnl_lamp:
	ld	c,FPA0+4
	in	a,(c)
	and	0Fh		; bits 7:4 read 0; keep only defined bits
	ld	(pn_mode),a
	rrca
	rrca
	and	3
	ld	(pn_old),a
	call	print
	db	'Lamp model (A4h bits 3:2): ',0
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,pl_show	; no argument: just report the current model
	call	toklen		; B = token length; nothing may follow it
	push	hl
	ld	e,b
	ld	d,0
	add	hl,de
	call	skipsp
	ld	a,(hl)
	pop	hl
	or	a
	jr	nz,pl_bad
	ld	a,b
	dec	a
	jr	nz,pl_nam	; longer than one character: a name
	ld	a,(hl)
	cp	'+'
	jr	z,pl_up
	cp	'-'
	jr	z,pl_dn
	sub	'0'
	cp	3
	jr	c,pl_go		; 0, 1 or 2
pl_nam:	ld	de,lampnm	; S, L, I or any longer prefix of a name
	call	lookup2
	jr	c,pl_bad
	ld	a,l
	jr	pl_go
pl_up:	call	pl_norm
	cp	2
	jr	z,pl_go
	inc	a
	jr	pl_go
pl_dn:	call	pl_norm
	or	a
	jr	z,pl_go
	dec	a
pl_go:	ld	(pn_new),a
	rlca
	rlca
	ld	b,a
	ld	a,(pn_mode)
	and	03h
	or	b
	ld	c,FPA0+4
	out	(c),a
	ld	a,(pn_old)
	call	plname
	call	print
	db	' -> ',0
	ld	a,(pn_new)
	call	plname
	call	crlf
	ret
pl_show: ld	a,(pn_old)
	call	plname
	call	crlf
	ret
pl_bad:	call	print
	db	13,10,'Give SNAPSHOT, LED or INCANDESCENT (or 0-2), or + or - to step',13,10,0
	ret

; current model with the reserved 3 taken as LED (1), for stepping
pl_norm: ld	a,(pn_old)
	cp	3
	ret	nz
	ld	a,1
	ret

; A = lamp model 0-3 -> its name
plname:	and	3
	ld	hl,lampstr
	or	a
	jr	z,pln2
	ld	b,a
pln1:	ld	a,(hl)
	inc	hl
	or	a
	jr	nz,pln1
	djnz	pln1
pln2:	ld	a,(hl)
	or	a
	ret	z
	call	putc
	inc	hl
	jr	pln2

lampnm:	db	'SNAPSHOT',0
	dw	0
	db	'LED',0
	dw	1
	db	'INCANDESCENT',0
	dw	2
	db	0
lampstr: db	'SNAPSHOT',0,'LED',0,'INCANDESCENT',0,'reserved (as LED)',0

; HL -> decimal digits -> DE (stops being valid above 255).  CF if no digit.
getdec:	ld	de,0
	ld	c,0
gd1:	ld	a,(hl)
	sub	'0'
	jr	c,gd2
	cp	10
	jr	nc,gd2
	push	hl
	ld	l,e
	ld	h,d
	add	hl,hl
	add	hl,hl
	add	hl,de
	add	hl,hl		; * 10
	ld	e,a
	ld	d,0
	add	hl,de
	ex	de,hl
	pop	hl
	inc	hl
	inc	c
	ld	a,d
	or	a
	jr	nz,gd2		; already above 255: stop, caller rejects
	jr	gd1
gd2:	ld	a,c
	or	a
	scf
	ret	z
	or	a
	ret

pnl_show:
	call	print
	db	13,10,'Front panel sense ports (F8h-FFh; read 0 with no board and no virtual panel):',13,10,0
	ld	hl,pnltab
	ld	b,4
pn1:	push	bc
	push	hl
	call	print
	db	'  ',0
	pop	hl
	call	prtext		; prints the label at HL, leaves HL after it
	ld	a,(hl)		; port number
	inc	hl
	push	hl
	ld	c,a
	ld	b,0
	in	a,(c)
	ld	(pnlv),a
	call	phex8
	call	print
	db	'h  ',0
	ld	a,(pnlv)
	call	pbin8
	call	crlf
	pop	hl
	pop	bc
	djnz	pn1
	call	print
	db	'  Switches S31..S0 = ',0
	ld	a,0FFh
	ld	c,a
	ld	b,0
	in	a,(c)
	ld	(pnlv),a
	call	phex8
	ld	c,0FEh
	in	a,(c)
	call	phex8
	ld	c,0FDh
	in	a,(c)
	call	phex8
	ld	c,0FCh
	in	a,(c)
	call	phex8
	call	print
	db	'h',13,10,'  Encoder cursor (FBh) = ',0
	ld	c,0FBh
	in	a,(c)
	call	phex8
	call	print
	db	'h',13,10,'  PHYS switch (S31)    = ',0
	ld	a,(pnlv)
	rlca
	jr	c,pnon
	call	print
	db	'off',0
	jr	pn2
pnon:	call	print
	db	'on',0
pn2:	call	print
	db	13,10,13,10,'Panel controller (A0h-A7h):',13,10
	db	'  brightness A0h = ',0
	ld	c,FPA0
	in	a,(c)
	call	phex8
	call	print
	db	'h   mode A4h = ',0
	ld	c,FPA0+4
	in	a,(c)
	ld	(pnlv),a
	call	phex8
	call	print
	db	'h (',0
	ld	a,(pnlv)
	bit	0,a
	jr	nz,pn3
	call	print
	db	'mirror',0
	jr	pn4
pn3:	call	print
	db	'framebuffer',0
pn4:	call	print
	db	', lamps ',0
	ld	a,(pnlv)
	rrca
	rrca
	call	plname
	call	print
	db	')   profile A7h = ',0
	ld	c,FPA0+7
	in	a,(c)
	and	7
	call	phex4
	call	crlf
	ret

pnltab:	db	'S31-S24  (FFh) = ',0,0FFh
	db	'S23-S16  (FEh) = ',0,0FEh
	db	'S15-S8   (FDh) = ',0,0FDh
	db	'S7-S0    (FCh) = ',0,0FCh


; ----------------------------------------------------------------------------
; SYS
cmd_sys:
	call	print
	db	13,10,'HBIOS: RomWBW ',0
	ld	a,(verde+1)
	rrca
	rrca
	rrca
	rrca
	and	0Fh
	call	pdec8
	ld	a,'.'
	call	putc
	ld	a,(verde+1)
	and	0Fh
	call	pdec8
	ld	a,'.'
	call	putc
	ld	a,(verde)
	rrca
	rrca
	rrca
	rrca
	and	0Fh
	call	pdec8
	call	print
	db	', platform ',0
	ld	a,(platid)
	call	pdec8
	call	print
	db	' (MrZ80)',13,10,0
	ld	bc,F_SYSGET*256+G_CPUINF
	rst	08h
	ld	a,h
	ld	(cpuvar),a
	ld	a,l
	ld	(cpumhz),a
	ld	(cpukhz),de
	call	print
	db	'CPU:    HBIOS believes ',0
	ld	hl,(cpukhz)
	call	pdec16
	call	print
	db	' kHz (',0
	ld	a,(cpumhz)
	call	pdec8
	call	print
	db	' MHz), variant code ',0
	ld	a,(cpuvar)
	call	phex8
	call	print
	db	'h',13,10,0
	call	getspd		; a core without the port: say nothing here
	jr	c,sys_ns
	call	print
	db	'        running at ',0
	call	pspeed
	call	crlf
sys_ns:	call	print
	db	'Memory: ',0
	ld	a,(nrom)
	call	banksk
	call	print
	db	' ROM, ',0
	ld	a,(nram)
	call	banksk
	call	print
	db	' RAM  (32K banks)',13,10,'Banks:  HBIOS ',0
	ld	a,(bidbios)
	call	phex8
	call	print
	db	'h, user ',0
	ld	a,(biduser)
	call	phex8
	ld	bc,F_SYSGET*256+G_APPBNK
	rst	08h
	push	hl
	call	print
	db	'h, apps ',0
	pop	hl
	push	hl
	ld	a,h
	call	phex8
	call	print
	db	'h x ',0
	pop	hl
	ld	a,l
	call	pdec8
	call	print
	db	13,10,'Physical: ROM image 0000000, RAM banks follow it; RAM bank 80h = ',0
	ld	a,(nrom)
	ld	l,a
	ld	h,0
	add	hl,hl		; page of the first RAM bank
	ld	de,0
	call	physcalc
	call	pphys
	call	crlf
	ret

; A = bank count -> "nn banks (nnnK)"
banksk:	ld	(pnlv),a
	call	pdec8
	call	print
	db	' banks (',0
	ld	a,(pnlv)
	ld	l,a
	ld	h,0
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl		; * 32
	call	pdec16
	ld	a,'K'
	call	putc
	ld	a,')'
	jp	putc

; ----------------------------------------------------------------------------
; PSG
cmd_psg:
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,psg_dump
	call	toklen
	ld	e,b
	ld	d,0
	push	hl
	add	hl,de
	ld	(argp),hl
	pop	hl
	ld	de,psgsub
	call	lookup2
	jp	c,psg_use
	jp	(hl)

psgsub:	db	'SHOW',0
	dw	psg_dump
	db	'TONE',0
	dw	psg_tone
	db	'OFF',0
	dw	psg_off
	db	'MIX',0
	dw	psg_mix
	db	'PAN',0
	dw	psg_pan
	db	'MASTER',0
	dw	psg_master
	db	'PLAY',0
	dw	psg_play
	db	0

; PSG PLAY: the RTTTL module (rtttl.inc)
psg_play:
	jp	rt_run

rt_prefix:
	call	print
	db	'MZINFO PSG PLAY',0
	ret

psg_use:
	call	print
	db	13,10,'PSG usage  (d = device 1 or 2, ch = A, B or C):',13,10
	db	'  PSG                       dump both chips and the stereo mixers',13,10
	db	'  PSG TONE d ch hz [vol]    play hz (28-20000) on a channel; vol 0-15, default 12',13,10
	db	'  PSG OFF [d [ch]]          silence everything, one chip or one channel',13,10
	db	'  PSG MIX d ch mode         mode = TONE, NOISE, BOTH or OFF (the chip mixer, R7)',13,10
	db	'  PSG PAN d ch pos          pos = LEFT, CENTRE, RIGHT or two gains 0-255 (L R)',13,10
	db	'  PSG MASTER n [n]          stereo master volume 0-255 (128 = 100%), both or L R',13,10
	db	'  PSG PLAY [d] [ch] [/vol] [/H] source   play an RTTTL ringtone (file or text)',13,10
	db	'The OSD "PSG Stereo" option rewrites the PAN gains when it changes.',13,10,0
	ret

psg_dump:
	ld	a,50h
	ld	(psgsel),a
	ld	a,51h
	ld	(psgdat),a
	ld	a,1
	ld	(psgn),a
	call	psgone
	ld	a,68h
	ld	(psgsel),a
	ld	a,60h
	ld	(psgdat),a
	ld	a,2
	ld	(psgn),a
	jp	psgone

psgone:	call	print
	db	13,10,'PSG ',0
	ld	a,(psgn)
	add	a,'0'
	call	putc
	call	print
	db	' (select ',0
	ld	a,(psgsel)
	call	phex8
	call	print
	db	'h, data ',0
	ld	a,(psgdat)
	call	phex8
	call	print
	db	'h)',13,10,0
	call	dis
	ld	hl,psgbuf
	ld	e,0
	ld	d,16
	call	rdregs
	ld	a,(psgn)
	cp	1
	jr	nz,pg1
	ld	hl,psgmix
	ld	e,80h
	ld	d,10
	call	rdregs
	ld	e,90h
	ld	d,10
	call	rdregs
pg1:	ld	a,(psgsel)
	ld	c,a
	ld	b,0
	xor	a
	out	(c),a		; leave the select latch on R0
	call	ens
	call	print
	db	'  R0-R15:',0
	ld	hl,psgbuf
	ld	b,16
pg2:	ld	a,' '
	call	putc
	ld	a,(hl)
	inc	hl
	call	phex8
	djnz	pg2
	call	print
	db	13,10,'  Tone period  A=',0
	ld	de,psgbuf
	call	pper
	call	print
	db	'  B=',0
	ld	de,psgbuf+2
	call	pper
	call	print
	db	'  C=',0
	ld	de,psgbuf+4
	call	pper
	call	print
	db	'  noise=',0
	ld	a,(psgbuf+6)
	call	phex8
	call	print
	db	13,10,'  Tone on: ',0
	ld	a,(psgbuf+7)
	ld	e,a
	call	pmix
	call	print
	db	'  noise on: ',0
	ld	a,(psgbuf+7)
	rrca
	rrca
	rrca
	ld	e,a
	call	pmix
	call	print
	db	'  volume A/B/C=',0
	ld	a,(psgbuf+8)
	call	phex8
	ld	a,'/'
	call	putc
	ld	a,(psgbuf+9)
	call	phex8
	ld	a,'/'
	call	putc
	ld	a,(psgbuf+10)
	call	phex8
	call	print
	db	' (bit 4 = envelope)',13,10,'  Envelope period=',0
	ld	a,(psgbuf+12)
	call	phex8
	ld	a,(psgbuf+11)
	call	phex8
	call	print
	db	'  shape=',0
	ld	a,(psgbuf+13)
	call	phex8
	call	crlf
	ld	a,(psgn)
	cp	1
	ret	nz
	call	print
	db	'  Stereo mixer L (80h-89h):',0
	ld	hl,psgmix
	ld	b,10
	call	pbytes
	call	print
	db	13,10,'  Stereo mixer R (90h-99h):',0
	ld	b,10
	call	pbytes
	call	crlf
	ret

; read D registers starting at register E of the selected PSG into (HL)...
rdregs:	ld	b,0
rr1:	ld	a,(psgsel)
	ld	c,a
	ld	a,e
	out	(c),a
	ld	a,(psgdat)
	ld	c,a
	in	a,(c)
	ld	(hl),a
	inc	hl
	inc	e
	dec	d
	jr	nz,rr1
	ret

; print B bytes at HL, each preceded by a space
pbytes:	ld	a,' '
	call	putc
	ld	a,(hl)
	inc	hl
	call	phex8
	djnz	pbytes
	ret

; DE -> low byte of a tone period register pair: print its 12 bits
pper:	ld	a,(de)
	ld	l,a
	inc	de
	ld	a,(de)
	and	0Fh
	call	phex4
	ld	a,l
	jp	phex8

; E = three mixer enable bits (0 = on) -> letters A B C or '-'
pmix:	ld	d,'A'
	ld	b,3
pm1:	ld	a,d
	bit	0,e
	jr	z,pm2
	ld	a,'-'
pm2:	call	putc
	srl	e
	inc	d
	djnz	pm1
	ret


; ----------------------------------------------------------------------------
; PSG subcommands: tone, off, mixer, pan, master volume

; A = 1 or 2 -> psgsel/psgdat/psgn for that chip
setdev:	ld	(psgn),a
	cp	1
	jr	nz,sd2
	ld	a,50h
	ld	(psgsel),a
	ld	a,51h
	ld	(psgdat),a
	ret
sd2:	ld	a,68h
	ld	(psgsel),a
	ld	a,60h
	ld	(psgdat),a
	ret

; E = register -> A = value
rdreg1:	ld	b,0
	ld	a,(psgsel)
	ld	c,a
	ld	a,e
	out	(c),a
	ld	a,(psgdat)
	ld	c,a
	in	a,(c)
	ret

; E = register, D = value
wrreg1:	ld	b,0
	ld	a,(psgsel)
	ld	c,a
	ld	a,e
	out	(c),a
	ld	a,(psgdat)
	ld	c,a
	ld	a,d
	out	(c),a
	ret

; R7 := (R7 & ~pg_clr) | pg_set
r7mod:	ld	e,7
	call	rdreg1
	ld	d,a
	ld	a,(pg_clr)
	cpl
	and	d
	ld	d,a
	ld	a,(pg_set)
	or	d
	ld	d,a
	ld	e,7
	jp	wrreg1

; A = channel 0..2 -> A = 1 << channel
chbit:	ld	b,a
	ld	a,1
	inc	b
	jr	chb2
chb1:	add	a,a
chb2:	djnz	chb1
	ret

jphl:	jp	(hl)

; ---- TONE d ch hz [vol] ---------------------------------------------------
psg_tone:
	call	a_dev
	jp	c,psg_use
	ld	(pg_d),a
	call	a_ch
	jp	c,psg_use
	ld	(pg_c),a
	call	a_num
	jp	c,psg_use
	ld	(pg_hz),de
	ld	a,12
	ld	(pg_vol),a
	call	a_more
	jr	z,pt1
	call	a_num
	jp	c,psg_use
	ld	a,d
	or	a
	jp	nz,psg_use
	ld	a,e
	cp	16
	jp	nc,psg_use
	ld	(pg_vol),a
	call	a_more
	jp	nz,psg_use
pt1:	ld	hl,(pg_hz)
	ld	de,28
	or	a
	sbc	hl,de
	jr	c,pt_badhz
	ld	hl,20000
	ld	de,(pg_hz)
	or	a
	sbc	hl,de
	jr	c,pt_badhz
	; period = (1789772/16 + hz/2) / hz  = (111861 + hz/2) / hz
	ld	hl,(pg_hz)
	srl	h
	rr	l
	ld	de,46325	; 111861 - 65536
	add	hl,de
	ld	(num),hl
	ld	a,1
	adc	a,0
	ld	(num+2),a
	xor	a
	ld	(num+3),a
	ld	de,(pg_hz)
	call	divnum
	ld	hl,(num)
	ld	a,h
	cp	10h
	jr	nc,pt_badhz
	ld	(pg_per),hl
	ld	a,(pg_d)
	call	setdev
	call	dis
	ld	a,(pg_c)
	add	a,a
	ld	e,a
	ld	a,(pg_per)
	ld	d,a
	call	wrreg1
	ld	a,(pg_c)
	add	a,a
	inc	a
	ld	e,a
	ld	a,(pg_per+1)
	ld	d,a
	call	wrreg1
	ld	a,(pg_c)
	add	a,8
	ld	e,a
	ld	a,(pg_vol)
	ld	d,a
	call	wrreg1
	ld	a,(pg_c)
	call	chbit
	ld	(pg_clr),a	; tone on: clear its R7 bit
	add	a,a
	add	a,a
	add	a,a
	ld	(pg_set),a	; noise off: set its R7 bit
	call	r7mod
	call	ens
	call	print
	db	13,10,'PSG ',0
	call	pmsgdc
	ld	hl,(pg_hz)
	call	pdec16
	call	print
	db	' Hz (period ',0
	ld	hl,(pg_per)
	call	pdec16
	call	print
	db	'), volume ',0
	ld	a,(pg_vol)
	call	pdec8
	call	crlf
	ret
pt_badhz: call	print
	db	13,10,'Frequency must be 28 to 20000 Hz.',13,10,0
	ret

; "1 channel A: "
pmsgdc:	ld	a,(pg_d)
	add	a,'0'
	call	putc
	call	print
	db	' channel ',0
	ld	a,(pg_c)
	add	a,'A'
	call	putc
	call	print
	db	': ',0
	ret

; ---- OFF [d [ch]] ---------------------------------------------------------
psg_off:
	ld	a,1
	ld	(pg_d0),a
	inc	a
	ld	(pg_d1),a
	xor	a
	ld	(pg_c0),a
	ld	a,2
	ld	(pg_c1),a
	call	a_more
	jr	z,po1
	call	a_dev
	jp	c,psg_use
	ld	(pg_d0),a
	ld	(pg_d1),a
	call	a_more
	jr	z,po1
	call	a_ch
	jp	c,psg_use
	ld	(pg_c0),a
	ld	(pg_c1),a
	call	a_more
	jp	nz,psg_use
po1:	call	dis
	ld	a,(pg_d0)
po2:	ld	(pg_d),a
	call	setdev
	ld	a,(pg_c0)
po3:	ld	(pg_c),a
	add	a,8
	ld	e,a
	ld	d,0
	call	wrreg1		; volume 0
	ld	a,(pg_c)
	call	chbit
	ld	d,a
	add	a,a
	add	a,a
	add	a,a
	or	d
	ld	(pg_set),a	; tone and noise both off in R7
	xor	a
	ld	(pg_clr),a
	call	r7mod
	ld	a,(pg_c)
	ld	hl,pg_c1
	cp	(hl)
	jr	z,po4
	inc	a
	jr	po3
po4:	ld	a,(pg_d)
	ld	hl,pg_d1
	cp	(hl)
	jr	z,po5
	inc	a
	jr	po2
po5:	call	ens
	call	print
	db	13,10,'Silenced (volume 0, tone and noise off in R7).',13,10,0
	ret

; ---- MIX d ch TONE|NOISE|BOTH|OFF -----------------------------------------
psg_mix:
	call	a_dev
	jp	c,psg_use
	ld	(pg_d),a
	call	a_ch
	jp	c,psg_use
	ld	(pg_c),a
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jp	z,psg_use
	call	toklen
	ld	e,b
	ld	d,0
	push	hl
	add	hl,de
	ld	(argp),hl
	pop	hl
	ld	de,mixtab
	call	lookup2
	jp	c,psg_use
	call	jphl
	ld	(pg_m),a
	call	a_more
	jp	nz,psg_use
	ld	a,(pg_c)
	call	chbit
	ld	d,a		; tone bit
	add	a,a
	add	a,a
	add	a,a
	ld	e,a		; noise bit
	ld	a,(pg_m)
	ld	b,a
	ld	c,0		; C = wanted R7 bits (1 = off)
	bit	0,b
	jr	nz,mx1
	ld	a,c
	or	d
	ld	c,a
mx1:	bit	1,b
	jr	nz,mx2
	ld	a,c
	or	e
	ld	c,a
mx2:	ld	a,c
	ld	(pg_set),a
	ld	a,d
	or	e
	xor	c
	ld	(pg_clr),a
	ld	a,(pg_d)
	call	setdev
	call	dis
	call	r7mod
	ld	e,7
	call	rdreg1
	ld	(pg_r7),a
	ld	a,(pg_c)
	add	a,8
	ld	e,a
	call	rdreg1
	ld	(pg_vol),a
	call	ens
	call	print
	db	13,10,'PSG ',0
	call	pmsgdc
	call	print
	db	'tone ',0
	ld	a,(pg_c)
	call	chbit
	ld	d,a
	ld	a,(pg_r7)
	and	d
	call	onoff
	call	print
	db	', noise ',0
	ld	a,(pg_c)
	call	chbit
	add	a,a
	add	a,a
	add	a,a
	ld	d,a
	ld	a,(pg_r7)
	and	d
	call	onoff
	call	print
	db	'  (volume register ',0
	ld	a,(pg_vol)
	call	phex8
	call	print
	db	'h; a channel is silent while its volume is 0)',13,10,0
	ret

; A = masked R7 bits: nonzero means OFF
onoff:	or	a
	jr	nz,oo1
	call	print
	db	'on',0
	ret
oo1:	call	print
	db	'off',0
	ret

mixtab:	db	'TONE',0
	dw	md_tone
	db	'NOISE',0
	dw	md_noise
	db	'BOTH',0
	dw	md_both
	db	'OFF',0
	dw	md_off
	db	0
md_tone: ld	a,1
	ret
md_noise: ld	a,2
	ret
md_both: ld	a,3
	ret
md_off:	xor	a
	ret

; ---- PAN d ch LEFT|CENTRE|RIGHT | lg rg -----------------------------------
psg_pan:
	call	a_dev
	jp	c,psg_use
	ld	(pg_d),a
	call	a_ch
	jp	c,psg_use
	ld	(pg_c),a
	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jp	z,psg_use
	cp	'0'
	jr	c,pp_word
	cp	'9'+1
	jr	nc,pp_word
	call	a_num
	jp	c,psg_use
	ld	a,d
	or	a
	jp	nz,psg_use
	ld	a,e
	ld	(pg_lg),a
	call	a_num
	jp	c,psg_use
	ld	a,d
	or	a
	jp	nz,psg_use
	ld	a,e
	ld	(pg_rg),a
	jr	pp_go
pp_word: call	toklen
	ld	e,b
	ld	d,0
	push	hl
	add	hl,de
	ld	(argp),hl
	pop	hl
	ld	de,pantab
	call	lookup2
	jp	c,psg_use
	call	jphl
pp_go:	call	a_more
	jp	nz,psg_use
	ld	a,(pg_d)
	dec	a
	ld	b,a
	add	a,a
	add	a,b		; (device - 1) * 3
	ld	b,a
	ld	a,(pg_c)
	add	a,b
	ld	(pg_in),a	; mixer input 0..5
	ld	a,1
	call	setdev		; the mixers are behind device 1's ports
	call	dis
	ld	a,(pg_in)
	add	a,80h
	ld	e,a
	ld	a,(pg_lg)
	ld	d,a
	call	wrreg1
	ld	a,(pg_in)
	add	a,90h
	ld	e,a
	ld	a,(pg_rg)
	ld	d,a
	call	wrreg1
	call	ens
	call	print
	db	13,10,'PSG ',0
	call	pmsgdc
	call	print
	db	'left gain ',0
	ld	a,(pg_lg)
	call	pdec8
	call	print
	db	', right gain ',0
	ld	a,(pg_rg)
	call	pdec8
	call	crlf
	ret

pantab:	db	'LEFT',0
	dw	pn_left
	db	'CENTRE',0
	dw	pn_cent
	db	'CENTER',0
	dw	pn_cent
	db	'RIGHT',0
	dw	pn_right
	db	0
pn_left: ld	a,96
	ld	(pg_lg),a
	ld	a,32
	ld	(pg_rg),a
	ret
pn_cent: ld	a,64
	ld	(pg_lg),a
	ld	(pg_rg),a
	ret
pn_right: ld	a,32
	ld	(pg_lg),a
	ld	a,96
	ld	(pg_rg),a
	ret

; ---- MASTER n [n] -----------------------------------------------------------
psg_master:
	call	a_num
	jp	c,psg_use
	ld	a,d
	or	a
	jp	nz,psg_use
	ld	a,e
	ld	(pg_lg),a
	ld	(pg_rg),a
	call	a_more
	jr	z,pm_go
	call	a_num
	jp	c,psg_use
	ld	a,d
	or	a
	jp	nz,psg_use
	ld	a,e
	ld	(pg_rg),a
	call	a_more
	jp	nz,psg_use
pm_go:	ld	a,1
	call	setdev
	call	dis
	ld	e,86h
	ld	a,(pg_lg)
	ld	d,a
	call	wrreg1
	ld	e,96h
	ld	a,(pg_rg)
	ld	d,a
	call	wrreg1
	call	ens
	call	print
	db	13,10,'PSG master volume: left ',0
	ld	a,(pg_lg)
	call	pdec8
	call	print
	db	', right ',0
	ld	a,(pg_rg)
	call	pdec8
	call	print
	db	'  (128 = 100%)',13,10,0
	ret

; ----------------------------------------------------------------------------
; TIMER
cmd_timer:
	call	print
	db	13,10,'Uptime counter (benchmark timer, runs from core load):',13,10,'  ',0
	ld	b,0
	ld	c,TMSC
	out	(c),a		; latch channel 0 (ms)
	ld	hl,num
	ld	d,4
tm1:	in	a,(c)
	ld	(hl),a
	inc	hl
	inc	c
	dec	d
	jr	nz,tm1
	ld	hl,num
	ld	de,numsv
	ld	bc,4
	ldir
	call	pdec32
	call	print
	db	' ms  =  ',0
	ld	hl,numsv
	ld	de,num
	ld	bc,4
	ldir
	ld	de,1000
	call	divnum
	ld	de,60
	call	divnum
	ld	a,l
	ld	(tsec),a
	ld	de,60
	call	divnum
	ld	a,l
	ld	(tmin),a
	ld	de,24
	call	divnum
	ld	a,l
	ld	(thr),a
	ld	hl,(num)
	call	pdec16
	call	print
	db	' d ',0
	ld	a,(thr)
	call	pdec2
	ld	a,':'
	call	putc
	ld	a,(tmin)
	call	pdec2
	ld	a,':'
	call	putc
	ld	a,(tsec)
	call	pdec2
	call	print
	db	13,10,13,10,'Interval timer (D0h-D4h):',13,10,'  interval ',0
	ld	b,0
	ld	c,TIMRV
	in	a,(c)
	ld	l,a
	inc	c
	in	a,(c)
	ld	h,a
	call	pdec16
	call	print
	db	' ms   status D2h = ',0
	ld	c,TIMRV+2
	in	a,(c)
	ld	(pnlv),a
	call	phex8
	call	print
	db	'h  ',0
	ld	a,(pnlv)
	ld	e,a
	ld	hl,sttab
	ld	b,6
st1:	srl	e
	jr	nc,st2
	call	prtext
	jr	st3
st2:	call	skiptext
st3:	djnz	st1
	call	print
	db	13,10,'  tick count (since the interval was programmed) ',0
	call	dis
	ld	b,0
	ld	c,TIMTK
	out	(c),a		; freeze the 32-bit tick count
	ld	hl,num
	ld	d,4
tm2:	in	a,(c)
	ld	(hl),a
	inc	hl
	dec	d
	jr	nz,tm2
	call	ens
	call	pdec32
	call	crlf
	ret

sttab:	db	'EXPIRED ',0
	db	'OVERFLOW ',0
	db	'RUNNING ',0
	db	'INTREQ ',0
	db	'IE ',0
	db	'AUTO ',0

; ----------------------------------------------------------------------------
; RTC
cmd_rtc:
	call	dis
	ld	hl,rtcbuf
	ld	de,rtcidx
rt1:	ld	a,(de)
	cp	0FFh
	jr	z,rt2
	out	(RTCIX),a
	in	a,(RTCDT)
	ld	(hl),a
	inc	hl
	inc	de
	jr	rt1
rt2:	call	ens
	ld	a,(rtcbuf+8)	; register B
	and	4		; DM: 1 = binary
	ld	(rtcdm),a
	call	print
	db	13,10,'Real-time clock (DS12887): 20',0
	ld	a,(rtcbuf+6)
	call	prtv
	ld	a,'-'
	call	putc
	ld	a,(rtcbuf+5)
	call	prtv
	ld	a,'-'
	call	putc
	ld	a,(rtcbuf+4)
	call	prtv
	ld	a,' '
	call	putc
	ld	a,(rtcbuf+2)
	call	prtv
	ld	a,':'
	call	putc
	ld	a,(rtcbuf+1)
	call	prtv
	ld	a,':'
	call	putc
	ld	a,(rtcbuf+0)
	call	prtv
	call	print
	db	13,10,'  register A=',0
	ld	a,(rtcbuf+7)
	call	phex8
	call	print
	db	'h  B=',0
	ld	a,(rtcbuf+8)
	call	phex8
	call	print
	db	'h  D=',0
	ld	a,(rtcbuf+9)
	call	phex8
	call	print
	db	'h (bit 7 = VRT, time valid)  ',0
	ld	a,(rtcdm)
	or	a
	jr	z,rt3
	call	print
	db	'binary',0
	jr	rt4
rt3:	call	print
	db	'BCD',0
rt4:	call	crlf
	ret

; register indexes read: sec min hour dow day month year A B D (FFh ends)
rtcidx:	db	0,2,4,6,7,8,9,0Ah,0Bh,0Dh,0FFh

prtv:	ld	e,a
	ld	a,(rtcdm)
	or	a
	ld	a,e
	jp	z,phex8
	jp	pdec2

; ----------------------------------------------------------------------------
; helpers
; HL -> hex digits -> DE.  CF if there were none.  HL advances.
gethex:	call	skipsp
	ld	de,0
	ld	c,0
gx1:	ld	a,(hl)
	call	hexval
	jr	c,gx2
	push	hl
	ex	de,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	or	l
	ld	l,a
	ex	de,hl
	pop	hl
	inc	hl
	inc	c
	jr	gx1
gx2:	ld	a,c
	or	a
	scf
	ret	z
	or	a
	ret

; A = ASCII (upper case) -> A = 0..15 with NC, or CF
hexval:	sub	'0'
	ret	c
	cp	10
	jr	c,hv1
	sub	'A'-'0'
	ret	c
	cp	6
	jr	nc,hv2
	add	a,10
hv1:	or	a
	ret
hv2:	scf
	ret

; print the zero-terminated text at HL; HL ends after the terminator
prtext:	ld	a,(hl)
	inc	hl
	or	a
	ret	z
	call	putc
	jr	prtext

skiptext: ld	a,(hl)
	inc	hl
	or	a
	jr	nz,skiptext
	ret

; A -> "1000 0000"
pbin8:	ld	e,a
	ld	b,8
pb1:	ld	a,b
	cp	4
	jr	nz,pb2
	ld	a,' '
	call	putc
pb2:	ld	a,'0'
	rl	e
	jr	nc,pb3
	inc	a
pb3:	call	putc
	djnz	pb1
	ret

; ----------------------------------------------------------------------------
	include	mzlib.inc
	include	rtttl.inc

oldsp:	dw	0
bidbios: db	0
biduser: db	0
nrom:	db	0
nram:	db	0
cpuvar:	db	0
cpumhz:	db	0
cpukhz:	dw	0
argv:	dw	0
argb:	db	0
frno:	db	0
papage:	dw	0
paoff:	dw	0
pahi:	dw	0
palo:	dw	0
bcidx:	dw	0
bcid:	db	0
pnlv:	db	0
pn_port: db	0
pg_d:	db	0
pg_c:	db	0
pg_d0:	db	0
pg_d1:	db	0
pg_c0:	db	0
pg_c1:	db	0
pg_vol:	db	0
pg_hz:	dw	0
pg_per:	dw	0
pg_set:	db	0
pg_clr:	db	0
pg_m:	db	0
pg_r7:	db	0
pg_lg:	db	0
pg_rg:	db	0
pg_in:	db	0
pn_max:	db	0
pn_step: db	0
pn_old:	db	0
pn_new:	db	0
pn_mode: db	0
psgsel:	db	0
psgdat:	db	0
psgn:	db	0
tsec:	db	0
tmin:	db	0
thr:	db	0
rtcdm:	db	0
numsv:	dw	0,0
psgbuf:	ds	16
psgmix:	ds	20
rtcbuf:	ds	12
cmdbuf:	ds	130
	ds	64
stack:	ds	2
progend:
	end	start
