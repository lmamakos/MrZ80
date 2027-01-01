; ============================================================================
; mzshow.asm  -  show a PNG picture on the MrZ80's bitmap graphics page (CP/M)
; ----------------------------------------------------------------------------
;   MZSHOW              the picture built into the program
;   MZSHOW [d:]name     the picture in the file NAME.PNG
; The picture stays until a key is pressed; then the terminal comes back.
;
; Which PNG files: 320x200 or 320x180 pixels, 8 bits per pixel with a palette
; (color type 3), not interlaced.  Everything else that such a file may use is
; accepted: any compression, any row filter, any number of IDAT chunks, and
; chunks this program does not know.  Each palette color is shown as the nearest
; of the 256 that the display has (RRRGGGBB).  Checksums are not verified.
;
; How it works.  Unpacked, a picture is one filter byte and 320 pixels for each
; row: 64,200 bytes, which fit in the 64 KB that hold the picture on the screen.
; So the file is unpacked to there, with the picture turned off, and needs no
; other memory for what the compressed data refers back to (up to 32 KB).
; Then, from the top down, each row is read back, its filter undone and its
; pixels translated to the display's colors and put in their place.
;
; The picture memory (physical 8000000h, pages 2000h to 2003h) is reached through
; MMU frame 2, 8000h-BFFFh.  The frame has its own page again during every BDOS
; call.  This program, its stack and its buffers stay below 8000h.
;
; BUILD: make -C utils      (um80/ul80, origin 100h) -> utils/mzshow.com
; mzpic.inc, the built-in picture, is made from a PNG file; see the Makefile.
; ============================================================================

	.z80

BDOS	equ	0005h
FCB	equ	005Ch

FRAME2	equ	0B2h		; MMU frame 2 page, bits 7:0; writing it clears
FRAME2H	equ	0B6h		;   bits 15:8, which are here
BMCTL	equ	0DCh		; bitmap: bit 7 = show, bit 0 = 320x180
BMROW	equ	0DEh		; bitmap: first row
PICPAGE	equ	20h		; high byte of the picture memory's page numbers

WIDTH	equ	320

; Work areas, at fixed addresses above the program
WORK	equ	6000h
PAL	equ	WORK		; display color of each palette entry, 256
; Three row buffers.  The pixels begin on a page boundary, and the filter byte
; is just before them.
ROWA	equ	WORK+200h
ROWB	equ	WORK+400h
ROWC	equ	WORK+600h
; Huffman tables: how many codes have 1, 2, ... 15 bits, then the symbols in the
; order of their codes; all words
LITTAB	equ	WORK+800h	; 30 + 2*288
DISTAB	equ	WORK+0A80h	; 30 + 2*32
LENS	equ	WORK+0B00h	; code lengths, 288 + 32
OFFS	equ	WORK+0C40h	; 16 words
SECTOR	equ	WORK+0C80h	; 128
STACK	equ	WORK+1000h

; ----------------------------------------------------------------------------
start:	ld	(oldsp),sp
	ld	sp,STACK
	call	mz_check
	jp	c,exit
	xor	a		; is there a bitmap page?  Without one, FFh
	out	(BMCTL),a
	in	a,(BMCTL)
	or	a
	jr	z,st1
	call	die
	db	'This core has no bitmap graphics page',0
st1:	ld	a,(BDOS+2)
	cp	0C0h
	jr	nc,st2
	call	die
	db	'BDOS is below C000h, where the frame buffer has to be',0
st2:	in	a,(FRAME2)	; the page that belongs in frame 2
	ld	(ownpg),a
	in	a,(FRAME2H)
	ld	(ownpg+1),a

	ld	a,(FCB+1)
	cp	' '
	call	nz,open		; no name: the built-in picture
	call	header
	call	inflate
	call	arrange

	call	unmap
	xor	a
	out	(BMROW),a
	ld	a,(size)
	or	80h
	out	(BMCTL),a
key:	ld	e,0FFh
	ld	c,6		; a key, without echo
	call	BDOS
	or	a
	jr	z,key
	xor	a
	out	(BMCTL),a
