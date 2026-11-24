; ============================================================================
; bnktest.asm  -  RomWBW HBIOS inter-bank copy / peek / poke test (CP/M)
; ----------------------------------------------------------------------------
; Checks HBIOS SYSSETCPY/SYSBNKCPY ($F4/$F5) and SYSPEEK/SYSPOKE ($FA/$FB)
; on the MrZ80, and times them with the BenchTimer.  Written to verify the
; MRZ80DAENABLE option in RomWBW (copy/peek/poke through the MMU
; direct-access port), but it runs unchanged on either kind of ROM, so the
; same .COM gives the before/after numbers.
;
; Every byte HBIOS copies is checked through a path that does not use
; HBIOS or the direct-access port: the program maps the bank's 16K page
; into frame 1 ($4000-$7FFF) itself, interrupts off, and reads it there.
; Addresses at or above $8000 are the common bank and are read directly.
;
; The physical page of bank B, address A (< $8000) is
;     index = B (ROM bank) or (B & $7F) + ROMSIZE/32 (RAM bank)
;     page  = index * 2 + A14
; with ROMSIZE = 512K on the MrZ80.  At start the program checks this
; formula against the MMU's own frame 1 register for the user bank.  The
; user bank itself is the bank mapped while the program runs, so it is
; read and written directly.
;
; Memory it writes:
;   - the first two RomWBW application banks (SYSGET APPBNKS), anywhere;
;   - its own TPA: $2000-$7FFF (user bank) and $8000-$BFFF (common);
;   - its stack at $C000-$C0FF.
; The program itself must end below $2000, and the TPA must reach $C200.
; ROM bank 1 is only read.
;
; Tests:
;   1. A table of copies: lengths 0..32K, odd offsets, source/destination
;      crossing a 16K page and crossing $8000 into common, source or
;      destination in common, same bank, ROM source.  The destination is
;      pre-filled with E5 including one guard byte each side; after the
;      copy every byte must equal the source and both guards must be E5.
;      1a runs the table through HBIOS (RST 08).  1b runs it again through
;      the proxy entry HB_BNKCPY (FFF6h), the way CP/M 3's ?MOVE does, and
;      also requires the LDIR-style return HL = src+len, DE = dst+len,
;      BC = 0 that CP/M 3 depends on.
;   2. 512 random POKE/PEEK pairs over the app banks, user low TPA and
;      common: POKE then read independently, write independently then PEEK.
;   3. Timing: 16 x 32K bank copies (512 KB), and 4096 PEEKs.
;
; BUILD: make -C testing bnktest.com      (um80/ul80, origin 100h)
; RUN:   copy BNKTEST.COM to a RomWBW disk, then  A>BNKTEST
; ============================================================================

	.z80

BDOS	equ	0005h
MMUF1	equ	0B1h		; MMU frame 1 page register, bits 7:0
MMUF1H	equ	0B5h		; MMU frame 1 page register, bits 15:8
TUS	equ	0C8h		; BenchTimer channel 2 (microseconds)
RAMOFS	equ	16		; ROMSIZE/32: first RAM bank's 32K index
ROMBNK	equ	01h		; ROM bank used as a read-only source

SCRLO	equ	2000h		; user-bank scratch $2000-$7FFF
STKTOP	equ	0C100h		; own stack $C000-$C0FF
TPAMIN	equ	0C2h		; BDOS entry page must be at least this

FILL	equ	0E5h		; destination pre-fill and guard value

; HBIOS function codes (B), RST 08
F_SETCPY equ	0F4h
F_BNKCPY equ	0F5h
F_SYSGET equ	0F8h
F_PEEK	equ	0FAh
F_POKE	equ	0FBh
G_BNKINF equ	0F2h		; SYSGET: D = BIOS bank, E = user bank
G_APPBNK equ	0F5h		; SYSGET: H = first app bank, L = count

