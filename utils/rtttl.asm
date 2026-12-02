; ============================================================================
; rtttl.asm  -  RTTTL (Nokia ringtone) player for the MrZ80, standalone
; ----------------------------------------------------------------------------
;     RTTTL [d] [ch] [/vol] [/H] source
;
; Plays a ringtone on one channel of one of the two YM2149s.  source is a file
; (type .RTX unless given; its first line is the tune) or the RTTTL text itself:
;
;     RTTTL Nokia:d=4,o=5,b=225:8e6,8d6,f#,g#,8c#6,8b,d,e,8b,8a,c#,e,2a
;     RTTTL 2 C /10 MARIO
;     RTTTL /H 1 B SCALE        (HBIOS only: its sound API and 50 Hz timer)
;
; With /H the player never touches a port: it times from the HBIOS tick counter
; (SYSGET TIMER) and sounds notes through the HBIOS sound API, so it runs on any
; RomWBW system with an AY sound driver; d then means the HBIOS sound unit.
;
; A file of up to three lines, or text with the tunes separated by |, plays as
; that many voices on channels ch, ch+1, ch+2 (RTTTL FRERE plays a round on A, B, C).
;
; The player is the module rtttl.inc, shared with "MZINFO PSG PLAY".
; BUILD: make -C utils      (um80/ul80, origin 100h) -> utils/rtttl.com
; ============================================================================

	.z80

BDOS	equ	0005h
TAIL	equ	0080h

start:	ld	(oldsp),sp
	ld	sp,stack
	call	mz_hbios
	jr	c,exit
	call	print
	db	'RTTTL 1.0 - ringtone player for the MrZ80 PSGs',13,10,0
	ld	hl,TAIL		; the command tail, upper case, in cmdbuf
	ld	b,(hl)
	inc	hl
	ld	de,cmdbuf
	ld	a,b
	or	a
	jr	z,st2
st1:	ld	a,(hl)
	call	upper
	ld	(de),a
	inc	hl
	inc	de
	djnz	st1
st2:	xor	a
	ld	(de),a
	ld	hl,cmdbuf
	ld	(argp),hl
	call	rt_run
exit:	ld	sp,(oldsp)
	ret

rt_prefix:
	call	print
	db	'RTTTL',0
	ret

	include	mzlib.inc
	include	rtttl.inc

oldsp:	dw	0
cmdbuf:	ds	130
	ds	64
stack:	ds	2
	end	start
