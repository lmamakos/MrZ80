; A bit of everything: both register banks,
; index registers, stack, memory and a port.
	.Z80
	aseg
	org	100h
	ld	sp,0FF00h
	ld	ix,1234h
	ld	iy,8000h
	ld	a,1
	exx
	ld	hl,1
	ld	de,1
	ld	bc,0
	exx
loop:	out	(0FFh),a
	rlca
	push	af
	call	fib
	call	fill
	pop	af
	jr	loop
; Fibonacci numbers in the second bank
fib:	exx
	add	hl,de
	ex	de,hl
	inc	bc
	exx
	ret
; a walking pattern in memory
fill:	ld	hl,4000h
	ld	b,8
fill1:	ld	a,(hl)
	add	a,b
	ld	(hl),a
	inc	hl
	add	ix,sp
	inc	iy
	djnz	fill1
	ld	d,(hl)
	ld	e,a
	ret
	end