exit:	ld	sp,(oldsp)
	ret

; Print the text that follows the CALL and leave the program.  Callable from
; anywhere, with any stack.
bad:	call	die
	db	'The PNG file is damaged',0
die:	pop	hl
	ld	sp,STACK
	push	hl
	call	unmap
	pop	hl
die1:	ld	a,(hl)
	inc	hl
	or	a
	jr	z,die2
	call	putc
	jr	die1
die2:	call	crlf
	jr	exit

; ---- the file --------------------------------------------------------------
open:	ld	hl,FCB+1	; a wildcard, or a request for help
	ld	b,11
op1:	ld	a,(hl)
	cp	'?'
	jr	z,usage
	inc	hl
	djnz	op1
	ld	a,(FCB+9)
	cp	' '
	jr	nz,op2
	ld	hl,'NP'		; the default type
	ld	(FCB+9),hl
	ld	a,'G'
	ld	(FCB+11),a
op2:	xor	a
	ld	(FCB+12),a
	ld	(FCB+32),a
	ld	de,FCB
	ld	c,15
	call	BDOS
	inc	a
	jr	nz,op3
	call	die
	db	'File not found',0
op3:	ld	a,1
	ld	(isfile),a
	ld	hl,0		; nothing in the buffer yet
	ld	(srcn),hl
	ret

usage:	call	die
	db	'MZSHOW 1.1 - show an image until a key is pressed',13,10
	db	'Usage: MZSHOW [[d:]name[.PNG]]    without a name: the built-in image',13,10
	db	'The file: PNG, 320x200 or 320x180, 8-bit palette, not interlaced',0

; Next byte of the PNG file -> A.  Changes no other register.  Does not
; return at the end of the file.
rawget:	push	hl
	ld	hl,(srcn)
	ld	a,h
	or	l
	jr	z,rg2
rg1:	dec	hl
	ld	(srcn),hl
	ld	hl,(srcp)
	ld	a,(hl)
	inc	hl
	ld	(srcp),hl
	pop	hl
	ret
rg2:	ld	a,(isfile)
	or	a
	jr	z,rg3
	push	bc
	push	de
	push	ix
	push	iy
	call	unmap		; the page comes back when it is next needed
	ld	de,SECTOR
	ld	(srcp),de
	ld	c,26
	call	BDOS
	ld	de,FCB
	ld	c,20
	call	BDOS
	pop	iy
	pop	ix
	pop	de
	pop	bc
	ld	hl,128
	or	a
	jr	z,rg1
rg3:	call	die
	db	'The PNG file is incomplete',0

; ---- the parts of a PNG file -----------------------------------------------
; Everything up to the first IDAT chunk: checks the kind of picture and sets
; rows, limit, size and PAL.
header:	ld	hl,sig		; signature, and the beginning of IHDR
	ld	b,16
hd1:	call	rawget
	cp	(hl)
	jr	z,hd2
	call	die
	db	'Not a PNG file',0
hd2:	inc	hl
	djnz	hd1
	ld	hl,wid		; width, and the high bytes of the height
	ld	b,7
	call	expect
	call	rawget
	ld	(rows),a
	ld	hl,200*(WIDTH+1)
	cp	200
	jr	z,hd3
	cp	180
	jr	nz,wrong
	ld	a,1
	ld	(size),a
	ld	hl,180*(WIDTH+1)
hd3:	ld	(limit),hl
	ld	hl,kind		; 8 bits, palette, 0, 0, not interlaced
	ld	b,5
	call	expect
	ld	hl,PAL
	ld	de,PAL+1
	ld	bc,255
	ld	(hl),0
	ldir

hd4:	call	nxchunk
	ld	hl,(chtype)
	ld	a,l
	cp	'I'
	jr	z,hd6
	cp	'P'		; PLTE
	jr	nz,hd5
	ld	a,h
	cp	'L'
	call	z,palette
hd5:	call	skip		; what is left of the chunk
	jr	hd4
hd6:	ld	a,h		; IDAT or IEND
	cp	'D'
	jr	nz,hd7
	ld	a,(havepal)
	or	a
	ret	nz