; HBIOS proxy interface (top 32 bytes of memory, fixed addresses)
HBSRCB	equ	0FFE4h		; HB_SRCBNK
HBDSTB	equ	0FFE7h		; HB_DSTBNK
HBCPY	equ	0FFF6h		; HB_BNKCPY: HL = src, DE = dst, BC = len

; ----------------------------------------------------------------------------
start:	ld	(oldsp),sp
	ld	a,(BDOS+2)	; top of TPA
	cp	TPAMIN
	jr	nc,tpaok
	call	print
	db	'TPA too small: need BDOS at C200h or above',13,10,0
	ret
tpaok:	ld	sp,STKTOP
	ld	hl,progend	; program must not reach the low scratch
	ld	de,SCRLO
	or	a
	sbc	hl,de
	jr	c,sizeok
	call	print
	db	'Program too large: it reaches 2000h',13,10,0
	jp	exit
sizeok:
	call	print
	db	13,10,'BNKTEST - HBIOS bank copy / peek / poke test',13,10,0

	; --- banks ----------------------------------------------------------
	ld	bc,F_SYSGET*256+G_BNKINF
	rst	08h
	ld	a,e
	ld	(banks+0),a	; selector 0 = user bank
	ld	bc,F_SYSGET*256+G_APPBNK
	rst	08h
	ld	a,l
	cp	2
	jr	nc,appok
	call	print
	db	'Need at least 2 application banks',13,10,0
	jp	exit
appok:	ld	a,h
	ld	(banks+1),a	; selector 1 = first app bank
	inc	a
	ld	(banks+2),a	; selector 2 = second app bank
	ld	a,ROMBNK
	ld	(banks+3),a	; selector 3 = ROM bank (read only)

	call	print
	db	'User bank ',0
	ld	a,(banks+0)
	call	phex8
	call	print
	db	'  app banks ',0
	ld	a,(banks+1)
	call	phex8
	ld	a,' '
	call	putc
	ld	a,(banks+2)
	call	phex8
	call	print
	db	'  ROM bank ',0
	ld	a,(banks+3)
	call	phex8
	call	crlf

	; --- frame 1 save + mapping formula check ----------------------------
	in	a,(MMUF1)
	ld	(f1lo),a
	in	a,(MMUF1H)
	ld	(f1hi),a
	ld	a,(banks+0)
	ld	hl,4000h
	call	pagefor
	ld	b,a
	ld	a,(f1lo)
	cp	b
	jr	nz,mapbad
	ld	a,(f1hi)
	or	a
	jr	z,mapok
mapbad:	call	print
	db	'Frame 1 is page ',0
	ld	a,(f1hi)
	call	phex8
	ld	a,(f1lo)
	call	phex8
	call	print
	db	', not the page computed for the user bank; '
	db	'ROMSIZE assumption wrong?',13,10,0
	jp	exit
mapok:

	; --- 1. copy table, through HBIOS (RST 08) and then through the -------
	; --- proxy entry HB_BNKCPY at FFF6h, as CP/M 3's ?MOVE calls it --------
	call	print
	db	13,10,'1a. Bank copies via HBIOS SYSSETCPY/SYSBNKCPY',13,10,0
	xor	a
	ld	(viaprx),a
	call	ctable
	call	print
	db	13,10,'1b. Bank copies via HB_BNKCPY (FFF6h), checking HL/DE/BC',13,10,0
	ld	a,1
	ld	(viaprx),a
	call	ctable
	jr	cdone

ctable:	ld	ix,cases
	xor	a
	ld	(caseno),a
cloop:	ld	a,(ix+0)
	cp	0FFh
	jr	z,cdone1
	ld	(cptr),ix	; BDOS/HBIOS need not preserve IX
	call	runcase
	ld	ix,(cptr)
	ld	de,9
	add	ix,de
	ld	hl,caseno
	inc	(hl)
	jr	cloop
