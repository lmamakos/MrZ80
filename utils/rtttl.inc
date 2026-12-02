; ============================================================================
; rtttl.inc  -  RTTTL (Nokia ringtone) player for the MrZ80's two YM2149s
; ----------------------------------------------------------------------------
; A module, included by mzinfo.asm ("PSG PLAY") and by the standalone rtttl.asm
; (RTTTL.COM).  It needs mzlib.inc (output, skipsp, divnum, argument helpers)
; and BDOS defined by the including program, and a routine rt_prefix that prints
; the command's name for the usage message.
;
; Entry:   rt_run     parse the arguments at (argp), load, play.  CF on error
;                     (the message has been printed).  Arguments:
;                         [d] [ch] [/vol] [/H] source
;                     d = chip 1 or 2 (default 1), ch = channel A, B or C
;                     (default A), /vol = 0..15 (default 12), source = a file
;                     name (default type .RTX; the first line is the tune) or
;                     the RTTTL text itself (it has two colons).
;                     /H = HBIOS only: time from the HBIOS tick counter (SYSGET
;                     TIMER) and sound through the HBIOS sound API; no port is
;                     touched, d is the HBIOS sound unit, any RomWBW will do.
;          rt_play    play the voices already split into rt_vtx / rt_nv (rt_split
;                     does that for the text in rt_buf; NUL-terminated, upper case)
;
; Voices: a file may hold up to three RTTTL lines (blank lines are skipped), and
;          inline text up to three tunes separated by '|'.  Voice n plays on
;          channel ch+n (so a three-voice tune must start on A), each with its own
;          defaults and tempo.  A scheduler keeps a 32-bit millisecond start time
;          per voice, always runs the voice whose next event (note start or the
;          silent last eighth) is soonest, and waits the difference on one shared
;          timeline.  A one-line file behaves exactly as before.
;
; RTTTL:   name:d=4,o=6,b=63:8e6,8d6,f#,g#,...
;     d = default duration (1,2,4,8,16,32), o = default octave (2-8),
;     b = beats per minute (4-999).  A note is [duration] letter [#] [.]
;     [octave] [.], the letter A-H or P (pause; H = B); notes are separated by commas.
;     Octave 4 is C4 = 262 Hz, A4 = 440 Hz.
;
; Pitch:   the PSG period of C4..B4 is held x64 in rt_ptab and shifted down for
;          higher octaves, so the rounding error stays under a cent or two.
; Timing:  a whole note lasts 240000 / b milliseconds.  Time is taken from the
;          free-running millisecond counter (ports C0h-C3h), not from the CPU
;          or the interrupt tick, on an absolute timeline (due time += delay),
;          so processing time never accumulates as drift.  Each note sounds for 7/8 of its time and is
;          then silent for the last 1/8, so repeated notes are separate.
; HBIOS:   in /H mode the same timeline is kept in ticks (usually 50 Hz): each
;          wait adds ms * freq / 1000 ticks to an absolute due time, carrying
;          the remainder, so rounding never accumulates.  Notes use SNDPRD,
;          SNDVOL and SNDPLAY; the mixer is left to the driver.
; Control: any key stops the tune.  The channel is silenced at the end.
; ============================================================================

RT_MSP	equ	0C0h		; benchmark channel 0 (ms)
RT_BUFSZ equ	5120		; longest tune (all voices) read from a file
; a voice's state: the first 9 bytes mirror rt_cv
V_ACT	equ	9		; more notes to come
V_GP	equ	10		; a gap (silence) event is pending
V_TN	equ	12		; 32-bit ms of the next note start
V_TG	equ	16		; 32-bit ms of the pending gap
V_CH	equ	8		; its channel
VS	equ	32

; ---- argument parsing ------------------------------------------------------
rt_run:	call	rt_args
	ret	c
	ld	a,(rt_hb)
	or	a
	jp	nz,rt_play
	ld	a,(platid)
	cp	PLT_MRZ80
	jp	z,rt_play
	call	print
	db	'this is not a MrZ80 (HBIOS platform ',0
	ld	a,(platid)
	call	pdec8
	call	print
	db	', MrZ80 is 29); use /H for the HBIOS sound API',13,10,0
	scf
	ret

rt_args:
	xor	a
	ld	(rt_hb),a
	ld	a,1
	ld	(rt_dev),a
	xor	a
	ld	(rt_ch),a
	ld	a,12
	ld	(rt_vol),a
ra1:	ld	hl,(argp)
	call	skipsp
	ld	(argp),hl
	ld	a,(hl)
	or	a
	jp	z,rt_usage
	cp	'/'
	jr	z,ra_vol
	ld	b,a
	inc	hl
	ld	a,(hl)
	cp	' '
	jr	nz,ra_src	; a longer token, or the last one: the source
	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,ra_src	; one character and nothing after it: the source
	ld	a,b
	cp	'1'
	jr	z,ra_d1
	cp	'2'
	jr	z,ra_d2
	sub	'A'
	cp	3
	jr	nc,ra_src
	ld	(rt_ch),a
	jr	ra_next
ra_d1:	ld	a,1
	jr	ra_dev
ra_d2:	ld	a,2
ra_dev:	ld	(rt_dev),a
ra_next: ld	(argp),hl
	jr	ra1
ra_vol:	inc	hl
	ld	a,(hl)
	cp	'H'
	jr	nz,rv1
	inc	hl
	ld	a,(hl)
	or	a
	jr	z,rv_h
	cp	' '
	jp	nz,rt_usage
rv_h:	ld	a,1
	ld	(rt_hb),a
	ld	(argp),hl
	jr	ra1
rv1:	ld	(argp),hl
	call	a_num
	jp	c,rt_usage
	ld	a,d
	or	a
	jp	nz,rt_usage
	ld	a,e
	cp	16
	jp	nc,rt_usage
	ld	(rt_vol),a
	jr	ra1

; the source: RTTTL text (two colons) or a file name
ra_src:	ld	hl,(argp)
	ld	b,0
rs1:	ld	a,(hl)
	or	a
	jr	z,rs2
	inc	hl
	cp	':'
	jr	nz,rs1
	inc	b
	jr	rs1
rs2:	ld	hl,(argp)
	ld	a,b
	cp	2
	jp	c,rt_load
	ld	de,rt_buf	; inline text: copy it
	ld	bc,RT_BUFSZ-1
rs3:	ld	a,(hl)
	ld	(de),a
	or	a
	jr	z,rs4
	inc	hl
	inc	de
	dec	bc
	ld	a,b
	or	c
	jr	nz,rs3
	xor	a
	ld	(de),a
rs4:	jp	rt_split

rt_usage:
	call	print
	db	'Usage: ',0
	call	rt_prefix
	call	print
	db	' [d] [ch] [/vol] [/H] source',13,10
	db	'  d = chip 1 or 2 (default 1), ch = channel A, B or C (default A)',13,10
	db	'  /vol = volume 0-15 (default 12)',13,10
	db	'  /H = use only HBIOS (its tick timer and sound API; d = sound unit)',13,10
	db	'  source = a file (type .RTX unless given; first line is the tune), or',13,10
	db	'           RTTTL text such as  Nokia:d=4,o=5,b=225:8e6,8d6,f#,g#',13,10
	db	'  Up to 3 voices (one per line of a file, or separated by | in text) play',13,10
	db	'  together on channels ch, ch+1, ch+2.',13,10
	db	'Any key stops the tune.',13,10,0
	scf
	ret

; ---- file loading ------------------------------------------------------------
; HL -> [d:]name[.ext]
rt_load:
	push	hl
	ld	hl,rt_fcb
	ld	(hl),0
	ld	de,rt_fcb+1
	ld	bc,35
	ldir
	pop	hl
	ld	de,rt_fcb
	inc	hl
	ld	a,(hl)
	dec	hl
	cp	':'
	jr	nz,rl1
	ld	a,(hl)
	sub	'A'-1
	ld	(de),a		; drive
	inc	hl
	inc	hl
rl1:	inc	de
	ld	b,8
	call	rl_field
	ld	a,(hl)
	cp	'.'
	jr	nz,rl_dx
	inc	hl
	ld	b,3
	call	rl_field
	jr	rl2
rl_dx:	ld	hl,rt_rtx	; no type given: .RTX
	ld	bc,3
	ldir
rl2:	ld	c,26		; set DMA
	ld	de,rt_dma
	call	BDOS
	ld	c,15		; open
	ld	de,rt_fcb
	call	BDOS
	inc	a
	jr	z,rl_nf
	ld	hl,rt_buf
	ld	(rt_wp),hl
	ld	a,RT_BUFSZ/128
	ld	(rt_recs),a
rl3:	ld	c,20		; read sequential
	ld	de,rt_fcb
	call	BDOS
	or	a
	jr	nz,rl6
	ld	hl,rt_dma
	ld	de,(rt_wp)
	ld	b,128
rl4:	ld	a,(hl)
	call	upper
	ld	(de),a
	inc	hl
	inc	de
	djnz	rl4
	ld	(rt_wp),de
	ld	hl,rt_recs
	dec	(hl)
	jr	nz,rl3
rl6:	ld	c,16		; close
	ld	de,rt_fcb
	call	BDOS
	ld	hl,(rt_wp)
	ld	(hl),0
	jp	rt_split
rl_nf:	call	print
	db	'File not found: ',0
	ld	hl,rt_fcb+1
	ld	b,8
	call	rl_pf
	ld	a,'.'
	call	putc
	ld	b,3
	call	rl_pf
	call	crlf
	scf
	ret
rl_em:	call	print
	db	'The file holds no tune.',13,10,0
	scf
	ret
; split rt_buf into voices: lines (or '|' parts), blanks skipped, at most 3;
; each is NUL-terminated and its address goes in rt_vtx.  CF on error.
rt_split:
	xor	a
	ld	(rt_nv),a
	ld	hl,rt_buf
sp1:	ld	a,(hl)
	or	a
	jr	z,sp9
	cp	1Ah
	jr	z,sp9
	cp	' '
	jr	z,sp2
	cp	0Dh
	jr	z,sp2
	cp	0Ah
	jr	z,sp2
	cp	9
	jr	z,sp2
	cp	'|'
	jr	nz,sp3
sp2:	inc	hl
	jr	sp1
sp3:	ld	a,(rt_nv)
	cp	3
	jr	nc,sp_many
	add	a,a
	ld	e,a
	ld	d,0
	push	hl
	ld	hl,rt_vtx
	add	hl,de
	pop	de
	ld	(hl),e
	inc	hl
	ld	(hl),d
	ld	hl,rt_nv
	inc	(hl)
	ex	de,hl
sp4:	ld	a,(hl)
	or	a
	jr	z,sp9
	cp	1Ah
	jr	z,sp5
	cp	0Dh
	jr	z,sp5
	cp	0Ah
	jr	z,sp5
	cp	'|'
	jr	z,sp5
	inc	hl
	jr	sp4
sp5:	ld	(hl),0
	inc	hl
	jr	sp1
sp9:	ld	a,(rt_nv)
	or	a
	jp	z,rl_em
	or	a
	ret
sp_many: call	print
	db	'At most three voices.',13,10,0
	scf
	ret

rl_pf:	ld	a,(hl)
	inc	hl
	call	putc
	djnz	rl_pf
	ret

; copy up to B characters of a name component into the FCB at DE (stops at
; '.', ' ' or the end), pad with spaces, skip any extra characters
rl_field:
rf1:	ld	a,(hl)
	or	a
	jr	z,rf3
	cp	' '
	jr	z,rf3
	cp	'.'
	jr	z,rf3
	ld	(de),a
	inc	hl
	inc	de
	djnz	rf1
rf2:	ld	a,(hl)
	or	a
	ret	z
	cp	' '
	ret	z
	cp	'.'
	ret	z
	inc	hl
	jr	rf2
rf3:	ld	a,' '
rf4:	ld	(de),a
	inc	de
	djnz	rf4
	ret

rt_rtx:	db	'RTX'

; ---- the player --------------------------------------------------------------
; HL = text; decimal number -> DE.  CF if no digits or above 65535.
rt_num:	ld	de,0
	ld	c,0
rn_1:	ld	a,(hl)
	sub	'0'
	jr	c,rn_2
	cp	10
	jr	nc,rn_2
	push	hl
	push	af
	ld	hl,6553
	or	a
	sbc	hl,de
	jr	c,rn_o1
	ld	h,d
	ld	l,e
	add	hl,hl
	add	hl,hl
	add	hl,de
	add	hl,hl		; * 10
	pop	af
	ld	e,a
	ld	d,0
	add	hl,de
	jr	c,rn_o2
	ex	de,hl
	pop	hl
	inc	hl
	inc	c
	jr	rn_1
rn_o1:	pop	af
rn_o2:	pop	hl
	scf
	ret
rn_2:	ld	a,c
	or	a
	jr	z,rn_no
	or	a
	ret
rn_no:	scf
	ret

; DE = a duration: CF unless 1, 2, 4, 8, 16 or 32
rt_chkd:
	ld	a,d
	or	a
	jr	nz,rc_bad
	ld	a,e
	or	a
	jr	z,rc_bad
	ld	b,a
	dec	b
	and	b
	jr	nz,rc_bad
	ld	a,e
	cp	33
	jr	nc,rc_bad
	or	a
	ret
rc_bad:	scf
	ret

; chip ports from rt_dev
rt_setdev:
	ld	a,(rt_dev)
	cp	1
	jr	nz,rd2
	ld	a,50h
	ld	(rt_sel),a
	ld	a,51h
	ld	(rt_dat),a
	ret
rd2:	ld	a,68h
	ld	(rt_sel),a
	ld	a,60h
	ld	(rt_dat),a
	ret

; E = register -> A
rt_rd:	ld	b,0
	ld	a,(rt_sel)
	ld	c,a
	ld	a,e
	out	(c),a
	ld	a,(rt_dat)
	ld	c,a
	in	a,(c)
	ret

; E = register, D = value
rt_wr:	ld	b,0
	ld	a,(rt_sel)
	ld	c,a
	ld	a,e
	out	(c),a
	ld	a,(rt_dat)
	ld	c,a
	ld	a,d
	out	(c),a
	ret

; A = 1 << channel
rt_bit:	ld	a,(rt_ch)
	ld	b,a
	ld	a,1
	inc	b
	jr	rb2
rb1:	add	a,a
rb2:	djnz	rb1
	ret

; channel volume register := A
rt_vset: push	af
	ld	a,(rt_hb)
	or	a
	jr	nz,vs_hb
	ld	a,(rt_ch)
	add	a,8
	ld	e,a
	pop	af
	ld	d,a
	jp	rt_wr
; HBIOS: volume 0-15 -> 0-255 (x17), then SNDPLAY writes it with the period
vs_hb:	pop	af
	ld	e,a
	add	a,a
	add	a,a
	add	a,a
	add	a,a
	add	a,e
	ld	l,a
	ld	a,(rt_unit)
	ld	c,a
	ld	b,51h		; SNDVOL
	rst	08h
	ld	a,(rt_unit)
	ld	c,a
	ld	a,(rt_ch)
	ld	d,a
	ld	b,54h		; SNDPLAY
	rst	08h
	ret

; period rt_per (HL) -> the channel
rt_setper:
	ld	a,(rt_hb)
	or	a
	jr	nz,sp_hb
	ld	a,(rt_ch)
	add	a,a
	ld	e,a
	ld	a,(rt_per)
	ld	d,a
	call	rt_wr
	ld	a,(rt_ch)
	add	a,a
	inc	a
	ld	e,a
	ld	a,(rt_per+1)
	ld	d,a
	jp	rt_wr
sp_hb:	ld	a,(rt_unit)
	ld	c,a
	ld	b,52h		; SNDPRD
	rst	08h
	ret

; R7: tone on, noise off for the channel
rt_mixon:
	ld	a,(rt_hb)
	or	a
	ret	nz		; the HBIOS driver owns the mixer
	ld	e,7
	call	rt_rd
	ld	d,a
	call	rt_bit
	ld	c,a		; tone bit
	add	a,a
	add	a,a
	add	a,a
	or	d		; noise bit set (off)
	ld	d,a
	ld	a,c
	cpl
	and	d		; tone bit clear (on)
	ld	d,a
	ld	e,7
	jp	rt_wr

; silence: volume 0.  The tone stays enabled in R7 (noise off): with both
; disabled the chip outputs a constant level, so HBIOS sound calls made later
; (which never touch the mixer) would only click.
rt_off:	xor	a
	call	rt_vset
	ld	a,(rt_hb)
	or	a
	ret	nz
	jp	rt_mixon

; HL = milliseconds to wait (below 65536).  CF if a key was pressed.
rt_wait:
	ld	a,(rt_hb)
	or	a
	jp	nz,rw_hb
	ex	de,hl		; the same absolute timeline as HBIOS mode:
	ld	hl,(rt_due)	; due += ms, wait until the counter reaches it
	add	hl,de
	ld	(rt_due),hl
rw1:	ld	c,6		; direct console input: any key?
	ld	e,0FFh
	call	BDOS
	or	a
	jr	nz,rw_key
	call	rt_now
	ld	de,(rt_due)
	or	a
	sbc	hl,de		; now - due: negative = not yet
	bit	7,h
	jr	nz,rw1
	or	a
	ret
rw_key:	scf
	ret

; HBIOS timing: wait HL ms on the absolute tick timeline.
rw_hb:	ex	de,hl		; DE = ms
	ld	hl,(rt_carry)
	ld	(num),hl
	ld	hl,0
	ld	(num+2),hl
	ld	a,(rt_freq)
	ld	b,a
rh1:	ld	hl,(num)	; num := carry + ms * freq
	add	hl,de
	ld	(num),hl
	jr	nc,rh2
	ld	hl,(num+2)
	inc	hl
	ld	(num+2),hl
rh2:	djnz	rh1
	ld	de,1000
	call	divnum		; ticks, remainder in HL
	ld	(rt_carry),hl
	ld	hl,(num)
	ld	de,(rt_due)
	add	hl,de
	ld	(rt_due),hl
rh3:	ld	c,6		; any key?
	ld	e,0FFh
	call	BDOS
	or	a
	jr	nz,rw_key
	call	rt_ticks
	ld	de,(rt_due)
	or	a
	sbc	hl,de		; now - due: negative = not yet
	bit	7,h
	jr	nz,rh3
	or	a
	ret

; HL = low 16 bits of the HBIOS tick counter, C = tick frequency
rt_ticks:
	ld	bc,0F8D0h	; SYSGET TIMER
	rst	08h
	ret

; HBIOS mode set-up: check the unit and channel, reset the sound unit, start the timeline
rt_hbinit:
	ld	a,(rt_dev)
	dec	a
	ld	(rt_unit),a
	ld	bc,0F850h	; SYSGET SNDCNT
	rst	08h
	or	a
	jr	nz,hi_nu
	ld	a,(rt_unit)
	cp	e
	jr	nc,hi_nu
	ld	c,a
	ld	b,55h		; SNDQUERY
	ld	e,1		; channel count
	rst	08h
	or	a
	jr	nz,hi_nc
	ld	a,(rt_ch)
	cp	b
	jr	nc,hi_nc
	ld	a,(rt_unit)	; SNDRESET: the driver re-enables the tones in its
	ld	c,a		; mixer (R7), which another program may have left off
	ld	b,50h
	rst	08h
	call	rt_ticks
	ld	a,c
	or	a
	jr	nz,hi1
	ld	a,50
hi1:	ld	(rt_freq),a
	ld	(rt_due),hl
	ld	hl,0
	ld	(rt_carry),hl
	or	a
	ret
hi_nu:	call	print
	db	'No such HBIOS sound unit.',13,10,0
	scf
	ret
hi_nc:	call	print
	db	'That HBIOS sound unit has no such channel.',13,10,0
	scf
	ret

; the device set-up for rt_play
rt_start:
	ld	a,(rt_hb)
	or	a
	jp	nz,rt_hbinit
	call	rt_setdev
	call	rt_now	; the timeline starts here
	ld	(rt_due),hl
	or	a
	ret

; HL = low 16 bits of the millisecond counter
rt_now:	ld	b,0
	ld	c,RT_MSP
	out	(c),a		; latch
	in	a,(c)
	ld	l,a
	inc	c
	in	a,(c)
	ld	h,a
	ret

; syntax error: HL is near the offending character
rt_bad:	ld	(rt_pos),hl
	call	rt_alloff
	call	print
	db	13,10,'RTTTL syntax error at character ',0
	ld	hl,(rt_pos)
	ld	de,(rt_txt)
	or	a
	sbc	hl,de
	inc	hl
	call	pdec16
	ld	a,(rt_nv)
	cp	2
	jr	c,bd1
	call	print
	db	' of voice ',0
	ld	a,(rt_vi)
	add	a,'1'
	call	putc
bd1:	call	crlf
	scf
	ret

; silence every voice's channel
rt_alloff:
	ld	a,(rt_nv)
	ld	b,a
	ld	a,(rt_ch0)
ao1:	ld	(rt_ch),a
	push	af
	push	bc
	call	rt_off
	pop	bc
	pop	af
	inc	a
	djnz	ao1
	ret

; HL = voice base + A
rt_vf:	ld	hl,(rt_vp)
	ld	e,a
	ld	d,0
	add	hl,de
	ret

; A = voice number -> HL = its state block
rt_vbase:
	ld	l,a
	ld	h,0
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	add	hl,hl
	ld	de,rt_voices
	add	hl,de
	ret

; HL = voice base -> HL = its next event time (the gap if one is pending)
rt_vevt: push	hl
	ld	de,V_GP
	add	hl,de
	ld	a,(hl)
	pop	hl
	ld	de,V_TN
	or	a
	jr	z,ve1
	ld	de,V_TG
ve1:	add	hl,de
	ret

; the 32-bit value at (HL) += DE
add32:	ld	a,(hl)
	add	a,e
	ld	(hl),a
	inc	hl
	ld	a,(hl)
	adc	a,d
	ld	(hl),a
	inc	hl
	ld	a,(hl)
	adc	a,0
	ld	(hl),a
	inc	hl
	ld	a,(hl)
	adc	a,0
	ld	(hl),a
	ret

; CF if the 32-bit value at (DE) < the one at (HL)
cmp32:	push	hl
	push	de
	ld	bc,3
	add	hl,bc
	ex	de,hl
	add	hl,bc
	ex	de,hl
	ld	b,4
c32l:	ld	a,(de)
	cp	(hl)
	jr	nz,c32d
	dec	hl
	dec	de
	djnz	c32l
c32d:	pop	de
	pop	hl
	ret

; Play the voices in rt_vtx: parse each header, then run the scheduler.
rt_play:
	ld	a,(rt_ch)
	ld	(rt_ch0),a
	ld	hl,rt_nv
	add	a,(hl)
	cp	4
	jr	c,pl0
	call	print
	db	'Not enough channels for that many voices.',13,10,0
	scf
	ret
pl0:	dec	a
	ld	(rt_ch),a	; the last channel, for the HBIOS range check
	call	rt_start
	ret	c
	xor	a
	ld	(rt_vi),a
pl1:	ld	a,(rt_ch0)
	ld	hl,rt_vi
	add	a,(hl)
	ld	(rt_ch),a
	ld	a,(rt_vi)
	add	a,a
	ld	e,a
	ld	d,0
	ld	hl,rt_vtx
	add	hl,de
	ld	e,(hl)
	inc	hl
	ld	d,(hl)
	ex	de,hl
	ld	(rt_txt),hl
	call	rt_vhdr
	ret	c
	ld	a,(rt_vi)
	call	rt_vbase
	push	hl
	ld	d,h
	ld	e,l
	inc	de
	ld	(hl),0
	ld	bc,VS-1
	ldir
	pop	de
	ld	hl,rt_cv
	ld	bc,9
	ldir
	ld	a,(rt_vi)
	call	rt_vbase
	ld	de,V_ACT
	add	hl,de
	ld	(hl),1
	ld	a,(rt_vi)
	inc	a
	ld	(rt_vi),a
	ld	hl,rt_nv
	cp	(hl)
	jr	c,pl1
	ld	hl,0
	ld	(rt_cur),hl
	ld	(rt_cur+2),hl
; ---- scheduler: always run the voice whose next event is soonest
sc_loop:
	ld	a,0FFh
	ld	(rt_best),a
	xor	a
	ld	(rt_vi),a
sc1:	ld	a,(rt_vi)
	call	rt_vbase
	push	hl
	ld	de,V_ACT
	add	hl,de
	ld	a,(hl)
	pop	hl
	or	a
	jr	z,sc3
	call	rt_vevt
	ex	de,hl		; DE = candidate time
	ld	a,(rt_best)
	cp	0FFh
	jr	z,sc2
	ld	hl,(rt_bptr)
	call	cmp32		; CF if the candidate is sooner
	jr	nc,sc3
sc2:	ld	(rt_bptr),de
	ld	a,(rt_vi)
	ld	(rt_best),a
sc3:	ld	a,(rt_vi)
	inc	a
	ld	(rt_vi),a
	ld	hl,rt_nv
	cp	(hl)
	jr	c,sc1
	ld	a,(rt_best)
	cp	0FFh
	jp	z,rn_done
	ld	(rt_vi),a
	ld	hl,(rt_bptr)	; wait for it: (event - now) ms, then now := event
	ld	e,(hl)
	inc	hl
	ld	d,(hl)
	ld	hl,(rt_cur)
	ex	de,hl
	or	a
	sbc	hl,de
	push	hl
	ld	hl,(rt_bptr)
	ld	de,rt_cur
	ld	bc,4
	ldir
	pop	hl
	call	rt_wait
	jp	c,rn_stop
	ld	a,(rt_best)
	call	rt_vbase
	ld	(rt_vp),hl
	ld	de,V_GP
	add	hl,de
	ld	a,(hl)
	or	a
	jr	z,sc_note
	ld	(hl),0		; a gap: silence this voice's channel
	ld	a,V_CH
	call	rt_vf
	ld	a,(hl)
	ld	(rt_ch),a
	xor	a
	call	rt_vset
	jp	sc_loop
sc_note:
	ld	hl,(rt_vp)	; a note: load the voice, parse, start, store
	ld	de,rt_cv
	ld	bc,9
	ldir
	call	rt_vnote
	ret	c
	ld	hl,rt_cv
	ld	de,(rt_vp)
	ld	bc,9
	ldir
	jp	sc_loop

; parse one voice header at (rt_txt): name, settings, banner, mixer
rt_vhdr:
	ld	a,(rt_vi)
	or	a
	jr	nz,vh0
	call	crlf
vh0:	call	print
	db	'Playing ',0
	ld	hl,(rt_txt)
rp1:	ld	a,(hl)		; the name, up to the first colon
	or	a
	jp	z,rt_bad
	inc	hl
	cp	':'
	jr	z,rp2
	call	putc
	jr	rp1
rp2:	ld	a,4
	ld	(rt_dd),a
	ld	a,6
	ld	(rt_do),a
	ld	de,63
	ld	(rt_bpm),de
rp3:	call	skipsp		; the settings d=, o=, b=
	ld	a,(hl)
	cp	':'
	jr	z,rp9
	or	a
	jp	z,rt_bad
	cp	','
	jr	nz,rp4
	inc	hl
	jr	rp3
rp4:	ld	(rt_k),a
	inc	hl
	call	skipsp
	ld	a,(hl)
	cp	'='
	jp	nz,rt_bad
	inc	hl
	call	skipsp
	call	rt_num
	jp	c,rt_bad
	ld	a,(rt_k)
	cp	'D'
	jr	nz,rp5
	call	rt_chkd
	jp	c,rt_bad
	ld	a,e
	ld	(rt_dd),a
	jr	rp3
rp5:	cp	'O'
	jr	nz,rp6
	ld	a,d
	or	a
	jp	nz,rt_bad
	ld	a,e
	cp	2
	jp	c,rt_bad
	cp	9
	jp	nc,rt_bad
	ld	(rt_do),a
	jr	rp3
rp6:	cp	'B'
	jp	nz,rt_bad
	ld	a,d
	cp	4		; 1024 and up is not a tempo
	jp	nc,rt_bad
	ld	a,e
	or	d
	jp	z,rt_bad
	ld	a,d
	or	a
	jr	nz,rp7
	ld	a,e
	cp	4
	jp	c,rt_bad	; a whole note would not fit in 16 bits of ms
rp7:	ld	(rt_bpm),de
	jr	rp3
rp9:	inc	hl
	ld	(rt_np),hl
	ld	hl,0A980h	; 240000 ms-beats / bpm = a whole note in ms
	ld	(num),hl
	ld	hl,3
	ld	(num+2),hl
	ld	de,(rt_bpm)
	call	divnum
	ld	hl,(num)
	ld	(rt_whole),hl
	ld	a,(rt_hb)
	or	a
	jr	nz,rp_h1
	call	print
	db	' (chip ',0
	jr	rp_h2
rp_h1:	call	print
	db	' (HBIOS sound unit ',0
rp_h2:
	ld	a,(rt_dev)
	add	a,'0'
	call	putc
	call	print
	db	' channel ',0
	ld	a,(rt_ch)
	add	a,'A'
	call	putc
	call	print
	db	', volume ',0
	ld	a,(rt_vol)
	call	pdec8
	call	print
	db	', ',0
	ld	hl,(rt_bpm)
	call	pdec16
	call	print
	db	' bpm',0
	ld	a,(rt_hb)
	or	a
	jr	z,rp_h3
	call	print
	db	', ',0
	ld	a,(rt_freq)
	call	pdec8
	call	print
	db	' Hz timer',0
rp_h3:	call	print
	db	'; any key stops)',13,10,0
	call	rt_mixon
	or	a
	ret

; parse the voice's next note at (rt_np) and start it
rt_vnote:
	ld	hl,(rt_np)
rn1:	call	skipsp
	ld	a,(hl)
	or	a
	jp	z,rn_end
	ld	a,(rt_dd)
	ld	(rt_dur),a
	ld	a,(hl)
	cp	'0'
	jr	c,rn2
	cp	'9'+1
	jr	nc,rn2
	call	rt_num
	jp	c,rt_bad
	call	rt_chkd
	jp	c,rt_bad
	ld	a,e
	ld	(rt_dur),a
rn2:	ld	a,(hl)
	inc	hl
	cp	'P'
	jr	nz,rn3
	ld	a,0FFh
	jr	rn4
rn3:	cp	'H'		; German H is B
	jr	nz,rn3a
	ld	a,'B'
rn3a:	sub	'A'
	cp	7
	jp	nc,rt_bad
	ld	e,a
	ld	d,0
	push	hl
	ld	hl,rt_lett
	add	hl,de
	ld	a,(hl)
	pop	hl
rn4:	ld	(rt_note),a
	xor	a
	ld	(rt_dot),a
	ld	a,(rt_do)
	ld	(rt_oct),a
	ld	a,(hl)
	cp	'#'
	jr	nz,rn5
	inc	hl
	ld	a,(rt_note)
	cp	0FFh
	jp	z,rt_bad
	inc	a
	cp	12
	jp	nc,rt_bad
	ld	(rt_note),a
rn5:	ld	a,(hl)
	cp	'.'
	jr	nz,rn6
	inc	hl
	ld	a,1
	ld	(rt_dot),a
rn6:	ld	a,(hl)
	cp	'2'
	jr	c,rn7
	cp	'9'
	jr	nc,rn7
	sub	'0'
	ld	(rt_oct),a
	inc	hl
rn7:	ld	a,(hl)
	cp	'.'
	jr	nz,rn8
	inc	hl
	ld	a,1
	ld	(rt_dot),a
rn8:	call	skipsp
	ld	a,(hl)
	or	a
	jr	z,rn9
	cp	','
	jp	nz,rt_bad
	inc	hl
rn9:	ld	(rt_np),hl
	jp	rt_note_play
rn_end:	ld	a,V_ACT
	call	rt_vf
	ld	(hl),0
	or	a
	ret
rn_done: call	rt_alloff
	call	print
	db	'Done.',13,10,0
	or	a
	ret
rn_stop: call	rt_alloff
	call	print
	db	'Stopped.',13,10,0
	or	a
	ret

; one note or pause: rt_note (0-11, FFh = pause), rt_oct, rt_dur, rt_dot.
; CF if a key was pressed.
rt_note_play:
	ld	hl,(rt_whole)
	ld	(num),hl
	ld	hl,0
	ld	(num+2),hl
	ld	a,(rt_dur)
	ld	e,a
	ld	d,0
	call	divnum
	ld	hl,(num)
	ld	a,(rt_dot)
	or	a
	jr	z,np1
	ld	d,h		; dotted: one and a half times
	ld	e,l
	srl	d
	rr	e
	add	hl,de
np1:	ld	(rt_ms),hl
	ld	a,(rt_note)
	cp	0FFh
	jr	z,np_p
	add	a,a		; period = table >> (oct - 4 + 6), rounded
	ld	e,a
	ld	d,0
	ld	hl,rt_ptab
	add	hl,de
	ld	e,(hl)
	inc	hl
	ld	d,(hl)
	ex	de,hl
	ld	a,(rt_oct)
	inc	a
	ld	b,a
np2:	srl	h
	rr	l
	djnz	np2
	inc	hl
	srl	h
	rr	l
	ld	(rt_per),hl
	call	rt_setper
	ld	a,(rt_vol)
	call	rt_vset
	ld	hl,(rt_ms)	; sound for 7/8, then 1/8 of silence
	ld	d,h
	ld	e,l
	srl	d
	rr	e
	srl	d
	rr	e
	srl	d
	rr	e
	or	a
	sbc	hl,de
	push	hl		; the sounding time
	ld	a,V_TN
	call	rt_vf
	push	hl
	ld	a,V_TG
	call	rt_vf
	ex	de,hl
	pop	hl
	ld	bc,4
	ldir			; gap time := start time
	ld	a,V_TG
	call	rt_vf
	pop	de
	call	add32		; + the sounding time
	ld	a,V_GP
	call	rt_vf
	ld	(hl),1
	jr	np_tn
np_p:	xor	a
	call	rt_vset
np_tn:	ld	a,V_TN
	call	rt_vf
	ld	de,(rt_ms)
	call	add32		; next start := start + the whole length
	or	a
	ret

; semitone of the letters A B C D E F G
rt_lett: db	9,11,0,2,4,5,7

; PSG period of C4..B4, x64
rt_ptab:
	dw	27364	; C4
	dw	25828	; C#4
	dw	24378	; D4
	dw	23010	; D#4
	dw	21719	; E4
	dw	20500	; F4
	dw	19349	; F#4
	dw	18263	; G4
	dw	17238	; G#4
	dw	16271	; A4
	dw	15357	; A#4
	dw	14496	; B4

; ---- data ----------------------------------------------------------------------
; the working copy of one voice's state (copied to and from rt_voices)
rt_cv:
rt_np:	dw	0
rt_txt:	dw	0
rt_dd:	db	4
rt_do:	db	6
rt_whole: dw	0
rt_ch:	db	0
rt_nv:	db	0
rt_vi:	db	0
rt_ch0:	db	0
rt_best: db	0
rt_bptr: dw	0
rt_vp:	dw	0
rt_cur:	ds	4
rt_vtx:	ds	6
rt_voices: ds	3*VS
rt_dev:	db	1
rt_vol:	db	12
rt_sel:	db	0
rt_dat:	db	0
rt_pos:	dw	0
rt_wp:	dw	0
rt_recs: db	0
rt_k:	db	0
rt_bpm:	dw	63
rt_ms:	dw	0
rt_gap:	dw	0
rt_per:	dw	0
rt_note: db	0
rt_oct:	db	0
rt_dur:	db	0
rt_dot:	db	0
rt_hb:	db	0
rt_unit: db	0
rt_freq: db	50
rt_due:	dw	0
rt_carry: dw	0
rt_fcb:	ds	36
rt_dma:	ds	128
rt_buf:	ds	RT_BUFSZ+4