hd7:	jp	bad

expect:	call	rawget
	cp	(hl)
	jr	nz,wrong
	inc	hl
	djnz	expect
	ret
wrong:	call	die
	db	'The image must be 320x200 or 320x180, 8-bit palette, not interlaced',0

sig:	db	89h,'PNG',13,10,1Ah,10, 0,0,0,13,'IHDR'
wid:	db	0,0,1,40h, 0,0,0
kind:	db	8,3,0,0,0

; Pass over the CRC of one chunk; read the length and type of the next
nxchunk:
	push	bc
	push	hl
	ld	b,4
nx1:	call	rawget
	djnz	nx1
	ld	hl,chlen+3	; most significant byte first
	ld	b,4
nx2:	call	rawget
	ld	(hl),a
	dec	hl
	djnz	nx2
	ld	hl,chtype
	ld	b,4
nx3:	call	rawget
	ld	(hl),a
	inc	hl
	djnz	nx3
	pop	hl
	pop	bc
	ret

; Next byte of the chunk -> A; Z if there is none.  Changes no other register.
chget:	push	hl
	ld	hl,(chlen)
	ld	a,h
	or	l
	jr	nz,cg1
	ld	hl,(chlen+2)
	ld	a,h
	or	l
	jr	z,cg2
	dec	hl
	ld	(chlen+2),hl
	ld	hl,0
cg1:	dec	hl
	ld	(chlen),hl
	call	rawget
	inc	h		; NZ: H is FFh only after the borrow
	jr	nz,cg2
	inc	h
cg2:	pop	hl
	ret

skip:	call	chget
	jr	nz,skip
	ret

; PLTE: red, green and blue of each color -> RRRGGGBB, each part rounded to
; the nearest level: value * 7 / 255, or * 3 for blue
palette:
	ld	a,1
	ld	(havepal),a
	ld	de,PAL
	ld	b,0		; no more than 256
pa1:	call	chget
	ret	z
	call	seventh
	rrca
	rrca
	rrca
	ld	c,a
	call	chget
	jp	z,bad
	call	seventh
	add	a,a
	add	a,a
	or	c
	ld	c,a
	call	chget
	jp	z,bad
	ld	l,a
	ld	h,0
	push	de
	ld	e,l
	ld	d,h
	add	hl,hl
	add	hl,de
	call	by255
	pop	de
	or	c
	ld	(de),a
	inc	de
	djnz	pa1
	ret

seventh:
	push	de
	ld	l,a
	ld	h,0
	ld	e,l
	ld	d,h
	add	hl,hl
	add	hl,hl
	add	hl,hl
	or	a
	sbc	hl,de
	call	by255
	pop	de
	ret

; HL / 255, to the nearest -> A.  With t = HL + 128 it is (t + t/256) / 256.
by255:	ld	de,128
	add	hl,de
	ld	a,l
	add	a,h
	ld	a,h
	adc	a,0
	ret

; ---- unpacking (RFC 1950, RFC 1951) ----------------------------------------
; Next byte of the compressed data, which may be spread over several IDAT
; chunks -> A.  Changes no other register.
zget:	call	chget
	ret	nz
	call	nxchunk
	push	hl
	ld	hl,(chtype)
	ld	a,l
	cp	'I'
	jr	nz,zg1
	ld	a,h
	cp	'D'
	jr	nz,zg1
	pop	hl
	jr	zget
zg1:	jp	bad

; During the unpacking C holds the bits that have been read and not used, with
; a 1 above them; 1 = none.

; Next bit -> CF.  Changes A.
getbit:	srl	c
	ret	nz
	call	zget
	scf
	rra
	ld	c,a
	ret

; Next B bits (0-13) -> DE, the first one lowest.  Changes A, B.
bits:	ld	de,0
	ld	a,b
	or	a
	ret	z
	push	hl
	ld	hl,1
bi1:	call	getbit
	jr	nc,bi2
	ld	a,e
	or	l
	ld	e,a
	ld	a,d
	or	h
	ld	d,a