cdone1:	ret
cdone:

	; --- 2. peek / poke --------------------------------------------------
	call	print
	db	13,10,'2. Peek/poke, 512 random pairs: ',0
	call	pptest

	; --- 3. timing -------------------------------------------------------
	call	print
	db	13,10,'3. Timing',13,10,0
	call	bench

	call	print
	db	13,10,'Total failures: ',0
	ld	hl,(failcnt)
	call	pdec16
	call	crlf

exit:	ld	sp,(oldsp)
	ret

; ----------------------------------------------------------------------------
; copy cases: source selector, source address, destination selector,
; destination address, length, fill-source flag.  Every address touched,
; including the guard bytes either side of the destination, is inside the
; regions listed in the header.  Selector: 0 user, 1 app0, 2 app1, 3 ROM.
cases:
	db 0
	dw 2000h
	db 1
	dw 0100h,0000h
	db 1		; zero length: guards only
	db 0
	dw 2000h
	db 1
	dw 0100h,0001h
	db 1
	db 0
	dw 2001h
	db 1
	dw 0203h,00FFh
	db 1
	db 0
	dw 2000h
	db 1
	dw 0100h,0100h
	db 1
	db 0
	dw 2080h
	db 1
	dw 0400h,0101h
	db 1
	db 0
	dw 2000h
	db 1
	dw 3F80h,0200h
	db 1		; destination crosses a 16K page
	db 1
	dw 3F80h
	db 2
	dw 0010h,0200h
	db 1		; source crosses a 16K page
	db 1
	dw 7F80h
	db 0
	dw 3000h,0100h
	db 1		; source crosses $8000 into common
	db 0
	dw 3000h
	db 2
	dw 7F00h,0200h
	db 1		; destination crosses $8000 into common
	db 2
	dw 0001h
	db 1
	dw 0001h,7FFEh
	db 1		; nearly a whole bank
	db 1
	dw 1234h
	db 2
	dw 5678h,1111h
	db 1		; odd everything
	db 0
	dw 9000h
	db 1
	dw 0100h,0800h
	db 1		; source in common
	db 1
	dw 0100h
	db 0
	dw 0A000h,0800h
	db 1		; destination in common
	db 1
	dw 0000h
	db 1
	dw 4000h,1000h
	db 1		; same bank, disjoint
	db 3
	dw 0000h
	db 0
	dw 2000h,0100h
	db 0		; ROM source
	db 3
	dw 7F00h
	db 0
	dw 4000h,0200h
	db 0		; ROM source crossing into common
	db 0
	dw 7FFFh
	db 1
	dw 2000h,0002h
	db 1		; 2 bytes either side of $8000
	db 1
	dw 2000h
	db 2
	dw 2000h,4001h
	db 1		; 16K + 1
	db 0FFh		; end

; ----------------------------------------------------------------------------
; run the case at IX
runcase:
	ld	a,(ix+0)
	call	selbank
	ld	(sbank),a
	ld	l,(ix+1)
	ld	h,(ix+2)
	ld	(saddr),hl
	ld	a,(ix+3)
	call	selbank
	ld	(dbank),a
	ld	l,(ix+4)
	ld	h,(ix+5)
	ld	(daddr),hl
	ld	l,(ix+6)
	ld	h,(ix+7)
	ld	(clen),hl
	ld	a,(ix+8)
	ld	(cfill),a
	ld	a,(caseno)	; pattern seed differs per case
	add	a,a
	add	a,a
	add	a,a
	add	a,37
	ld	(seed),a

	; header
	ld	a,(caseno)
	inc	a
	call	pdec8
	call	print
	db	'. ',0
	ld	a,(sbank)
	call	phex8
	ld	a,':'
	call	putc
	ld	hl,(saddr)
	call	phex16
	call	print
	db	' -> ',0
	ld	a,(dbank)
	call	phex8
	ld	a,':'
	call	putc
	ld	hl,(daddr)
	call	phex16
	call	print
	db	' len ',0
	ld	hl,(clen)
	call	phex16
	call	print
	db	'  ',0

	; fill the source with the pattern (skipped for ROM)
	ld	a,(cfill)
	or	a
	jr	z,nofill
	ld	de,0
