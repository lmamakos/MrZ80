; Copy memory, one block after another.
	.Z80
	aseg
	org	100h
	ld	sp,0FF00h
again:	ld	hl,100h
	ld	de,4000h
	ld	bc,200h
	ldir
	ld	a,d
	out	(0FFh),a
	push	de
	pop	ix
	jr	again
	end