bi2:	add	hl,hl
	djnz	bi1
	pop	hl
	ret

; Next symbol, by the table at IX -> DE.  Changes A, B, HL, IX, IY.
; HL = the bits so far, less the first code of that length.
symbol:	push	ix
	pop	iy
	ld	de,30
	add	iy,de		; the symbols of this length and up
	ld	hl,0
	ld	b,15
sy1:	call	getbit
	adc	hl,hl
	ld	e,(ix+0)	; how many codes have this length
	ld	d,(ix+1)
	inc	ix
	inc	ix
	sbc	hl,de		; CF is 0 from ADC: HL is small
	jr	c,sy2
	add	iy,de
	add	iy,de
	djnz	sy1
	jp	bad
sy2:	add	hl,de
	add	hl,hl
	ex	de,hl
	add	iy,de
	ld	e,(iy+0)
	ld	d,(iy+1)
	ret

; Make the table at DE from the BC code lengths at HL (0 = not used)
mktable:
	ld	(mklens),hl
	ld	(mkn),bc
	ld	(mktab),de
	ld	l,e
	ld	h,d
	inc	de
	ld	(hl),0
	ld	bc,29
	ldir
	ld	hl,(mklens)	; count the codes of each length
	ld	bc,(mkn)
mk1:	ld	a,(hl)
	inc	hl
	or	a
	jr	z,mk2
	push	hl
	call	mkslot
	inc	(hl)
	jr	nz,mk1a
	inc	hl
	inc	(hl)
mk1a:	pop	hl
mk2:	dec	bc
	ld	a,b
	or	c
	jr	nz,mk1
	ld	hl,(mktab)	; where the symbols of each length begin
	push	hl
	ld	de,30
	add	hl,de
	ex	de,hl		; DE = that place
	pop	hl		; HL = the counts
	ld	ix,OFFS
	ld	b,15
mk3:	ld	(ix+2),e
	ld	(ix+3),d
	inc	ix
	inc	ix
	push	bc
	ld	c,(hl)
	inc	hl
	ld	b,(hl)
	inc	hl
	ex	de,hl
	add	hl,bc
	add	hl,bc
	ex	de,hl
	pop	bc
	djnz	mk3
	ld	hl,(mklens)	; put each symbol in its place
	ld	de,0
mk4:	ld	a,(hl)
	inc	hl
	or	a
	jr	z,mk5
	push	hl
	add	a,a
	add	a,low OFFS
	ld	l,a
	ld	h,high OFFS
	ld	c,(hl)
	inc	hl
	ld	b,(hl)
	ld	a,e
	ld	(bc),a
	inc	bc
	ld	a,d
	ld	(bc),a
	inc	bc
	ld	(hl),b
	dec	hl
	ld	(hl),c
	pop	hl
mk5:	inc	de
	push	hl
	ld	hl,(mkn)
	or	a
	sbc	hl,de
	pop	hl
	jr	nz,mk4
	ret

; Length A (1-15) -> HL = its count in the new table.  Changes A, DE.
mkslot:	dec	a
	add	a,a
	ld	e,a
	ld	d,0
	ld	hl,(mktab)
	add	hl,de
	ret

inflate:
	call	zget		; compression method 8; the window may have any size
	and	0Fh
	cp	8
	jp	nz,bad
	call	zget
	and	20h		; a preset dictionary
	jp	nz,bad
	ld	c,1
block:	call	getbit		; the last block?
	sbc	a,a
	ld	(last),a
	ld	b,2
	call	bits
	ld	a,e
	or	a
	jr	z,stored
	dec	a
	jr	z,fixed
	dec	a
	jp	nz,bad
	call	dynamic
	jr	codes
bldone:	ld	a,(last)
	or	a
	jr	z,block
	ld	hl,(outpos)
	ld	de,(limit)
	or	a
	sbc	hl,de
	ret	z
	jp	bad		; too little

; Uncompressed: a length, its complement, and the bytes
stored:	call	zget
	ld	e,a
	call	zget
	ld	d,a
	call	zget
	xor	e
	inc	a
	jp	nz,bad
	call	zget
	xor	d
	inc	a
	jp	nz,bad
	ld	c,1		; the rest of the last byte is not used