fill1:	call	idxend		; DE = len?
	jr	z,nofill
	call	gen		; C := pattern(DE)
	ld	hl,(saddr)
	add	hl,de
	ld	a,(sbank)
	call	wrb
	inc	de
	jr	fill1
nofill:
	; pre-fill destination and the guard bytes with FILL
	ld	hl,(daddr)
	dec	hl
	ld	de,(clen)
	inc	de
	inc	de
	ld	c,FILL
pf1:	ld	a,(dbank)
	call	wrb
	inc	hl
	dec	de
	ld	a,d
	or	e
	jr	nz,pf1

	ld	hl,0
	ld	(errs),hl
	ld	a,(viaprx)
	or	a
	jr	nz,cpprx

	; the copy under test, through HBIOS
	ld	a,(sbank)
	ld	e,a
	ld	a,(dbank)
	ld	d,a
	ld	hl,(clen)
	ld	b,F_SETCPY
	rst	08h
	ld	hl,(saddr)
	ld	de,(daddr)
	ld	b,F_BNKCPY
	rst	08h
	jr	verify

	; the copy under test, through the proxy entry, as CP/M 3 does it
cpprx:	ld	a,(sbank)
	ld	(HBSRCB),a
	ld	a,(dbank)
	ld	(HBDSTB),a
	ld	hl,(saddr)
	ld	de,(daddr)
	ld	bc,(clen)
	call	HBCPY
	ld	(rhl),hl
	ld	(rde),de
	ld	(rbc),bc
	ld	hl,(saddr)	; HL must be src + len
	ld	de,(clen)
	add	hl,de
	ex	de,hl
	ld	hl,(rhl)
	or	a
	sbc	hl,de
	jr	nz,regbad
	ld	hl,(daddr)	; DE must be dst + len
	ld	de,(clen)
	add	hl,de
	ex	de,hl
	ld	hl,(rde)
	or	a
	sbc	hl,de
	jr	nz,regbad
	ld	hl,(rbc)	; BC must be 0
	ld	a,h
	or	l
	jr	z,verify
regbad:	ld	hl,(errs)
	inc	hl
	ld	(errs),hl
	call	print
	db	'RETURNED HL/DE/BC ',0
	ld	hl,(rhl)
	call	phex16
	ld	a,'/'
	call	putc
	ld	hl,(rde)
	call	phex16
	ld	a,'/'
	call	putc
	ld	hl,(rbc)
	call	phex16
	ld	a,' '
	call	putc

	; verify
verify:	ld	de,0
ver1:	call	idxend
	jr	z,verg
	ld	hl,(saddr)
	add	hl,de
	ld	a,(sbank)
	call	rdb
	ld	c,a		; C := expected
	ld	hl,(daddr)
	add	hl,de
	ld	a,(dbank)
	call	rdb		; A := got
	cp	c
	call	nz,mismatch
	inc	de
	jr	ver1
verg:	ld	hl,(daddr)	; guard below
	dec	hl
	ld	a,(dbank)
	call	rdb
	cp	FILL
	ld	de,0FFFFh
	ld	c,FILL
	call	nz,mismatch
	ld	hl,(daddr)	; guard above
	ld	de,(clen)
	add	hl,de
	ld	a,(dbank)
	call	rdb
	cp	FILL
	ld	c,FILL
	call	nz,mismatch	; DE = len: reported as offset len
	ld	hl,(errs)
	ld	a,h
	or	l
	jr	nz,cfail
	call	print
	db	'OK',13,10,0
	ret
cfail:	call	print
	db	' -- ',0
	ld	hl,(errs)
	call	pdec16
	call	print
	db	' errors',13,10,0
	ld	hl,(failcnt)
	inc	hl
	ld	(failcnt),hl
	ret

