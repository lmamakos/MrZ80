; ============================================================================
; mzlib.inc  -  shared routines for the MrZ80 CP/M utilities (mzinfo, rtttl)
; ----------------------------------------------------------------------------
; Console output through BDOS, number printing, 32-bit division, interrupt
; save/restore, and the command-line helpers that read (argp).  Include it
; once, in a program that has defined BDOS (0005h).  Register use is noted at
; each routine; none of them needs more than 8 bytes of stack beyond a CALL.
;
; Data: num (32-bit work area), ifsave, argp.
; ============================================================================

PLT_MRZ80 equ	29
F_SYSVER equ	0F1h

; Check for RomWBW HBIOS on a MrZ80 before any port is touched.  Prints a
; message and returns CF if not.  Sets verde (version word) and platid.
mz_check:
	call	mz_hbios
	ret	c
	ld	a,(platid)
	cp	PLT_MRZ80
	jr	nz,mzc_nm
	or	a
	ret

; Only the HBIOS part of the check: any RomWBW platform.  CF if no HBIOS.
mz_hbios:
	ld	hl,(0FFFCh)	; HBIOS signature 'W', ~'W' at the HB ident
	ld	a,(hl)
	cp	'W'
	jr	nz,mzc_no
	inc	hl
	ld	a,(hl)
	cp	0A8h
	jr	nz,mzc_no
	ld	bc,F_SYSVER*256+0
	rst	08h
	ld	(verde),de
	ld	a,l
	ld	(platid),a
	or	a
	ret
mzc_no:	call	print
	db	'RomWBW HBIOS not found',13,10,0
	scf
	ret
mzc_nm:	call	print
	db	'this is not a MrZ80 (HBIOS platform ',0
	ld	a,(platid)
	call	pdec8
	call	print
	db	', MrZ80 is 29)',13,10,0
	scf
	ret

toklen:	push	hl
	ld	b,0
tl1:	ld	a,(hl)
	or	a
	jr	z,tl2
	cp	' '
	jr	z,tl2
	inc	b
	inc	hl
	jr	tl1
tl2:	pop	hl
	ret

; ---- argument helpers (text at (argp), upper case) -------------------------
; any argument left?  Z = none
a_more:	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	ret

; one-character token -> A (CF if missing or longer)
a_tok1:	ld	hl,(argp)
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,at_bad
	inc	hl
	ld	b,a
	ld	a,(hl)
	or	a
	jr	z,at_ok
	cp	' '
	jr	nz,at_bad
at_ok:	ld	(argp),hl
	ld	a,b
	or	a
	ret
at_bad:	scf
	ret

; device 1 or 2 -> A
a_dev:	call	a_tok1
	ret	c
	sub	'1'
	cp	2
	jr	nc,at_bad
	inc	a
	or	a
	ret

; channel A, B or C -> A = 0..2
a_ch:	call	a_tok1
	ret	c
	sub	'A'
	cp	3
	jr	nc,at_bad
	or	a
	ret

; decimal 0..65535 -> DE (CF if absent, malformed or too big)
a_num:	ld	hl,(argp)
	call	skipsp
	ld	de,0
	ld	c,0
an1:	ld	a,(hl)
	sub	'0'
	jr	c,an2
	cp	10
	jr	nc,an2
	ld	b,a
	push	hl
	ld	hl,6553
	or	a
	sbc	hl,de
	jr	c,an_ovf	; DE > 6553: times 10 would overflow
	ld	l,e
	ld	h,d
	add	hl,hl
	add	hl,hl
	add	hl,de
	add	hl,hl		; * 10
	ld	e,b
	ld	d,0
	add	hl,de
	jr	c,an_ovf
	ex	de,hl
	pop	hl
	inc	hl
	inc	c
	jr	an1
an_ovf:	pop	hl
	scf
	ret
an2:	ld	a,c
	or	a
	jr	z,an_no
	ld	a,(hl)		; the number must end the token
	or	a
	jr	z,an3
	cp	' '
	jr	nz,an_no
an3:	ld	(argp),hl
	or	a
	ret
an_no:	scf
	ret

skipsp:	ld	a,(hl)
	cp	' '
	ret	nz
	inc	hl
	jr	skipsp

upper:	cp	'a'
	ret	c
	cp	'z'+1
	ret	nc
	and	5Fh
	ret

; A -> two decimal digits
pdec2:	ld	b,'0'
p21:	cp	10
	jr	c,p22
	sub	10
	inc	b
	jr	p21
p22:	push	af
	ld	a,b
	call	putc
	pop	af
	add	a,'0'
	jp	putc

; num (32-bit) := num / DE, HL := remainder.  DE must be below 8000h.
divnum:	ld	hl,0
	ld	b,32
dv1:	push	hl
	ld	hl,num
	sla	(hl)
	inc	hl
	rl	(hl)
	inc	hl
	rl	(hl)
	inc	hl
	rl	(hl)
	pop	hl
	adc	hl,hl
	push	hl
	or	a
	sbc	hl,de
	jr	c,dv2
	inc	sp
	inc	sp
	ld	a,(num)
	or	1
	ld	(num),a
	djnz	dv1
	ret
dv2:	pop	hl
	djnz	dv1
	ret

; interrupts off, remembering whether they were on
dis:	ld	a,i
	ld	a,0
	jp	po,dis1
	inc	a
dis1:	ld	(ifsave),a
	di
	ret

ens:	ld	a,(ifsave)
	or	a
	ret	z
	ei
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
verde:	dw	0
platid:	db	0
argp:	dw	0
ifsave:	db	0
num:	dw	0,0