so1:	ld	a,d
	or	e
	jr	z,bldone
	dec	de
	push	de
	call	zget
	ld	e,a
	call	outb
	pop	de
	jr	so1

fixed:	push	bc
	ld	hl,LENS		; 144 times 8, 112 times 9, 24 times 7, 8 times 8
	ld	bc,144*256+8
	call	fill
	ld	bc,112*256+9
	call	fill
	ld	bc,24*256+7
	call	fill
	ld	bc,8*256+8
	call	fill
	ld	bc,32*256+5	; distances
	call	fill
	ld	hl,288
	ld	(nlit),hl
	ld	hl,32
	ld	(ndist),hl
	pop	bc
	call	tables

; Literals and copies, up to the end of the block
codes:	ld	ix,LITTAB
	call	symbol
	ld	a,d
	or	a
	jr	nz,co1
	call	outb
	jr	codes
co1:	ld	a,e		; 256 + E
	or	a
	jr	z,bldone
	dec	a
	cp	29
	jp	nc,bad
	ld	hl,lenbase
	call	value
	ld	(mlen),de
	ld	ix,DISTAB
	call	symbol
	ld	a,e
	cp	30
	jp	nc,bad
	ld	hl,dstbase
	call	value		; DE = distance
	call	copy
	jr	codes

; Entry A of the table at HL (a word to start from, number of extra bits), plus
; the extra bits -> DE.  Changes A, B, HL.
value:	ld	e,a
	ld	d,0
	add	hl,de
	add	hl,de
	add	hl,de
	ld	e,(hl)
	inc	hl
	ld	d,(hl)
	inc	hl
	ld	b,(hl)
	push	de
	call	bits
	pop	hl
	add	hl,de
	ex	de,hl
	ret

fill:	ld	(hl),c
	inc	hl
	djnz	fill
	ret

; Both tables, from the lengths at LENS.  Keeps C.
tables:	push	bc
	ld	hl,LENS
	ld	bc,(nlit)
	ld	de,LITTAB
	call	mktable
	ld	hl,LENS
	ld	bc,(nlit)
	add	hl,bc
	ld	bc,(ndist)
	ld	de,DISTAB
	call	mktable
	pop	bc
	ret

; The block brings its own codes.  Their lengths are themselves coded.
dynamic:
	ld	b,5
	call	bits
	ld	hl,257
	add	hl,de
	ld	(nlit),hl
	ld	b,5
	call	bits
	inc	de
	ld	(ndist),de
	add	hl,de
	ld	(nleft),hl
	ld	de,320+1
	or	a
	sbc	hl,de
	jp	nc,bad		; only 288 + 32 exist
	push	bc
	ld	hl,LENS
	ld	bc,19*256
	call	fill
	pop	bc
	ld	b,4
	call	bits
	ld	a,e
	add	a,4
	ld	b,a
	ld	hl,order
dy1:	push	bc
	ld	b,3
	call	bits
	ld	a,e
	ld	e,(hl)
	inc	hl
	push	hl
	ld	d,0
	ld	hl,LENS
	add	hl,de
	ld	(hl),a
	pop	hl
	ld	a,c		; C has moved on, B is the count
	pop	bc
	ld	c,a
	djnz	dy1
	push	bc
	ld	hl,LENS
	ld	bc,19
	ld	de,LITTAB
	call	mktable
	pop	bc

	ld	hl,LENS
	ld	(lenp),hl
dy2:	ld	ix,LITTAB
	call	symbol
	ld	a,e
	cp	16
	jr	nc,dy3
	ld	b,1		; a length
	jr	dy6
dy3:	ld	hl,(lenp)
	jr	nz,dy4
	ld	de,LENS		; 16: the previous length, 3-6 times
	or	a
	sbc	hl,de
	jp	z,bad
	add	hl,de
	dec	hl
	ld	a,(hl)
	ld	b,2
	ld	h,3
	jr	dy5