; A = got, C = expected, DE = offset; report the first one only
mismatch:
	push	af
	ld	hl,(errs)
	inc	hl
	ld	(errs),hl
	dec	hl
	ld	a,h
	or	l
	jr	nz,mm9
	call	print
	db	'FAIL at +',0
	ex	de,hl
	call	phex16
	ex	de,hl
	call	print
	db	' got ',0
	pop	af
	push	af
	call	phex8
	call	print
	db	' want ',0
	ld	a,c
	call	phex8
mm9:	pop	af
	ret

; Z if DE == (clen)
idxend:	ld	hl,(clen)
	or	a
	sbc	hl,de
	ret

; C := pattern byte for offset DE.  Differs between 256-byte pages so a
; piece copied to or from the wrong page shows up.
gen:	ld	a,d
	add	a,a
	add	a,a
	add	a,d		; 5 * D
	ld	hl,seed
	add	a,(hl)
	xor	e
	ld	c,a
	ret

; A := banks[A]
selbank:
	push	hl
	ld	hl,banks
	add	a,l
	ld	l,a
	jr	nc,sb1
	inc	h
sb1:	ld	a,(hl)
	pop	hl
	ret

; ----------------------------------------------------------------------------
; independent memory access (no HBIOS, no direct-access port)

; A := physical 16K page of bank A, address HL (< 8000h)
pagefor:
	or	a
	jp	p,pf2		; ROM bank: index = id
	and	7Fh
	add	a,RAMOFS
pf2:	add	a,a		; index * 2
	bit	6,h
	ret	z
	inc	a
	ret

; A := byte at bank A, address HL.  BC, DE, HL preserved.
; Common, and the user bank (the one mapped now), are read directly; any
; other bank through frame 1.
rdb:	bit	7,h
	jr	nz,rdb0
	push	hl
	ld	hl,banks+0
	cp	(hl)
	pop	hl
	jr	nz,rdb1
rdb0:	ld	a,(hl)		; common or user bank
	ret
rdb1:	push	hl
	call	pagefor
	di
	out	(MMUF1),a
	ld	a,h
	and	3Fh
	or	40h
	ld	h,a
	ld	a,(hl)
	push	af
	ld	a,(f1lo)
	out	(MMUF1),a
	ld	a,(f1hi)
	out	(MMUF1H),a
	pop	af
	ei
	pop	hl
	ret

; byte at bank A, address HL := C.  BC, DE, HL preserved.
wrb:	bit	7,h
	jr	nz,wrb0
	push	hl
	ld	hl,banks+0
	cp	(hl)
	pop	hl
	jr	nz,wrb1
wrb0:	ld	(hl),c		; common or user bank
	ret
wrb1:	push	hl
	call	pagefor
	di
	out	(MMUF1),a
	ld	a,h
	and	3Fh
	or	40h
	ld	h,a
	ld	(hl),c
	ld	a,(f1lo)
	out	(MMUF1),a
	ld	a,(f1hi)
	out	(MMUF1H),a
	ei
	pop	hl
	ret

; ----------------------------------------------------------------------------
; 2. peek/poke: 512 random (bank, address, value)
pptest:	ld	hl,0
	ld	(errs),hl
	ld	hl,512
	ld	(cnt),hl
pp1:	call	rnd		; bank: user, app0 or app1
	ld	a,l
	and	3
	cp	3
	jr	nz,pp2
	xor	a
pp2:	ld	b,a		; B := selector
	call	selbank
	ld	(pbank),a
	call	rnd		; address
	ld	a,b
	or	a
	jr	z,ppusr
	bit	7,l		; app bank: low 32K, or common scratch
	jr	nz,ppcom
	ld	a,h
	and	7Fh		; 0000-7FFF
	ld	h,a
	jr	ppadr
