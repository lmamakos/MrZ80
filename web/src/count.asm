; Count in binary on the eight port lamps.
	.Z80
	aseg
	org	100h
	xor	a
	ld	hl,0
next:	out	(0FFh),a
	inc	hl
	inc	a
	ld	b,10
wait:	djnz	wait
	jr	next
	end