dy4:	ld	b,3		; 17: 0, 3-10 times
	ld	h,3
	cp	17
	ld	a,0
	jr	z,dy5
	ld	b,7		; 18: 0, 11-138 times
	ld	h,11
dy5:	push	af
	call	bits
	ld	a,e
	add	a,h
	ld	b,a
	pop	af
dy6:	ld	hl,(nleft)	; A, B times
	ld	e,b
	ld	d,0
	or	a
	sbc	hl,de
	jp	c,bad
	ld	(nleft),hl
	ex	de,hl
	ld	hl,(lenp)
dy7:	ld	(hl),a
	inc	hl
	djnz	dy7
	ld	(lenp),hl
	ld	a,d
	or	e
	jr	nz,dy2
	jr	tables

order:	db	16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15

ent	macro	base,extra
	dw	base
	db	extra
	endm

lenbase:
	ent	3,0
	ent	4,0
	ent	5,0
	ent	6,0
	ent	7,0
	ent	8,0
	ent	9,0
	ent	10,0
	ent	11,1
	ent	13,1
	ent	15,1
	ent	17,1
	ent	19,2
	ent	23,2
	ent	27,2
	ent	31,2
	ent	35,3
	ent	43,3
	ent	51,3
	ent	59,3
	ent	67,4
	ent	83,4
	ent	99,4
	ent	115,4
	ent	131,5
	ent	163,5
	ent	195,5
	ent	227,5
	ent	258,0
dstbase:
	ent	1,0
	ent	2,0
	ent	3,0
	ent	4,0
	ent	5,1
	ent	7,1
	ent	9,2
	ent	13,2
	ent	17,3
	ent	25,3
	ent	33,4
	ent	49,4
	ent	65,5
	ent	97,5
	ent	129,6
	ent	193,6
	ent	257,7
	ent	385,7
	ent	513,8
	ent	769,8
	ent	1025,9
	ent	1537,9
	ent	2049,10
	ent	3073,10
	ent	4097,11
	ent	6145,11
	ent	8193,12
	ent	12289,12
	ent	16385,13
	ent	24577,13

; ---- the picture memory ----------------------------------------------------
; Address HL in the picture memory (0-FFFFh) -> HL, where it is now in frame 2.
; Changes A.
map:	ld	a,h
	and	0C0h
	push	hl
	ld	hl,curpg
	cp	(hl)
	jr	z,mp1
	ld	(hl),a
	rlca
	rlca
	out	(FRAME2),a	; low byte first: it clears the high one
	ld	a,PICPAGE
	out	(FRAME2H),a
mp1:	pop	hl
	res	6,h
	set	7,h
	ret

; Give frame 2 its own page back.  Changes A.
unmap:	ld	a,(curpg)
	inc	a
	ret	z
	ld	a,0FFh		; no page has this number
	ld	(curpg),a
	ld	a,(ownpg)
	out	(FRAME2),a
	ld	a,(ownpg+1)
	out	(FRAME2H),a
	ret

; Unpacked byte E.  Changes A, DE, HL.
outb:	ld	a,e
	ld	hl,(outpos)
	ld	de,(limit)
	or	a
	sbc	hl,de
	jp	nc,bad		; too much
	add	hl,de
	ld	e,a
	push	hl
	call	map
	ld	(hl),e
	pop	hl
	inc	hl
	ld	(outpos),hl
	ret

; Unpacked: (mlen) bytes again, from DE bytes back.  Keeps C.
copy:	push	bc
	ld	hl,(outpos)
	or	a
	sbc	hl,de
	jp	c,bad
	ld	(from),hl
	ld	hl,(outpos)
	ld	bc,(mlen)
	add	hl,bc		; at most 64,458
	ld	(newpos),hl
	ex	de,hl
	ld	hl,(limit)
	or	a
	sbc	hl,de
	jp	c,bad
	dec	de		; the last byte's address
	ld	hl,(from)
	ld	a,h
	xor	d
	and	0C0h
	jr	nz,cp1
	ld	de,(outpos)	; all of it is in one page
	call	map
	res	6,d
	set	7,d
	ldir
	jr	cp3