ppusr:	bit	7,l		; user bank: 2000-5FFF, or common scratch
	jr	nz,ppcom
	ld	a,h
	and	3Fh
	add	a,20h		; 2000-5FFF
	ld	h,a
	jr	ppadr
ppcom:	ld	a,h
	and	3Fh
	or	80h		; 8000-BFFF
	ld	h,a
ppadr:	ld	(paddr),hl
	call	rnd
	ld	a,l
	ld	(pval),a

	ld	a,(pbank)	; POKE, then read it independently
	ld	d,a
	ld	hl,(paddr)
	ld	a,(pval)
	ld	e,a
	ld	b,F_POKE
	rst	08h
	ld	a,(pbank)
	ld	hl,(paddr)
	call	rdb
	ld	b,a
	ld	a,(pval)
	cp	b
	call	nz,pperr
	ld	a,(pval)	; write the complement independently, then PEEK
	cpl
	ld	(pval),a
	ld	c,a
	ld	a,(pbank)
	ld	hl,(paddr)
	call	wrb
	ld	a,(pbank)
	ld	d,a
	ld	hl,(paddr)
	ld	b,F_PEEK
	rst	08h
	ld	a,(pval)
	cp	e
	call	nz,pperr

	ld	hl,(cnt)
	dec	hl
	ld	(cnt),hl
	ld	a,h
	or	l
	jp	nz,pp1
	ld	hl,(errs)
	ld	a,h
	or	l
	jr	nz,ppbad
	call	print
	db	'OK',13,10,0
	ret
ppbad:	call	print
	db	13,10,'   ',0
	ld	hl,(errs)
	call	pdec16
	call	print
	db	' failures',13,10,0
	ld	hl,(failcnt)
	inc	hl
	ld	(failcnt),hl
	ret

pperr:	ld	hl,(errs)
	inc	hl
	ld	(errs),hl
	dec	hl
	ld	a,h
	or	l
	ret	nz
	call	print
	db	'FAIL at ',0
	ld	a,(pbank)
	call	phex8
	ld	a,':'
	call	putc
	ld	hl,(paddr)
	call	phex16
	ret

; xorshift16 (John Metcalf), HL := next
rnd:	ld	hl,(rseed)
	ld	a,h
	rra
	ld	a,l
	rra
	xor	h
	ld	h,a
	ld	a,l
	rra
	ld	a,h
	rra
	xor	l
	ld	l,a
	xor	h
	ld	h,a
	ld	(rseed),hl
	ret

; ----------------------------------------------------------------------------
; 3. timing
bench:	call	print
	db	'   16 x 32K copies (user -> app0): ',0
	call	tstart
	ld	a,16
	ld	(cnt),a
bc1:	ld	a,(banks+0)
	ld	e,a
	ld	a,(banks+1)
	ld	d,a
	ld	hl,8000h
	ld	b,F_SETCPY
	rst	08h
	ld	hl,0
	ld	de,0
	ld	b,F_BNKCPY
	rst	08h
	ld	hl,cnt
	dec	(hl)
	jr	nz,bc1
	call	tstop
	ld	hl,(num)	; pdec32 destroys num: keep a copy
	ld	(t0),hl
	ld	hl,(num+2)
	ld	(t0+2),hl
	call	pdec32
	call	print
	db	' us, ',0
	ld	hl,(t0)
	ld	(num),hl
	ld	hl,(t0+2)
	ld	(num+2),hl
	ld	b,9		; / 512 KB
	call	shr32
	call	pdec32
	call	print
	db	' us/KB',13,10,0

	call	print
	db	'   4096 PEEKs (app0): ',0
	call	tstart
	ld	hl,4096
	ld	(cnt),hl
bp1:	ld	a,(banks+1)
	ld	d,a
	ld	hl,1000h
	ld	b,F_PEEK
	rst	08h
	ld	hl,(cnt)
	dec	hl
	ld	(cnt),hl
	ld	a,h
	or	l
	jr	nz,bp1
	call	tstop
	call	pdec32
	call	print
	db	' us',13,10,0
	ret

