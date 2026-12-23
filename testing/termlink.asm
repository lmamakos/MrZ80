; ============================================================================
; termlink.asm - connect the video terminal to the serial port
; ----------------------------------------------------------------------------
; Everything received on the serial port (82h/83h) is shown on the video
; terminal (80h/81h), and everything the terminal sends, keys and replies, goes
; out on the serial port.  The MrZ80 is then a terminal for whatever is at the
; other end of the serial line: a Linux login, or vttest.
;
; Load it with "Boot Rom Image" in the OSD.  Nothing is sent on the serial port
; except what the terminal sends.
;
; A serial byte is taken only when the display has room for it, so with RTS/CTS
; flow control on, no byte is lost however long a sequence takes.
; ============================================================================

	.z80

TSTAT	equ	80h		; terminal: status / control
TDATA	equ	81h		; terminal: key or reply / display
SSTAT	equ	82h		; serial port: status / control
SDATA	equ	83h		; serial port: data

RESET	equ	03h		; 6850 master reset
SETUP	equ	15h		; 8N1, no interrupts, RTS on

	org	0

	di
	ld	a,RESET
	out	(TSTAT),a
	out	(SSTAT),a
	ld	a,SETUP
	out	(TSTAT),a
	out	(SSTAT),a

	ld	hl,HELLO
BANNER:	in	a,(TSTAT)
	and	2		; room in the display?
	jr	z,BANNER
	ld	a,(hl)
	or	a
	jr	z,LOOP
	out	(TDATA),a
	inc	hl
	jr	BANNER

LOOP:	in	a,(SSTAT)
	rrca			; a serial byte waiting?
	jr	nc,KEYS
	in	a,(TSTAT)
	and	2		; and room in the display?
	jr	z,KEYS
	in	a,(SDATA)
	out	(TDATA),a

KEYS:	in	a,(TSTAT)
	rrca			; a key or reply waiting?
	jr	nc,LOOP
	in	a,(SSTAT)
	and	2		; and is the transmitter free?
	jr	z,LOOP
	in	a,(TDATA)
	out	(SDATA),a
	jr	LOOP

HELLO:	db	'Terminal connected to the serial port.',13,10,0

	end