cp1:	ld	hl,(from)	; byte by byte: BC = count
	push	hl
	call	map
	ld	e,(hl)
	pop	hl
	inc	hl
	ld	(from),hl
	ld	hl,(outpos)
	push	hl
	call	map
	ld	(hl),e
	pop	hl
	inc	hl
	ld	(outpos),hl
	dec	bc
	ld	a,b
	or	c
	jr	nz,cp1
cp3:	ld	hl,(newpos)
	ld	(outpos),hl
	pop	bc
	ret

; ---- from unpacked data to the picture -------------------------------------
; Row r is read from 321 * r and written to 320 * r + 64 * (r / 51), which can
; reach into row r + 1.  So each row is read before the one above it is written.
arrange:
	ld	hl,ROWA		; the row above the first: all 0
	ld	(prev),hl
	ld	de,ROWA+1
	ld	bc,WIDTH-1
	ld	(hl),0
	ldir
	ld	hl,ROWB
	ld	(cur),hl
	ld	hl,ROWC
	ld	(next),hl
	ld	hl,0
	ld	(from),hl
	ld	(to),hl
	ld	a,51
	ld	(inpage),a
	ld	hl,(cur)
	call	readrow
	ld	a,(rows)
ar1:	dec	a
	ld	(rows),a
	ld	hl,(next)
	call	nz,readrow
	call	unfilter

	ld	hl,(to)		; translate the pixels and write them
	push	hl
	call	map
	ex	de,hl
	ld	bc,(cur)
	ld	h,high PAL
ar2:	ld	a,(bc)
	ld	l,a
	ld	a,(hl)
	ld	(de),a
	inc	de
	inc	c
	jr	nz,ar2
	inc	b
ar3:	ld	a,(bc)
	ld	l,a
	ld	a,(hl)
	ld	(de),a
	inc	de
	inc	c
	ld	a,c
	cp	WIDTH-256
	jr	nz,ar3
	pop	hl
	ld	de,WIDTH
	add	hl,de
	ld	a,(inpage)
	dec	a
	jr	nz,ar4
	ld	de,64		; 51 rows in each 16 KB
	add	hl,de
	ld	a,51
ar4:	ld	(inpage),a
	ld	(to),hl

	ld	hl,(prev)
	ld	de,(cur)
	ld	(prev),de
	ld	de,(next)
	ld	(cur),de
	ld	(next),hl
	ld	a,(rows)
	or	a
	jr	nz,ar1
	ret

; Read one row from (from) to HL-1 and up, and advance (from)
readrow:
	dec	hl
	ex	de,hl
	ld	bc,WIDTH+1
	ld	hl,(from)
	push	hl
	add	hl,bc
	ld	(from),hl
	pop	hl
	ld	a,h		; does it go past the end of the page?
	or	0C0h
	ld	h,a
	push	hl
	add	hl,bc		; CF: yes, with HL bytes after it
	jr	nc,rr1
	ld	a,h
	or	l
	jr	z,rr1
	ld	(rest),hl
	ld	h,b
	ld	l,c
	ld	bc,(rest)
	or	a
	sbc	hl,bc
	ld	b,h
	ld	c,l
	pop	hl
	call	rrpart
	ld	hl,(from)	; the rest is at the beginning of the next page
	ld	bc,(rest)
	or	a
	sbc	hl,bc
	jr	rr2
rr1:	pop	hl
	ld	hl,(from)
	ld	bc,WIDTH+1
	or	a
	sbc	hl,bc
	jr	rr2
rrpart:	ld	hl,(from)
	push	bc
	ld	bc,WIDTH+1
	or	a
	sbc	hl,bc
	pop	bc
rr2:	call	map
	ldir
	ret

; Undo the filter of the row at (cur); the one above it is at (prev)
unfilter:
	ld	hl,(cur)
	dec	hl
	ld	a,(hl)
	inc	hl
	or	a
	ret	z
	ld	de,(prev)
	ex	de,hl		; DE = this row, HL = the one above
	ld	bc,(WIDTH-256)*256+2	; for DJNZ: 64 and then 256
	dec	a
	jr	z,sub1
	dec	a
	jr	z,up1
	dec	a
	jr	z,avg1
	dec	a
	jr	z,paeth
	jp	bad