; latch the us counter into t0
tstart:	out	(TUS),a
	ld	hl,t0
	jr	tread
; latch it again; num := now - t0
tstop:	out	(TUS),a
	ld	hl,num
	call	tread
	ld	hl,num		; num := num - t0
	ld	de,t0
	ld	b,4
	or	a
ts1:	ld	a,(de)
	ld	c,a
	ld	a,(hl)
	sbc	a,c
	ld	(hl),a
	inc	hl
	inc	de
	djnz	ts1
	ret

; (HL..HL+3) := latched channel bytes 0..3
tread:	ld	c,TUS
	ld	b,4
tr1:	in	a,(c)
	ld	(hl),a
	inc	hl
	inc	c
	djnz	tr1
	ret

; num >>= B
shr32:	ld	hl,num+3
	srl	(hl)
	dec	hl
	rr	(hl)
	dec	hl
	rr	(hl)
	dec	hl
	rr	(hl)
	djnz	shr32
	ret

; ----------------------------------------------------------------------------
; console output (BDOS)

putc:	push	af
	push	bc
	push	de
	push	hl
	push	ix
	push	iy
	ld	e,a
	ld	c,2
	call	BDOS
	pop	iy
	pop	ix
	pop	hl
	pop	de
	pop	bc
	pop	af
	ret

crlf:	ld	a,13
	call	putc
	ld	a,10
	jp	putc

; print the zero-terminated string that follows the CALL
print:	ex	(sp),hl
	push	af
pr1:	ld	a,(hl)
	inc	hl
	or	a
	jr	z,pr2
	call	putc
	jr	pr1
pr2:	pop	af
	ex	(sp),hl
	ret

phex16:	ld	a,h
	call	phex8
	ld	a,l
phex8:	push	af
	rrca
	rrca
	rrca
	rrca
	call	phex4
	pop	af
phex4:	and	0Fh
	add	a,90h
	daa
	adc	a,40h
	daa
	jp	putc

pdec8:	ld	l,a
	ld	h,0
pdec16:	ld	(num),hl
	ld	hl,0
	ld	(num+2),hl
; print num (32-bit, little-endian) in decimal; num is destroyed
pdec32:	ld	c,0
pd1:	push	bc
	call	div10
	pop	bc
	push	af
	inc	c
	ld	hl,num
	ld	a,(hl)
	inc	hl
	or	(hl)
	inc	hl
	or	(hl)
	inc	hl
	or	(hl)
	jr	nz,pd1
pd2:	pop	af
	add	a,'0'
	call	putc
	dec	c
	jr	nz,pd2
	ret

; num := num / 10, A := remainder
div10:	ld	b,32
	xor	a
d10a:	ld	hl,num
	sla	(hl)
	inc	hl
	rl	(hl)
	inc	hl
	rl	(hl)
	inc	hl
	rl	(hl)
	rla
	cp	10
	jr	c,d10b
	sub	10
	ld	hl,num
	inc	(hl)
d10b:	djnz	d10a
	ret

; ----------------------------------------------------------------------------
oldsp:	dw	0
banks:	db	0,0,0,0
f1lo:	db	0
f1hi:	db	0
caseno:	db	0
cptr:	dw	0
cfill:	db	0
viaprx:	db	0
rhl:	dw	0
rde:	dw	0
rbc:	dw	0
seed:	db	0
sbank:	db	0
dbank:	db	0
saddr:	dw	0
daddr:	dw	0
clen:	dw	0
errs:	dw	0
failcnt: dw	0
cnt:	dw	0
pbank:	db	0
paddr:	dw	0
pval:	db	0
rseed:	dw	0ACE1h
t0:	db	0,0,0,0
num:	db	0,0,0,0
progend:

	end	start