sub1:	ex	de,hl		; 1: add the pixel to the left; A = 0 here
sub2:	add	a,(hl)
	ld	(hl),a
	inc	hl
	djnz	sub2
	dec	c
	jr	nz,sub2
	ret

up1:	ld	a,(de)		; 2: add the pixel above
	add	a,(hl)
	ld	(de),a
	inc	hl
	inc	de
	djnz	up1
	dec	c
	jr	nz,up1
	ret

avg1:	add	a,(hl)		; 3: add the mean of the two; A = 0, then left
	rra
	ex	de,hl
	add	a,(hl)
	ld	(hl),a
	ex	de,hl
	inc	hl
	inc	de
	djnz	avg1
	dec	c
	jr	nz,avg1
	ret

; 4: add whichever of left, above and above left is nearest to
; left + above - above left; in that order if equally near
paeth:	xor	a
	ld	(pleft),a
	ld	(pul),a
pt1:	push	bc
	ld	a,(pul)
	ld	c,a
	ld	a,(hl)
	ld	(pul),a		; above left of the next pixel
	ld	(pup),a
	push	hl
	push	de
	sub	c		; above - above left: the distance from left
	ld	l,a
	sbc	a,a
	ld	h,a
	ld	a,(pleft)
	sub	c		; left - above left: the distance from above
	ld	e,a
	sbc	a,a
	ld	d,a
	push	hl
	add	hl,de		; the sum: the distance from above left
	bit	7,h
	jr	z,pt2
	xor	a
	sub	l
	ld	l,a
	sbc	a,a
	sub	h
	ld	h,a
pt2:	ld	a,h
	or	a
	jr	z,pt3
	ld	l,255		; the others are never more than 255
pt3:	ld	b,l
	pop	hl
	ld	a,l
	bit	7,h
	jr	z,pt4
	neg
pt4:	ld	h,a
	ld	a,e
	bit	7,d
	jr	z,pt5
	neg
pt5:	ld	l,a		; H, L, B = distances from left, above, above left
	cp	h
	jr	c,pt6		; above is nearer than left
	ld	a,b
	cp	h
	ld	a,(pleft)
	jr	nc,pt8
	jr	pt7
pt6:	ld	a,b
	cp	l
	ld	a,(pup)
	jr	nc,pt8
pt7:	ld	a,c
pt8:	pop	de
	pop	hl
	ex	de,hl
	add	a,(hl)
	ld	(hl),a
	ex	de,hl
	ld	(pleft),a
	inc	hl
	inc	de
	pop	bc
	djnz	pt1
	dec	c
	jr	nz,pt1
	ret

	include	mzlib.inc

; ----------------------------------------------------------------------------
oldsp:	dw	0
ownpg:	dw	0		; the page that belongs in frame 2
curpg:	db	0FFh		; picture page in frame 2, times 64; FFh = none
size:	db	0		; 1 = 320x180
rows:	db	0
limit:	dw	0		; bytes in the unpacked picture
outpos:	dw	0		; how many there are so far
havepal: db	0
isfile:	db	0		; 0 = the built-in picture
srcp:	dw	builtin		; next byte of the PNG file
srcn:	dw	bltend-builtin	; how many are there
chlen:	dw	0,0		; what is left of the chunk, low word first
chtype:	db	0,0,0,0
last:	db	0
nlit:	dw	0
ndist:	dw	0
nleft:	dw	0
lenp:	dw	0
mklens:	dw	0
mkn:	dw	0
mktab:	dw	0
mlen:	dw	0
newpos:	dw	0
from:	dw	0
to:	dw	0
rest:	dw	0
inpage:	db	0
prev:	dw	0
cur:	dw	0
next:	dw	0
pleft:	db	0
pul:	db	0
pup:	db	0

builtin:
	include	mzpic.inc
bltend:
	end	start
