\ MrZ80 SSP monitor -- P1a command loop (D-39, R30)
\
\ Fed to the REPL AFTER `compiletoflash` (D-35 pipeline), with the SSP_*
\ register constants it uses (generated ssp/fw/ssp-regs.fs, filtered by
\ tools/ssp_appsrc.py) loaded first.  `init` runs `mon` at boot.
\
\ Design (recorded R30): a dedicated ODT-style command loop (prompt `.`,
\ uppercase responses, SSP_DESIGN 10.1) rather than Forth words that parse
\ their own arguments.  It owns the console only while STATUS.FW_CONSOLE_OK
\ is set (the Z80 owns the SNAC link at power, R25), so it WAITS for the
\ operator's escape and prints its banner then, not at boot (R26).
\
\   E [aaaa [n]]  examine n bytes (default $80) from aaaa; no aaaa = continue
\                 after the last examine/deposit.  Hex + ASCII, 16 per line.
\   D [aaaa]      deposit.  Shows  aaaa: xx   a hex value replaces the byte,
\                 a bare CR leaves it unchanged, either way advance; `.` ends.
\   G aaaa        Z80 restarts at aaaa (reset vent + reset-vector JP, D-02)
\   G             continue: resume the parked Z80, console back to it
\   R             registers (parked snapshot); *HALT* = the Z80 is in HALT
\   R name value  set one register (D-48): A F B C D E H L I R AF BC DE HL IX IY
\                 SP PC, the shadow set with a ' (A' F' AF' B' ... HL'), IM (0-2)
\                 and IFF (bit 0 IFF1, bit 1 IFF2, as R shows it).  The park is
\                 first settled (SSP_REG_CTL: one injected NOP lets the T80 finish
\                 the previous instruction's overlapped write-back; PC and R are
\                 put back), then every register is loaded at once from
\                 SSP_WR_REG0..6 and R shows the result.  Setting PC also leaves
\                 the HALT state, so G resumes at the new PC.  The NOP step ends
\                 an EI's one-instruction interrupt shadow.
\   S [n]         single-step n instructions (default 1) with boundary
\                 re-park; INT is held off for the whole sequence (R39);
\                 each line shows the NEXT instruction (PC, bytes, registers
\                 after the step, mnemonic -- R42); bare CR repeats the last
\                 S; any key breaks a trace
\   U [aaaa [n]]  unassemble n instructions (default $10) from aaaa; no aaaa
\                 = continue after the last E/D/U.  Address, bytes, mnemonic;
\                 any key breaks the listing.  Uses the shared Z-80
\                 disassembler core (forth/disasm/z80dis.fth, spliced in at
\                 the @include below); only the memory hook is ours.
\   I aaaa        read a Z80 I/O port;  O aaaa dd  write one (R37)
\   MAP           the four MMU frames: logical -> physical page (R37)
\   PHY / LOG     E/D address mode: PHYSICAL (28-bit, SDRAM window only, via
\                 ssp_mem_client, R40) or LOGICAL (default; Z80 view via the MMU)
\   RESET CPU     reset the Z80 only: the same vent + reset-vector JP $0000 as
\                 `G 0` (R47).  The MMU map, peripherals, SDRAM and this monitor
\                 keep their state, so the escape still works afterwards.
\   RESET SYSTEM  reset the whole core for ~65 ms (CTRL.SYS_RST_REQ, R47): the
\                 Z80, peripherals, MMU, front panel, terminals AND this monitor
\                 restart.  The boot image, mounts and SDRAM contents survive, so
\                 the loaded image restarts; the escape has to be typed again to
\                 get the monitor back.  Escape is still needed to TYPE either.
\   B [n aaaa [t]]  breakpoints (R50, D-42): B lists the four slots; B n aaaa
\                 sets slot n (0-3) at aaaa -- a LOGICAL address, translated
\                 through the current MMU map (needs the Z80 parked), or in
\                 PHY mode a physical one (0000000..FFFFFFF) -- with type t
\                 = any of X (execute: stops BEFORE the instruction), R / W
\                 (data read / write: stop AFTER the instruction that made the
\                 access); default X.  The hardware compares physical
\                 addresses, so the same logical address in another bank never
\                 matches; the translation is made once, when the slot is set.
\   BC [n]        clear slot n, or all four
\   B n aaaa [t] WORD   a HOOK slot: a hit runs the Forth word WORD instead of
\                 stopping for the operator, and the Z80 goes straight on.  The
\                 word is looked up when B is typed (it must exist; the slot
\                 lists as `HOOK WORD`) and is called, with the Z80 parked, as
\                    WORD ( n type paddr pc by -- )
\                 n = slot, type = BP-X / BP-R / BP-W or'd (the access types of
\                 this hit that the slot watches), paddr = physical address of
\                 the access, pc = where the Z80 is stopped (execute: the
\                 instruction; data: the NEXT one), by = the instruction that made
\                 the access (= pc for execute).  It must leave the stack as it
\                 found it; the registers are the SSP_SNAP_* snapshot, as for R.
\                 BP-STOP, called from it, keeps the Z80 parked and gives the
\                 operator the console with the usual BREAK line (count, then
\                 stop).  Without a type letter the word alone is read as the hook
\                 (a word named like X/R/W letters needs an explicit type).
\                 The hardware (SSP_BP_HOOK) parks the Z80 on a hook hit but does
\                 NOT take its console, so serial traffic is undisturbed; a hit
\                 that includes a non-hook slot is interactive as before.  Cost:
\                 the Z80 is held ~35 us per hit for an empty word (execute hits
\                 include the step off the breakpoint); the word may run up to
\                 ~0.4 s (park watchdog, kicked per hit).  Limits: hooks are served
\                 by the monitor's idle wait, so not while at the `F` prompt; the
\                 ^] escape is not recognised while the Z80 is parked, so a hook on
\                 a very hot address makes it unreliable (use the OSD Enter SSP
\                 Monitor, or have the word call BP-STOP); a hook word is a RAM xt,
\                 so Reset SSP turns every hooked slot back into a plain
\                 breakpoint (B lists none).
\                 A hit parks the Z80 and hands the console to the monitor, as
\                 the escape does; the banner is followed by
\                   BREAK n T @ppppppp [BY aaaa] PC=aaaa
\                 (BY = the instruction that made a data access; PC = where the
\                 Z80 stopped).  G continues: with any slot enabled it first
\                 steps one instruction (execute matches are suppressed during
\                 a step), so it leaves the breakpoint it is stopped on; a data
\                 hit during that step is reported and the Z80 stays parked.  S
\                 reports a data hit on its step line and ends the trace.
\                 G aaaa / RESET CPU with a slot on the target stop there at once.
\   PANEL ...     the virtual front panel (R51): a stand-in for the panel
\                 board, scanned by the real switch interface, so the panel
\                 engine, the bridge mirrors and the Z80 sense ports ($FB-$FF)
\                 see it exactly as they would see the board.  Works whether
\                 the Z80 is parked or not; it overrides a real board while on.
\                   PANEL           status: VIRTUAL ON/OFF, PRESENT, the
\                                   debounced SW and lever lines, ENC cursor
\                   PANEL ON / OFF  plug the virtual board in / take it out
\                                   (switching source = unplug + re-plug: the
\                                   switch positions are the new baseline)
\                   PANEL SW xxxxxxxx   set the toggles S31..S0
\                   PANEL Fn+ / Fn- [xxxxxxxx]   flick lever n (1-9) up / down
\                                   and release it -- with a value, set SW
\                                   first -- then show the engine's event:
\                                     F1+ EXAMINE DONE AR=0100 DR=C3 PR=00
\                                   F7+ RUN (or anything that lets the Z80 go)
\                                   hands the console back, like G.  The STOP
\                                   latch (F7-) holds the Z80 until F7+ RUN.
\                   PANEL name [xxxxxxxx]   a lever by its function's name,
\                                   the same as its Fn+ / Fn- (the event line
\                                   still names the lever: F7+ RUN DONE ...):
\                                     EXAMINE F1+  EXNEXT  F1-  DEPOSIT F2+
\                                     DEPNEXT F2-  INPUT   F3+  INNEXT  F3-
\                                     OUTPUT  F4+  OUTNEXT F4-  ADDRESS F5+
\                                     PORT    F5-  RESET CPU F6+
\                                     RESET SYSTEM F6-  RUN F7+  STOP F7-
\                                     STEP F8+  STEPCYC F8-  MMUEX F9+
\                                     MMUDEP F9-
\                                   Names are typed in full (no prefixes);
\                                   RESET's CPU / SYSTEM as for the monitor's RESET.
\                   PANEL ENC [+|-][n]   turn the encoder n detents (default +1)
\                   PANEL PUSH      press the encoder (commits the cursor)
\                   PANEL ESC       the escape toggle, on for ~2 s (hardware
\                                   dead-man): the monitor is disabled and the
\                                   Z80 runs, then it re-parks and we resume
\                 Each change is held long enough for the debounce: ~30 scan
\                 frames (~6 ms) for a lever, toggle or press, 4 per encoder step.
\   T [n] [R]     the instruction history: the last n (hex, default $10) instructions
\                 the Z80 executed, OLDEST FIRST, the last line being the most
\                 recent -- back-count, logical and physical address, bytes and
\                 disassembly (the Z80 must be parked, as for U).  With R each
\                 entry also gets a line with the registers A F BC DE HL SP IX IY
\                 as they were when that instruction started (= after the one
\                 before it); the hardware keeps them for the newest REGS entries
\                 only (T CLEAR shows how many), older lines have none.  The hardware
\                 records every instruction start (4096 entries, survives a Z80
\                 reset); an instruction that repeats in place (JR $, DJNZ $,
\                 LDIR ...) is one line with its count: `X1023`.  After a
\                 breakpoint stop the last line is the instruction the breakpoint
\                 is on (it has not run); after S, G or a panel step it has.
\                   T CLEAR / T OFF / T ON   empty the history / stop / resume
\                                   recording (also shows the fill and REGS)
\   F             leave to the Forth REPL (`mon` re-enters)
\   ? / H         help
\ Numbers are hex, 1..8 digits, any case.  E/D use the Z80's LOGICAL space
\ through the D-30 sequencer unless PHY is selected (then up to 7 digits, phys
\ 0000000..7FFFFFF; the block-RAM page is rejected with ?).  Everything but
\ F/?/RESET SYSTEM needs the Z80 parked.
\
\ Matching (R47): the command is the first blank-delimited token, case doesn't
\ matter.  A single alias letter runs its command; otherwise the token must be a
\ unique prefix of one command name (EX, PHY, LOGI, REG).  Several matches print
\ the candidates (? RE: REGISTERS RESET) and run nothing.  An argument command's
\ letter glued straight to hex digits still works (E100, DA00, S10).  The two
\ RESETs are the "serious" class: RESET must be spelled in full (RES prints
\ ? RES: RESET) and always needs a target word -- CPU or SYSTEM, itself any
\ prefix (RESET C / RESET S) -- with no default and no confirmation prompt.

\ ---- bits composed into CTRL values (ssp-regs.fs masks) ----------------------
SSP_CTRL_ESC_BREAK_EN SSP_CTRL_CONSOLE_OWN or SSP_CTRL_Z_BUSRQ_N or
  constant m-c-park                       \ $122: parked, console ours
m-c-park SSP_CTRL_Z_RST_N or SSP_CTRL_TRAMP_EN or
  constant m-c-arm                        \ $133: arm + reset vent while parked
SSP_CTRL_ESC_BREAK_EN SSP_CTRL_TRAMP_EN or
  constant m-c-go                         \ $030: release reset, hold, console
SSP_CTRL_ESC_BREAK_EN
  constant m-c-cont                       \ $020: plain continue (never injects)

\ ---- where this Forth runs ----------------------------------------------------
\ As in CamelFORTH (forth/camel80.azm), for source that both load.  Bits 0-5:
\ 1 bare metal, 2 CP/M, 3 RomWBW, 4 this monitor.  Bit 6: the Z80's custom
\ instructions (not here).  Bit 7: made for the MrZ80.
4 128 or constant platform

\ ---- state -------------------------------------------------------------------
128 buffer: m-line
16  buffer: m-row
0 variable m-len
0 variable m-pos
0 variable m-next                           \ default address for E / D (logical)
0 variable m-nextp                          \ ... and for physical E / D (separate: 16 vs 28 bits)
0 variable m-state                          \ 0 stay, 1 Z80 resumed, 2 to Forth
0 variable m-a
0 variable m-n
0 variable m-k
0 variable m-bad                           \ argument error flag
0 variable m-stepn                          \ last step count (bare-CR repeat)

\ ---- output ------------------------------------------------------------------
\ Colour: what the operator types is bright green, everything the monitor prints
\ (banner, prompt, responses) is bright blue.  ANSI SGR, bold + colour so both are
\ legible on a black background (the video terminal and serial terminals alike).
\ col-reset returns the terminal to its default: it must be sent BEFORE the console
\ is handed back (G drops console_own; see m-go) or the Z80 inherits our colour.
: col-input  ( -- )  27 emit ." [1;32m" ;
: col-output ( -- )  27 emit ." [1;34m" ;
: col-reset  ( -- )  27 emit ." [0m" ;
: m-h1 ( u -- )  $F and dup 10 < if 48 else 55 then + emit ;
: m-h2 ( u -- )  dup 4 rshift m-h1 m-h1 ;
: m-h3 ( u -- )  dup 8 rshift m-h1 m-h2 ;
: m-h4 ( u -- )  dup 8 rshift m-h2 m-h2 ;
: m-h7 ( u -- )  dup 16 rshift m-h3 $FFFF and m-h4 ;   \ 28-bit phys addr
: m-ascii ( b -- )  dup 32 < over 126 > or if drop 46 then emit ;
: m-q ( -- )  ." ?" cr ;

\ Wait for the last character to leave the UART before the console is handed
\ to the Z80 (1-deep TX holding register + the shifter: ~100 us at 115200).
: m-drain ( -- )
  SSP_TICK_US @
  begin SSP_TICK_US @ over - 200 u>= until
  drop ;

\ ---- the Z80's park: who wants it stopped ------------------------------------------
\ The Z80 is parked for one of two reasons.
\   z-op    the operator wants it stopped: the serial escape, STOP, a breakpoint.  It
\           stays parked until G, RUN or a restart.
\   z-take  somebody needs its bus for a moment.  z-take ( -- f ) parks it, z-give lets it
\           go again unless there is another reason.  They nest.  No PAUSE between the
\           two: the other tasks would find the Z80 parked and not know why.
\ GC@ GC! M-IO@ M-IO! do this by themselves, so commands work on a running Z80; code that
\ needs several accesses in one go puts them between z-take and z-give.
\ Events (escape, breakpoints, Enter SSP Monitor) are left to the service task (z-serve):
\ z-give does not release a park that one of them has asked for meanwhile.
\ The park is granted at the next instruction boundary: allow it a moment.
: m-parked? ( -- f )
  200000
  begin
    SSP_STATUS @ SSP_STATUS_BUSACK and if drop true exit then
    1- dup 0=
  until
  drop false ;
0 variable z-op
0 variable z-n                                \ z-takes not given back
0 variable z-ok                               \ the outermost one got its park
0 variable z-ow                               \ console owner and route at that time
SSP_IRQ_PENDING_ESC $F or constant z-events   \ escape, breakpoints 0-3
: z-ev? ( -- f )  SSP_IRQ_PENDING @ z-events and 0<> ;
: z-cons ( -- x )  SSP_CTRL @ SSP_CTRL_CONSOLE_OWN and  SSP_CONN_ROUTE @ or ;
: z-hold ( -- )  SSP_CTRL @ SSP_CTRL_Z_BUSRQ_N or SSP_CTRL !  0 SSP_WDG_PARK_KICK ! ;
: z-free ( -- )  SSP_CTRL @ SSP_CTRL_Z_BUSRQ_N invert and SSP_CTRL ! ;
: z-take ( -- f )
  z-n @ 0= if z-cons z-ow !  z-hold  m-parked? z-ok ! then
  1 z-n +!  z-ok @ ;
: z-give ( -- )
  -1 z-n +!
  z-n @ z-op @ or if exit then
  z-ev?  z-cons z-ow @ <>  or if exit then    \ the service task decides
  z-free ;
: z-stop ( -- f )  1 z-op !  z-hold  m-parked? ;

\ ---- Z80 memory through the D-30 sequencer -----------------------------------
\ m-wait blocks until the sequencer goes idle, then reports success via the
\ engine error latch (RC: reading ENG_STAT clears it).  A rejected kick --
\ e.g. MD=physical before M3 -- never sets SEQ_BUSY, so the ERR check is the
\ only way to see it; without it the caller would echo stale MEM_DATA.
: m-wait ( -- f )
  begin SSP_STATUS @ SSP_STATUS_SEQ_BUSY and 0= until
  SSP_ENG_STAT @ SSP_ENG_STAT_ENGINE_ERR and 0= ;
: (gc@) ( addr -- b f )
  SSP_MEM_ADDR !
  SSP_MEM_CTL_START SSP_MEM_CTL_RNW or SSP_MEM_CTL !
  m-wait 0= if 0 false exit then            \ keep the ( b f ) contract on error (M3)
  SSP_MEM_DATA @ $FF and true ;
: (gc!) ( b addr -- f )
  SSP_MEM_ADDR !  SSP_MEM_DATA !
  SSP_MEM_CTL_START SSP_MEM_CTL !
  m-wait ;
: gc@ ( addr -- b f )
  z-op @ if (gc@) exit then
  z-take if (gc@) else drop 0 false then  z-give ;
: gc! ( b addr -- f )
  z-op @ if (gc!) exit then
  z-take if (gc!) else 2drop false then  z-give ;

: m-need-park ( -- f )                       \ for what makes no sense on a running Z80
  z-op @ if m-parked? else false then
  dup 0= if ." NOT PARKED (STOP PARKS THE Z80)" cr then ;
: m-console? ( -- f )  SSP_STATUS @ SSP_STATUS_FW_CONSOLE_OK and ;

\ ---- line input and parsing ---------------------------------------------------
: m-line-in ( -- )  col-input m-line 120 accept m-len !  0 m-pos !  col-output ;
: m-getc ( -- c )  m-pos @ m-len @ u< if m-pos @ m-line + c@ else 0 then ;
: m-adv ( -- )  1 m-pos +! ;
: m-spaces ( -- )  begin m-getc 32 = while m-adv repeat ;
: m-digit ( c -- n )                      \ -1 if not a hex digit
  dup 48 >= over 58 < and if 48 - exit then
  dup 65 >= over 71 < and if 55 - exit then
  dup 97 >= over 103 < and if 87 - exit then
  drop -1 ;
: m-num ( -- u true | false )
  m-spaces  0 0
  begin m-getc m-digit dup 0< 0= while
    >r swap 4 lshift r> or swap 1+ m-adv
  repeat
  drop
  m-getc dup 0= swap 32 = or 0= if 2drop false exit then  \ junk after digits
  0= if drop false else true then ;

\ Optional numeric argument: the number if one is next on the line, else the
\ default.  A malformed one leaves the default AND its junk on the line, which
\ m-end then flags (so `G zz` is an error, never a plain continue).
: m-arg ( dflt -- u )
  m-spaces m-getc 0= if exit then
  m-num if nip then ;
: m-end ( -- )  m-spaces m-getc if 1 m-bad ! then ;     \ junk / extra tokens

\ ---- I / O : Z80 I/O ports through the engine (D-30 IO_RD/IO_WR) ---------------
\ Ports are never MMU-translated, so I/O works in either addressing mode
\ (R37: the bridge exempts IS_IO kicks from the MD=physical reservation).
\ The result flags from m-wait still catch genuine engine faults -- without
\ them a failed op would echo stale MEM_DATA.
0 variable m-ioa                                  \ last I/O port
: (m-io@) ( p -- b true | false )
  SSP_MEM_ADDR !
  SSP_MEM_CTL_START SSP_MEM_CTL_RNW or SSP_MEM_CTL_IS_IO or SSP_MEM_CTL !
  m-wait 0= if false exit then
  SSP_MEM_DATA @ $FF and true ;
: (m-io!) ( b p -- f )
  SSP_MEM_ADDR !  SSP_MEM_DATA !
  SSP_MEM_CTL_START SSP_MEM_CTL_IS_IO or SSP_MEM_CTL !
  m-wait ;
: m-io@ ( p -- b true | false )
  z-op @ if (m-io@) exit then
  z-take if (m-io@) else drop false then  z-give ;
: m-io! ( b p -- f )
  z-op @ if (m-io!) exit then
  z-take if (m-io!) else 2drop false then  z-give ;
: m-port-r ( -- )
  0 m-bad !
  m-ioa @ m-arg $FFFF and m-ioa !  m-end
  m-bad @ if m-q exit then
  m-ioa @ m-io@ if
    ." I " m-ioa @ m-h4 space ." =" space m-h2 cr
  else ." I/O ERR" cr then ;
: m-port-w ( -- )
  0 m-bad !  0 m-n !
  m-ioa @ m-arg $FFFF and m-ioa !
  m-num if dup $FF u> if drop 1 m-bad ! else m-n ! then else 1 m-bad ! then
  m-end
  m-bad @ if m-q exit then
  m-n @ m-ioa @ m-io! if
    ." O " m-ioa @ m-h4 space ." =" space m-n @ m-h2 cr
  else ." O ERR" cr then ;

\ ---- MAP : MMU frames, logical -> physical view ------------------------------------
\ Read through engine I/O reads of the MMU mapping ports ($B0+n low, $B4+n
\ high); reads are state-neutral (P-D) and verified against the real core
\ (tb_integ_core).  This is the permanent monitor path: the direct MAP0..3 CSR
\ taps exist as reserved ABI only -- the MMU tap / MAP_CHANGED producer is
\ shelved by owner ruling R38 (MMU awareness is human-scale and parked-CPU
\ only; no live-OSD bank display, so the running-CPU consumers do not exist).
\ Page = 14 bits (physical_page_bits 14); page 8192 = the relocated block-RAM
\ page (phys 0x0800_0000), else SDRAM.
0 variable m-pg
0 variable m-kn
: m-map1 ( n -- )
  m-kn !
  $B0 m-kn @ + m-io@ 0= if drop 1 m-bad ! exit then  m-pg !
  $B4 m-kn @ + m-io@ 0= if drop 1 m-bad ! exit then
  $3F and 8 lshift  m-pg @ or  $3FFF and  m-pg !
  70 emit m-kn @ 48 + emit space space ." page " m-pg @ m-h4 space space ." phys "
  m-pg @ 14 lshift m-h7
  m-pg @ 8192 = if space space ." BRAM" then cr ;
: m-map ( -- )
  0 m-bad !
  4 0 do i m-map1 loop
  m-bad @ if m-q exit then ;

\ ---- PHY / LOG : addressing mode (MD, D-22) --------------------------------------
\ PHY selects the physical (28-bit) view for E/D: the bridge routes the memory
\ kicks to ssp_mem_client (M3, R40), which borrows the SDRAM port while the Z80
\ is parked -- no MMU, no bus mux.  SDRAM window only: phys 0000000..7FFFFFF
\ (pages 0..8191); the block-RAM page (>= 8000000) is rejected with ?.  Port
\ I/O is unaffected by the mode (ports are unmapped, R37); G stays logical
\ (the Z80's own address bus is what it is); S shows its bytes logically.
\ Switch back with LOG.
\
\ UX NOTE (OQ-24, open): the command surface may become modal (PHY/LOG, as
\ here) or explicit per-command verbs.  Everything that depends on "this E/D
\ is physical" goes through m-pa (set at command entry from MD today) and the
\ helpers m-pa? m-amask m-a. m-arg-a m-next@ m-next!, so a verb UX only
\ changes where m-pa and MD come from -- the RTL path is the same.
: m-phys? ( -- f )  SSP_MD @ 1 and ;
: m-phy ( -- )  1 SSP_MD ! ." PHYSICAL (SDRAM, 28-BIT)" cr ;
: m-log ( -- )  0 SSP_MD ! ." LOGICAL" cr ;
0 variable m-pa                               \ 1: the current E/D is physical
: m-pa? ( -- f )  m-pa @ ;
: m-amask ( -- u )  m-pa? if $0FFFFFFF else $FFFF then ;
: m-a. ( u -- )  m-pa? if m-h7 else m-h4 then ;
: m-next@ ( -- u )  m-pa? if m-nextp @ else m-next @ then ;
: m-next! ( u -- )  m-pa? if m-nextp ! else m-next ! then ;
\ address argument for E / D: logical wraps at 16 bits (as always); a physical
\ address must lie in the SDRAM window (0..7FFFFFF), else it is an argument error
: m-arg-a ( dflt -- u )
  m-arg
  m-pa? if
    dup $07FFFFFF u> if drop 0 1 m-bad ! then
  else $FFFF and then ;

\ ---- breakpoints: shared words (R50, D-42; the B / BC commands are after the matcher) --
\ A hit since the last look is reported by m-bphit? -- at the banner, after each S
\ step, and after the step G makes before it lets the Z80 go.  BP_HIT is read-clear.
: m-bpreg ( n -- addr )  2 lshift SSP_BP0 + ;
: m-bp-any? ( -- f )  0  4 0 do i m-bpreg @ SSP_BP0_EN and or loop  0<> ;
: m-bpname ( slots -- )                     \ lowest slot number in the mask
  4 0 do dup 1 i lshift and if drop i m-h1 unloop exit then loop
  drop 63 emit ;
: m-bptypes ( hit -- )                      \ X R W letters
  dup SSP_BP_HIT_X and if 88 emit then
  dup SSP_BP_HIT_R and if 82 emit then
      SSP_BP_HIT_W and if 87 emit then ;
0 variable m-hafter                         \ xt a hook word wants run once after the report
: m-bpreport ( hit -- )   \ BREAK n T @ppppppp [BY aaaa] PC=aaaa
  m-parked? drop                            \ the park follows the hit by one insn
  ." BREAK " dup $F and m-bpname space dup m-bptypes
  ."  @" SSP_BP_HIT_ADDR @ m-h7
  SSP_BP_HIT_X and 0= if ."  BY " SSP_BP_HIT_PC @ $FFFF and m-h4 then
  ."  PC=" SSP_PC_LATCH @ $FFFF and m-h4 cr
  m-hafter @ ?dup if 0 m-hafter ! execute then ;
: m-bpirq-clr ( -- )  $F SSP_IRQ_PENDING ! ;   \ the sticky BPn event bits (W1C)
: m-bpirq? ( -- f )  SSP_IRQ_PENDING @ $F and 0<> ;

\ ---- breakpoint hooks: a Forth word run on a hit instead of the interactive stop --------
\ B n aaaa [t] WORD makes slot n a HOOK slot.  m-bph holds the word's xt per slot (0 =
\ interactive) and m-bphn its name for the listing (24 bytes: length, characters).  The
\ hardware mask SSP_BP_HOOK is set in step with m-bph, so a hook-only hit parks the Z80
\ without taking its console; the service task (z-serve) then runs the word and
\ lets the Z80 go.  A hit that includes any non-hook slot is interactive as before.
\ The word is called  ( n type paddr pc by -- )  with n = slot, type = BP-X / BP-R /
\ BP-W (or'd), paddr = physical address of the hit, pc = where the Z80 is stopped
\ (execute: the instruction; data: the NEXT one), by = the instruction that made the
\ access (= pc for execute).  It must leave the stack as it found it.  The Z80's
\ registers are in the SSP_SNAP_* snapshot, as for R.  BP-STOP, called from the word,
\ keeps the Z80 parked and gives the console to the operator, with the usual BREAK line.
16 buffer: m-bph
96 buffer: m-bphn
0 variable m-hstop
0 variable m-hn
0 variable m-ht
1 constant bp-x
2 constant bp-r
4 constant bp-w
: bp-stop ( -- )  1 m-hstop ! ;
: m-htype ( n hit -- type )                   \ the access types of this hit that slot n watches
  swap m-bpreg @ >r  0
  over SSP_BP_HIT_X and 0<>  r@ SSP_BP0_X and 0<>  and if 1 or then
  over SSP_BP_HIT_R and 0<>  r@ SSP_BP0_R and 0<>  and if 2 or then
  over SSP_BP_HIT_W and 0<>  r@ SSP_BP0_W and 0<>  and if 4 or then
  r> drop nip ;
: m-hcall ( n hit -- )
  over m-hn !  m-htype m-ht !
  depth >r
  m-hn @  m-ht @  SSP_BP_HIT_ADDR @  SSP_PC_LATCH @ $FFFF and  SSP_BP_HIT_PC @ $FFFF and
  m-hn @ cells m-bph + @ execute
  begin depth r@ > while drop repeat  r> drop ;
: m-hooks ( hit -- hit' )                     \ run every hooked slot's word; hit' = the rest
  4 0 do
    dup 1 i lshift and if
      i cells m-bph + @ if
        i over m-hcall
        1 i lshift invert and
      then
    then
  loop ;
: m-bphit? ( -- f )   \ handle a hit since the last look: hook words run, anything left is
                     \ reported; true if the operator has something to look at
  m-bpirq-clr
  SSP_BP_HIT @ $7F and dup 0= if exit then
  0 m-hstop !
  dup m-hooks                                  \ ( hit rest )
  m-hstop @ if drop else nip then              \ BP-STOP reports the whole hit
  dup $F and 0= if drop false exit then
  m-bpreport true ;

\ ---- S : single-step (STEP assist, R39) ----------------------------------------
\ Hardware one-shot in the bridge (spec 7.2c): release the Z80, re-park at
\ each instruction boundary via the T80 freeze gate.  It is NOT a FW
\ bit-toggle: between a FW release and re-assert many instructions would
\ retire.  Owner ruling R39: INT is held inactive for the whole sequence (a
\ 50-100 Hz clock tick must not hijack a trace; a pending source fires after
\ G).  STATUS.STEP_BUSY covers the sequencer from the kick on; STEP_CTL
\ .STEP_ERR is sticky, read clears.  Snapshots refresh at every re-park, so
\ each line shows exact architectural state: the NEXT instruction's PC, bytes
\ and disassembly (R42), and the registers after the stepped one.  S n prints one line per
\ step (FW loops single kicks); any key aborts the trace.  Bare CR repeats
\ the last S count; any other command forgets it.
: m-w ( addr shift -- )  swap @ swap rshift m-h4 space ;
0 variable z-in                                  \ breakpoints are being dealt with: z-serve waits
0 variable m-iff1                                \ IFF1 before the step
: m-iffs ( -- u )  SSP_SNAP_REG6 @ 18 rshift 3 and ;   \ bit0 IFF1, bit1 IFF2
: m-stepwait ( -- f )   \ true = re-parked cleanly; false = STEP_ERR latched
  begin SSP_STATUS @ SSP_STATUS_STEP_BUSY and 0= until
  SSP_STEP_CTL @ SSP_STEP_CTL_STEP_ERR and 0= ;
: m-key? ( -- f )   \ operator typed something: drain it, abort the trace
  SSP_UART_STAT @ SSP_UART_STAT_RX_AVAIL and 0= if false exit then
  begin SSP_UART_STAT @ SSP_UART_STAT_RX_AVAIL and while
    SSP_UART_RXDATA @ drop repeat
  true ;
: m-nop ( -- )  ;
\ Deferred "after the step" action (R42, a vector in a variable): a nop until a
\ later section installs a word, so S does not depend on the disassembler.  The
\ variable is RAM, so the install must run at BOOT (see init / m-dis-reg), not
\ just while the dictionary is built.
' m-nop variable m-after-step
: m-after ( -- )  m-after-step @ execute ;
: m-step1 ( -- f )   \ one step + its display line; f = ok
  m-iffs 1 and m-iff1 !
  SSP_STEP_CTL_MODE 2/ SSP_STEP_CTL_MODE and 1 or   \ MODE=INSN(1) | N=1
  SSP_STEP_CTL !
  m-stepwait 0= if ." STEP ERR" cr false exit then
  SSP_PC_LATCH @ $FFFF and m-h4 ." : "
  4 0 do  SSP_PC_LATCH @ i + $FFFF and gc@
          if m-h2 else 45 emit 45 emit then space loop
  ." AF=" SSP_SNAP_REG0 @ dup $FF and m-h2 8 rshift m-h2 space
  ." BC=" SSP_SNAP_REG2 16 m-w
  ." DE=" SSP_SNAP_REG3 0 m-w
  ." HL=" SSP_SNAP_REG3 16 m-w
  ." SP=" SSP_SNAP_REG1 16 m-w  m-after cr
  \ INT is masked while stepping, so an IFF1 fall here is DI or an NMI;
  \ only the NMI shape (IFF1 cleared, IFF2 kept, PC=0066) is reported.
  m-iff1 @  m-iffs 2 =  and  SSP_PC_LATCH @ $FFFF and $66 = and
    if ." NMI" cr then
  SSP_STATUS @ SSP_STATUS_HALT_N and 0= if ." HALTED" cr then
  true ;
: m-step-n ( n -- )
  dup m-stepn !                                \ bare CR repeats this count
  begin dup while
    m-step1 0= if drop exit then             \ STEP ERR ends the trace
    m-bphit? if drop exit then               \ R50: a data breakpoint ends it
    m-key? if ." BREAK" cr drop exit then   \ any key ends the trace
    1-
  repeat
  drop ;
: m-step-lg ( n -- )   \ the Z80's own bytes are LOGICAL whatever MD says
  0 m-pa !                                     \ ... so dz@ must not mask as PHYSICAL
  1 z-in !                                     \ a data hit is ours to report
  SSP_MD @  swap  0 SSP_MD !  m-step-n  SSP_MD !
  0 z-in ! ;
: m-step ( -- )
  0 m-bad !
  1 m-arg $FFFF and  m-end
  m-bad @ over 0= or if drop m-q exit then   \ S 0 / junk => ?
  m-need-park 0= if drop exit then
  m-step-lg ;
: m-repeat ( -- )   \ bare CR: repeat the last S, if one is latched
  m-stepn @ 0= if exit then
  m-need-park 0= if exit then
  m-stepn @ m-step-lg ;

\ ---- Z-80 disassembler: port + shared core (R41), used by U (R41) and S (R42) -------
\ The disassembler CORE is forth/disasm/z80dis.fth, the single source also loaded
\ by CamelFORTH (see forth/disasm/README.md).  It reads Z-80 memory only through
\ DZ@ and keeps its state in the four dz-* variables; both are the PORT, defined
\ here, BEFORE the include (tools/ssp_appsrc.py expands the @include line).
\ dz@ goes through gc@ (the D-30 sequencer), so it honours LOG/PHY and needs the
\ Z-80 parked; a failed read sets m-dzbad and yields 0.
0 variable dz-pc
0 variable dz-ix
0 variable dz-dv
0 variable dz-hd
0 variable m-dzbad                            \ a byte read failed
: dz@ ( a -- b )  m-amask and gc@ 0= if 1 m-dzbad ! then ;
\ @include forth/disasm/z80dis.fth
\ The listing shows the bytes BEFORE the mnemonic, so the length is needed first:
\ decode once with the console output switched off (Mecrisp's emit goes through
\ hook-emit), then again for real.  The core prints no address or newline.
: m-nop-emit ( c -- )  drop ;
: m-dlen ( a -- len )
  hook-emit @ >r  ['] m-nop-emit hook-emit !
  dup dz-op swap -
  r> hook-emit ! ;

: m-sdis ( -- )   \ the S hook: mnemonic of the NEXT instruction (at the parked PC)
  0 m-dzbad !
  SSP_PC_LATCH @ $FFFF and dz-op drop
  m-dzbad @ if ." ??" then ;
: m-dis-reg ( -- )  ['] m-sdis m-after-step ! ;   \ install it (init runs this at boot)

\ ---- cooperative multitasker (R46) --------------------------------------------------
\ Mecrisp's own multitask.txt, vendored.  Single-task until `multitask` is run (it
\ points hook-pause at the scheduler; hook-pause is a RAM vector, so every reset starts
\ single-task).  `pause` is called by the kernel's key and emit waits.
\ @include ssp/fw/mecrisp/multitask.fs

\ ---- Forth source loader (ssp/fw/apps/loader.fs): its port ---------------------
\ The file picked with OSD "SSP Source File" sits in SDRAM and is read through the
\ physical-memory client, which needs the Z-80 parked: a few bytes at a time, so a
\ running Z80 hardly notices.
0 variable m-fmd
0 variable m-fs  0 variable m-fa  0 variable m-fu  0 variable m-fk
: ld-size ( -- u )  SSP_FILE_LEN @ ;
: ld-gen ( -- u )  SSP_FILE_STAT @ 8 rshift $FF and ;
: ld-flags ( -- u )  SSP_FILE_STAT @ $F and ;
: m-fcopy ( src addr u -- f )                \ src is physical
  0 ?do
    over i + gc@ 0= if drop 2drop false unloop exit then
    over i + c!
  loop
  2drop true ;
: ld-read ( off addr u -- f )                \ 32 bytes at a time: the Z80 waits ~0.2 ms
  m-fu !  m-fa !  SSP_FILE_BASE @ + m-fs !
  begin m-fu @ while
    m-fu @ 32 min m-fk !
    SSP_MD @ m-fmd !  SSP_MD_PHYS SSP_MD !
    z-take if m-fs @ m-fa @ m-fk @ m-fcopy else false then  z-give
    m-fmd @ SSP_MD !
    0= if false exit then
    m-fk @ dup m-fs +!  dup m-fa +!  negate m-fu +!
    pause
  repeat true ;
\ @include ssp/fw/apps/loader-port.fs
\ @include forth/storage/loader.fth
\ @include ssp/fw/apps/loader.fs

\ ---- performance counters (port $D9), for the Forth prompt and breakpoint hooks ------
\ @include ssp/fw/apps/perf-port.fs
\ @include forth/perf/perf.fth
\ @include ssp/fw/apps/perf-hooks.fs

\ ---- autoload (OSD "SSP Autoload") --------------------------------------------
\ Each new file (and, after an SSP reset, the file still in SDRAM) is loaded
\ from block 0 while the monitor waits.  An error ends in `quit`; the monitor
\ is re-entered rather than left at the Forth prompt, and says so on its banner.
-1 variable m-agen                          \ generation last autoloaded
0 variable m-afail
0 variable m-aq                             \ hook-quit outside the autoload
0 variable m-again                          \ xt of `mon`
: m-fgen ( -- u )  SSP_FILE_STAT @ SSP_FILE_STAT_GEN and 8 rshift ;
: m-auto? ( -- f )
  SSP_FILE_STAT @ SSP_FILE_STAT_AUTO SSP_FILE_STAT_VALID or SSP_FILE_STAT_BUSY or and
  SSP_FILE_STAT_AUTO SSP_FILE_STAT_VALID or =
  m-fgen m-agen @ <> and ;
: m-auto-fail ( -- )  m-aq @ hook-quit !  -1 m-afail !  m-again @ execute ;
: m-autoload ( -- )
  m-fgen m-agen !
  ld-size 0= if exit then
  hook-quit @ m-aq !  ['] m-auto-fail hook-quit !
  base @ >r decimal  ld-auto  r> base !
  m-aq @ hook-quit ! ;
: m-prompt-wait ( -- )                      \ autoload while no command is being typed
  begin
    SSP_FILE_STAT @ SSP_FILE_STAT_AUTO and 0= if exit then
    key? if exit then                       \ else the key wait in `accept` takes over
    m-auto? if cr m-autoload ." ." then
    0 SSP_WDG_PARK_KICK !                   \ what the kernel's key wait does
    1 key-wait !  pause  0 key-wait !
  again ;

\ ---- U : unassemble -----------------------------------------------------------
\ The listing words; the disassembler port and core are defined above (before S).
: m-ubytes ( a len -- )                       \ first 4 bytes, padded to 4 columns
  dup 4 min >r
  r@ 0 do over i + dz@ m-h2 space loop
  4 r@ - 0 max 0 ?do 3 spaces loop
  r> drop 4 > if 43 emit else space then
  space drop ;
: m-unasm ( -- )
  0 m-bad !  m-phys? m-pa !
  m-next@ m-arg-a m-a !
  $10 m-arg $FFFF and m-n !  m-end
  m-bad @ m-n @ 0= or if m-q exit then
  begin m-n @ while
    0 m-dzbad !
    m-a @ m-dlen m-k !
    m-dzbad @ if ." RD ERR" cr m-a @ m-next! exit then
    m-a @ m-a. ." : "
    m-a @ m-k @ m-ubytes
    m-a @ dz-op drop cr
    m-k @ m-a +!  m-a @ m-amask and m-a !
    -1 m-n +!
    m-key? if ." BREAK" cr m-a @ m-next! exit then  pause
  repeat
  m-a @ m-next! ;

\ ---- E : examine ---------------------------------------------------------------
: m-rd-row ( addr k -- f )
  0 do dup i + m-amask and gc@
    0= if 2drop unloop false exit then         \ ( addr b ): drop both; unloop before exit
    m-row i + c!
  loop
  drop true ;
: m-pr-row ( k -- )
  >r
  r@ 0 do m-row i + c@ m-h2 space loop
  16 r@ ?do 3 spaces loop
  space
  r> 0 do m-row i + c@ m-ascii loop ;
: m-examine ( -- )
  0 m-bad !  m-phys? m-pa !
  m-next@ m-arg-a m-a !
  $80 m-arg $FFFF and m-n !  m-end
  m-bad @ if m-q exit then
  begin m-n @ while
    m-n @ 16 min m-k !
    m-a @ m-a. ." : "
    m-a @ m-k @ m-rd-row 0= if ." RD ERR" cr m-a @ m-next! exit then
    m-k @ m-pr-row cr  pause
    m-k @ m-a +!  m-a @ m-amask and m-a !
    m-k @ negate m-n +!
  repeat
  m-a @ m-next! ;

\ ---- D : deposit ----------------------------------------------------------------
\ one prompt; true when the session is over
: m-dep1 ( -- f )
  m-a @ m-a. ." : " m-a @ gc@ if m-h2 else 45 emit 45 emit then space
  m-line-in cr m-spaces
  m-getc 0= if 1 m-a +! false exit then           \ bare CR: leave, advance
  m-getc 46 = if true exit then                   \ .  ends
  m-num 0= if m-q false exit then
  dup $FF u> if drop m-q false exit then
  m-a @ gc! 0= if ." WR ERR" cr true exit then
  1 m-a +! false ;
: m-deposit ( -- )
  0 m-bad !  m-phys? m-pa !
  m-next@ m-arg-a m-a !  m-end
  m-bad @ if m-q exit then
  begin m-dep1  m-a @ m-amask and m-a !  until
  m-a @ m-next! ;

\ ---- R : registers ----------------------------------------------------------------
28 buffer: m-sn                               \ SNAP_REG0..6 and STATUS, taken in one go
0 variable m-sst
: m-r ( n -- addr )  cells m-sn + ;
: m-snap ( -- f )                             \ from a running Z80 too
  z-take dup if
    7 0 do  SSP_SNAP_REG0 i cells + @  i m-r !  loop  SSP_STATUS @ m-sst !
  then  z-give ;
: m-regs ( -- )
  m-snap 0= if ." NOT PARKED" cr exit then
  m-sst @ SSP_STATUS_AT_BOUNDARY and 0= if ." *MID-INSN* " then
  m-sst @ SSP_STATUS_ALT and if ." *EXX* " then
  m-sst @ SSP_STATUS_HALT_N and 0= if ." *HALT* " then
  cr
  ." PC=" 2 m-r 0 m-w
  ." SP=" 1 m-r 16 m-w
  ." AF=" 0 m-r @ dup $FF and m-h2 8 rshift m-h2 space
  ." BC=" 2 m-r 16 m-w
  ." DE=" 3 m-r 0 m-w
  ." HL=" 3 m-r 16 m-w cr
  ." IX=" 4 m-r 0 m-w
  ." IY=" 6 m-r 0 m-w
  ." AF'=" 0 m-r @ 16 rshift dup $FF and m-h2 8 rshift m-h2 space
  ." BC'=" 4 m-r 16 m-w
  ." DE'=" 5 m-r 0 m-w
  ." HL'=" 5 m-r 16 m-w cr
  ." I=" 1 m-r @ m-h2 space
  ." R=" 1 m-r @ 8 rshift m-h2 space
  ." IM=" 6 m-r @ 16 rshift 3 and m-h1 space
  ." IFF=" 6 m-r @ 18 rshift 3 and m-h1 cr ;

\ ---- G : go ---------------------------------------------------------------------
\ m-launch ( a -- ): reset vent + reset-vector JP a, console and park released.
\ Shared by G aaaa and RESET CPU (a=0).
: m-launch ( a -- )
  z-stop drop  0 z-op !  m-bpirq-clr
  SSP_TRAMP_ADDR !
  m-c-arm SSP_CTRL !
  m-c-go  SSP_CTRL !
  1 m-state ! ;
\ R50: with a breakpoint enabled, continue = one step (the hardware suppresses
\ execute matches while a step runs, so the instruction under an execute
\ breakpoint executes once), then release.  A data hit during that step is
\ reported and the Z80 stays parked.  f = go on.
: m-step-over ( -- f )
  m-bp-any? 0= if true exit then
  SSP_STEP_CTL_MODE 2/ SSP_STEP_CTL_MODE and 1 or SSP_STEP_CTL !
  m-stepwait 0= if ." STEP ERR" cr false exit then
  m-bphit? 0= ;
: m-over ( -- f )  1 z-in !  m-step-over  0 z-in ! ;
\ RUN lets the Z80 go and keeps the console; STOP parks it.
: z-run ( -- f )                              \ f = it runs (a step into a breakpoint: no)
  z-op @ if m-over 0= if false exit then  m-bpirq-clr  0 z-op !  z-free then  true ;
: m-runz ( -- )
  0 m-bad !  m-end  m-bad @ if m-q exit then
  z-run if ." Z80 RUNNING" cr then ;
: m-stopz ( -- )
  0 m-bad !  m-end  m-bad @ if m-q exit then
  z-stop if ." STOPPED PC=" SSP_PC_LATCH @ $FFFF and m-h4 cr else ." NOT PARKED" cr then ;
\ Print and drain BEFORE the CTRL writes: once console_own drops the monitor's
\ TX is no longer on the pin (R25/R26).  Register recipe: SSP_STATUS App. A.3 Step 1.
: m-go ( -- )
  m-spaces m-getc 0= if                         \ G : continue, console to the Z80
    z-op @ if
      m-over 0= if exit then
      ." GO" cr col-reset m-drain
      m-bpirq-clr  0 z-op !
    else ." GO" cr col-reset m-drain then       \ it runs already
    m-c-cont SSP_CTRL !
    1 m-state ! exit
  then
  0 m-bad !
  0 m-arg $FFFF and m-a !  m-end                \ G aaaa
  m-bad @ if m-q exit then
  ." GO " m-a @ m-h4 cr col-reset m-drain
  m-a @ m-launch ;

\ ---- RESET : CPU / SYSTEM (R47) ---------------------------------------------------
\ Impactful, so the first word must be spelled out in full and the target is a
\ second word (RESET C / RESET S); bare RESET never defaults.
\  RESET CPU     the Z-80 CPU only: the same reset vent + JP $0000 that G 0 uses.
\                MMU map, peripherals and SDRAM keep their state (it is the CPU's
\                /RESET pin, not the front-panel reset).  Needs the Z-80 parked.
\  RESET SYSTEM  the whole core for ~65 ms (CTRL.SYS_RST_REQ -> MrZ80.sv
\                ssp_sys_reset latch): Z-80, peripherals, MMU, front panel,
\                terminals AND this monitor.  Boot image, mounts and SDRAM contents
\                survive, so the loaded image restarts.  Print and drain FIRST --
\                the monitor is in the reset domain.  If the request is ignored
\                (SSP inactive) the bit is withdrawn after 100 ms and we say so.
: m-rst-cpu ( -- )
  ." CPU RESET" cr col-reset m-drain
  0 m-launch ;
: m-rst-sys ( -- )
  ." SYSTEM RESET" cr col-reset m-drain
  SSP_CTRL @ SSP_CTRL_SYS_RST_REQ or SSP_CTRL !
  SSP_TICK_US @
  begin SSP_TICK_US @ over - 100000 u>= until
  drop
  SSP_CTRL @ SSP_CTRL_SYS_RST_REQ invert and SSP_CTRL !
  col-output ." SYSTEM RESET FAILED" cr ;

\ ---- command matcher (R47) -------------------------------------------------------
\ A command is the first blank-delimited token.  Routine commands keep their
\ one-letter form (E D G R I O M S U P L F H B ?); every command also answers to any
\ unique, case-insensitive prefix of its full name (EX, EXAMINE, PHY, LOG, ...).
\ A token that is exactly one alias letter wins outright.  A token that is no name
\ prefix but starts with an argument command's letter followed only by hex digits
\ is the old glued form (E100, DA00, S10).  More than one prefix match, or a
\ serious command (RESET) not spelled in full, prints the candidates.
\ Command codes: 1 E 2 D 3 G 4 R 5 I 6 O 7 M 8 S 9 U 10 P 11 L 12 F 13 H 14 B 15 BC,
\ 16 PANEL, 17 TRACE (T), 18 RUN, 19 STOP, 20 RESET
\ (>= 20 = serious: must be typed in full).
0 variable m-tok                              \ address of the command token
0 variable m-tl                               \ its length
0 variable m-nc                               \ names it is a prefix of
0 variable m-hit                              \ code / length of the last such name
0 variable m-hitl
0 variable m-ahit                             \ code of an exact one-letter alias
0 variable m-pm                               \ 1: m-try lists matches as it goes
: m-up ( c -- C )  dup 97 >= over 123 < and if 32 - then ;
: m-token ( -- )                              \ blanks, then a run of non-blanks
  m-spaces  m-pos @ m-line + m-tok !  0 m-tl !
  begin m-getc dup 0= 0= swap 32 = 0= and while 1 m-tl +! m-adv repeat ;
: m-pfx? ( a u -- f )                         \ the token is a prefix of the name
  m-tl @ swap u> if drop false exit then
  m-tl @ 0 ?do
    dup i + c@  m-tok @ i + c@ m-up  <> if drop unloop false exit then
  loop
  drop true ;
: m-try ( a u code alias -- )
  m-tl @ 1 = if
    m-tok @ c@ m-up over = if over m-ahit ! then
  then
  drop >r
  2dup m-pfx? if
    1 m-nc +!  r@ m-hit !  dup m-hitl !
    m-pm @ if space 2dup type then
  then
  r> drop 2drop ;
: m-resolve ( -- )
  0 m-nc !  0 m-hit !  0 m-hitl !  0 m-ahit !
  s" EXAMINE"     1 [char] E m-try
  s" DEPOSIT"     2 [char] D m-try
  s" GO"          3 [char] G m-try
  s" REGISTERS"   4 [char] R m-try
  s" INPUT"       5 [char] I m-try
  s" OUTPUT"      6 [char] O m-try
  s" MAP"         7 [char] M m-try
  s" STEP"        8 [char] S m-try
  s" UNASSEMBLE"  9 [char] U m-try
  s" PHYSICAL"   10 [char] P m-try
  s" LOGICAL"    11 [char] L m-try
  s" FORTH"      12 [char] F m-try
  s" HELP"       13 [char] H m-try
  s" BREAK"      14 [char] B m-try
  s" BCLEAR"     15 0        m-try
  s" PANEL"      16 0        m-try
  s" TRACE"      17 [char] T m-try
  s" RUN"        18 0        m-try
  s" STOP"       19 0        m-try
  s" RESET"      20 0        m-try ;
: m-cands ( -- )                              \ ? TOKEN: NAME NAME ...
  ." ? " m-tok @ m-tl @ type ." :"
  1 m-pm !  m-resolve  0 m-pm !  cr ;
: m-hexrest? ( -- f )                         \ token[1..] is hex digits only
  m-tl @ 2 u< if false exit then
  m-tl @ 1 do m-tok @ i + c@ m-digit 0< if unloop false exit then loop
  true ;
: m-glue ( -- code )                          \ E100 / DA00 / S10 / G100 ...
  m-hexrest? 0= if 0 exit then
  m-tok @ c@ m-up
  dup [char] E = if drop 1 exit then
  dup [char] D = if drop 2 exit then
  dup [char] G = if drop 3 exit then
  dup [char] I = if drop 5 exit then
  dup [char] O = if drop 6 exit then
  dup [char] S = if drop 8 exit then
  dup [char] U = if drop 9 exit then
  dup [char] B = if drop 14 exit then
  dup [char] T = if drop 17 exit then
  drop 0 ;
: m-pick ( -- code )                          \ 0 = nothing to run (already answered)
  0 m-pm !  m-resolve
  m-tl @ 1 = if m-tok @ c@ 63 = if 13 exit then then       \ ?
  m-ahit @ if m-ahit @ exit then
  m-nc @ 1 = if
    m-hit @ 20 < if m-hit @ exit then
    m-hitl @ m-tl @ = if m-hit @ exit then                  \ serious: in full
    m-cands 0 exit
  then
  m-nc @ if m-cands 0 exit then
  m-glue dup if m-tok @ m-line - 1+ m-pos ! exit then      \ args follow the letter
  drop m-q 0 ;
: m-rtarget ( -- 1 | 2 | 0 )                  \ RESET's target word
  m-token
  m-tl @ 0= if ." ? RESET: CPU SYSTEM" cr 0 exit then
  s" CPU"    m-pfx? if 1 exit then
  s" SYSTEM" m-pfx? if 2 exit then
  m-q 0 ;
: m-reset ( -- )
  0 m-bad !
  m-rtarget dup 0= if drop exit then
  m-end  m-bad @ if drop m-q exit then
  1 = if m-rst-cpu else m-rst-sys then ;

\ ---- R name value : set a Z80 register (D-48) ----------------------------------------
\ SSP_WR_REG0..6 hold the whole register vector in the SNAP_REG packing; a name is
\ a field of it: word, bit offset, width.  AF / AF' are A and F swapped (REG keeps A
\ in the low byte).
0 variable m-rw                               \ field: word 0..6
0 variable m-rs                               \        bit offset
0 variable m-rwd                              \        width in bits
0 variable m-raf                              \ -1, or AF (0) / AF' (16): A's offset
0 variable m-rv                               \ the value
: m-is? ( a u -- f )  dup m-tl @ = if m-pfx? else 2drop false then ;
: m-rf ( -- word shift width true | false )   \ the field the token names
  s" A"   m-is? if 0  0  8 true exit then
  s" F"   m-is? if 0  8  8 true exit then
  s" A'"  m-is? if 0 16  8 true exit then
  s" F'"  m-is? if 0 24  8 true exit then
  s" I"   m-is? if 1  0  8 true exit then
  s" R"   m-is? if 1  8  8 true exit then
  s" SP"  m-is? if 1 16 16 true exit then
  s" PC"  m-is? if 2  0 16 true exit then
  s" BC"  m-is? if 2 16 16 true exit then
  s" C"   m-is? if 2 16  8 true exit then
  s" B"   m-is? if 2 24  8 true exit then
  s" DE"  m-is? if 3  0 16 true exit then
  s" E"   m-is? if 3  0  8 true exit then
  s" D"   m-is? if 3  8  8 true exit then
  s" HL"  m-is? if 3 16 16 true exit then
  s" L"   m-is? if 3 16  8 true exit then
  s" H"   m-is? if 3 24  8 true exit then
  s" IX"  m-is? if 4  0 16 true exit then
  s" BC'" m-is? if 4 16 16 true exit then
  s" C'"  m-is? if 4 16  8 true exit then
  s" B'"  m-is? if 4 24  8 true exit then
  s" DE'" m-is? if 5  0 16 true exit then
  s" E'"  m-is? if 5  0  8 true exit then
  s" D'"  m-is? if 5  8  8 true exit then
  s" HL'" m-is? if 5 16 16 true exit then
  s" L'"  m-is? if 5 16  8 true exit then
  s" H'"  m-is? if 5 24  8 true exit then
  s" IY"  m-is? if 6  0 16 true exit then
  s" IM"  m-is? if 6 16  2 true exit then
  s" IFF" m-is? if 6 18  2 true exit then
  false ;
: m-rname ( -- f )                            \ m-rw/m-rs/m-rwd or m-raf from the token
  -1 m-raf !
  s" AF"  m-is? if  0 m-raf !  16 m-rwd !  true exit then
  s" AF'" m-is? if 16 m-raf !  16 m-rwd !  true exit then
  m-rf if m-rwd ! m-rs ! m-rw ! true exit then
  false ;
: m-rput ( v word shift width -- )            \ into WR_REG word "word", the rest kept
  1 swap lshift 1-  over lshift  >r
  rot swap lshift r@ and
  swap 2 lshift SSP_WR_REG0 +
  dup @ r> invert and  rot or  swap ! ;
\ WR_REG <- the exact registers.  A park is settled once (one NOP step, PC and R
\ put back); after that, and after every load, REG is exact and a COPY will do.
: m-rsettle ( -- f )
  SSP_REG_CTL @ drop                          \ read-clear a stale ERR
  SSP_REG_CTL @ SSP_REG_CTL_SETTLED and if
    SSP_REG_CTL_COPY SSP_REG_CTL ! true exit
  then
  SSP_REG_CTL_SETTLE SSP_REG_CTL !
  begin SSP_REG_CTL @ dup SSP_REG_CTL_BUSY and while drop repeat
  dup SSP_REG_CTL_ERR and 0=  swap SSP_REG_CTL_SETTLED and 0<> and ;
: m-rset ( -- )                               \ R NAME VALUE
  0 m-bad !
  m-token m-rname 0= if m-q exit then
  m-num 0= if m-q exit then  m-rv !  m-end
  m-bad @ if m-q exit then
  m-rv @  1 m-rwd @ lshift  u< 0= if m-q exit then       \ too wide for it
  s" IM" m-is?  m-rv @ 3 = and if m-q exit then          \ IM 0..2
  m-need-park 0= if exit then
  m-rsettle 0= if ." REG ERR" cr exit then
  m-raf @ 0< if
    m-rv @ m-rw @ m-rs @ m-rwd @ m-rput
  else
    m-rv @ 8 rshift   0 m-raf @      8 m-rput           \ A
    m-rv @ $FF and    0 m-raf @ 8 +  8 m-rput           \ F
  then
  SSP_REG_CTL_LOAD  s" PC" m-is? if SSP_REG_CTL_UNHALT or then  SSP_REG_CTL !
  SSP_REG_CTL @ SSP_REG_CTL_ERR and if ." REG ERR" cr exit then
  m-regs ;
: m-rcmd ( -- )  m-spaces m-getc 0= if m-regs exit then  m-rset ;

\ ---- B / BC : breakpoints (R50, D-42) ---------------------------------------------
\ Slot n = SSP_BP0 + 4n = {X W R EN ADDR[27:0]}.  m-bpl remembers the logical address
\ each slot was set as (-1 = set as physical), for the listing only -- the hardware
\ holds the physical address.  init sets every entry to -1: after an OSD Reset SSP
\ the bridge keeps its slots, the monitor's RAM does not.
16 buffer: m-bpl
: m-bpl! ( v n -- )  cells m-bpl + ! ;
: m-bpl@ ( n -- v )  cells m-bpl + @ ;
\ logical -> physical through the current MMU map (the MAP read-back path)
: m-xlate ( a -- phys true | false )
  dup 14 rshift 3 and >r
  $B0 r@ + m-io@ 0= if r> 2drop false exit then
  $B4 r> + m-io@ 0= if 2drop false exit then
  $3F and 8 lshift or
  14 lshift swap $3FFF and or true ;
: m-xrw? ( -- f )                              \ the token is nothing but X / R / W letters
  m-tl @ 0= if false exit then
  true  m-tl @ 0 do
    m-tok @ i + c@ m-up  dup [char] X = over [char] R = or swap [char] W = or  and
  loop ;
: m-ttype ( -- bits )                          \ the X / R / W letters of the token
  0  m-tl @ 0 do
    m-tok @ i + c@ m-up
    dup [char] X = if drop SSP_BP0_X or else
    dup [char] R = if drop SSP_BP0_R or else
    dup [char] W = if drop SSP_BP0_W or else drop then then then
  loop ;
0 variable m-hx                                \ xt of the hook word B was given (0 = none)
0 variable m-hnf                               \ the word was not found
24 buffer: m-hnm                               \ its name: length, characters
: m-hword ( -- )                               \ the token names the hook word
  m-tl @ 23 u> if 1 m-bad ! 1 m-hnf ! exit then
  m-tok @ m-tl @ find 0= if drop 1 m-bad ! 1 m-hnf ! exit then
  m-hx !
  m-tl @ m-hnm c!
  m-tl @ 0 do  m-tok @ i + c@  m-hnm 1+ i + c!  loop ;
: m-bargs ( -- bits )                          \ after the address:  [type] [word]
  0 m-hx !  0 m-hnf !
  m-token m-tl @ 0= if SSP_BP0_X exit then
  m-xrw? if
    m-ttype  m-token m-tl @ if m-hword then
  else
    SSP_BP0_X  m-hword
  then ;
: m-hset ( -- )                                \ record slot m-k's hook (or clear it)
  m-hx @  m-k @ cells m-bph + !
  m-k @ 24 * m-bphn +  24 0 do  m-hnm i + c@  over i + c!  loop  drop
  SSP_BP_HOOK @  1 m-k @ lshift
  m-hx @ if or else invert and then  SSP_BP_HOOK ! ;
: m-hclr ( n -- )                              \ slot n has no hook
  0 over cells m-bph + !
  1 swap lshift invert SSP_BP_HOOK @ and SSP_BP_HOOK ! ;
: m-hshow ( n -- )                             \ listing: the hook word's name
  dup cells m-bph + @ 0= if drop exit then
  ."   HOOK " 24 * m-bphn + dup c@ swap 1+ swap type ;
: m-bplist1 ( n -- )   \ B1 X-- 1234 -> 0004234   /  B2 -RW PHYS 0012345  /  B3 OFF
  dup ." B" m-h1 space
  dup m-bpreg @  dup SSP_BP0_EN and 0= if 2drop ." OFF" cr exit then
  dup SSP_BP0_X and if 88 else 45 then emit
  dup SSP_BP0_R and if 82 else 45 then emit
  dup SSP_BP0_W and if 87 else 45 then emit space
  over m-bpl@ dup -1 = if drop ." PHYS " else m-h4 ."  -> " then
  SSP_BP0_ADDR and m-h7  dup m-hshow cr drop ;
: m-bplist ( -- )  4 0 do i m-bplist1 loop ;
: m-bset ( -- )        \ B n aaaa [t] [word]
  0 m-bad !
  m-num 0= if m-q exit then  dup 3 u> if drop m-q exit then  m-k !
  m-num 0= if m-q exit then  m-a !
  m-bargs m-n !  m-end
  m-hnf @ if ." ? NO SUCH WORD" cr exit then
  m-bad @ m-n @ 0= or if m-q exit then
  m-phys? if
    m-a @ $0FFFFFFF u> if m-q exit then
    m-a @  -1
  else
    m-a @ $FFFF u> if m-q exit then
    m-a @ m-xlate 0= if ." I/O ERR" cr exit then
    m-a @
  then
  m-k @ m-bpl!
  m-hset                                       \ the hook first: a hit must never see EN without it
  m-n @ or SSP_BP0_EN or  m-k @ m-bpreg !
  m-k @ m-bplist1 ;
: m-break ( -- )       \ B : list ;  B n aaaa [t] : set
  m-spaces m-getc 0= if m-bplist exit then
  m-bset ;
: m-bclear ( -- )      \ BC [n]
  0 m-bad !
  m-spaces m-getc 0= if
    4 0 do 0 i m-bpreg !  i m-hclr loop ." CLEARED" cr exit
  then
  m-num 0= if m-q exit then  dup 3 u> if drop m-q exit then
  m-end  m-bad @ if drop m-q exit then
  0 over m-bpreg !  dup m-hclr  m-bplist1 ;

\ ---- PANEL : the virtual front panel (R51) ------------------------------------------
\ FP_VFRAME0 = toggles S31..S0, FP_VFRAME1 = {levers F1+..F9- at 21:4, PRESS 3, A 2,
\ B 1, ESC 0}, FP_VFRAME2 = signature (reset 0101 = a valid board).  The scanner
\ copies them at the start of each burst; every wait here counts FP_SCAN.FRAMES, so
\ the pacing follows the real scan rate (and the fast one of the simulation lane).
40 constant m-hold                            \ frames: > the 30-frame debounce
4  constant m-estep                           \ frames per encoder quadrature step
0 variable m-f0
0 variable m-t0
: m-h8 ( u -- )  dup 16 rshift m-h4 $FFFF and m-h4 ;
: m-scan ( -- n )  SSP_FP_SCAN @ $FFFF and ;
: m-frames ( n -- )                           \ wait n scan frames (1 s guard)
  m-scan m-f0 !  SSP_TICK_US @ m-t0 !
  begin
    m-scan m-f0 @ - $FFFF and over u>=
    SSP_TICK_US @ m-t0 @ - 1000000 u> or
  until drop ;
: m-vf1@ ( -- x )  SSP_FP_VFRAME1 @ ;
: m-vset ( mask -- )  m-vf1@ or SSP_FP_VFRAME1 ! ;
: m-vclr ( mask -- )  invert m-vf1@ and SSP_FP_VFRAME1 ! ;
: m-von? ( -- f )  SSP_FP_VCTRL @ SSP_FP_VCTRL_EN and 0<> ;
: m-need-von ( -- f )  m-von? dup 0= if ." ? PANEL ON FIRST" cr then ;
: m-pstat ( -- )   \ VIRTUAL ON PRESENT SW=00000000 LEVERS=00000 ENC=00
  ." VIRTUAL " m-von? if ." ON " else ." OFF" then
  SSP_FP_SCAN @ SSP_FP_SCAN_PRESENT and if ."  PRESENT" else ."  ABSENT " then
  ."  SW=" SSP_FP_SW @ m-h8
  ."  LEVERS=" SSP_FP_FN @ dup 16 rshift m-h1 m-h4
  ."  ENC=" SSP_FP_ENC_CNT @ m-h2 cr ;
: m-pon ( -- )
  $50 SSP_FP_VFRAME2 !                        \ signature 0101: a valid board
  m-vf1@ $1 invert and $6 or SSP_FP_VFRAME1 ! \ escape off, encoder at rest
  SSP_FP_VCTRL_EN SSP_FP_VCTRL !
  16 m-frames m-pstat ;                       \ presence takes 8 valid frames
: m-poff ( -- )  0 SSP_FP_VCTRL !  8 m-frames m-pstat ;
: m-psw ( u -- )  SSP_FP_VFRAME0 !  m-hold m-frames ;
: m-fname ( code -- )
  dup  1 = if drop ." EXAMINE" exit then
  dup  2 = if drop ." EXAMINE NEXT" exit then
  dup  3 = if drop ." DEPOSIT" exit then
  dup  4 = if drop ." DEPOSIT NEXT" exit then
  dup  5 = if drop ." PORT READ" exit then
  dup  6 = if drop ." PORT READ NEXT" exit then
  dup  7 = if drop ." PORT WRITE" exit then
  dup  8 = if drop ." PORT WRITE NEXT" exit then
  dup  9 = if drop ." LOAD ADDRESS" exit then
  dup 10 = if drop ." LOAD PORT" exit then
  dup 11 = if drop ." RESET CPU" exit then
  dup 12 = if drop ." RESET SYSTEM" exit then
  dup 13 = if drop ." RUN" exit then
  dup 14 = if drop ." STOP" exit then
  dup 15 = if drop ." STEP" exit then
  dup 16 = if drop ." STEP CYCLE" exit then
  dup 17 = if drop ." MMU EXAMINE" exit then
  dup 18 = if drop ." MMU DEPOSIT" exit then
  dup 19 = if drop ." START AT AR" exit then
  dup 20 = if drop ." ENCODER COMMIT" exit then
  ." CODE " m-h2 ;
: m-evt-wait ( -- evt | 0 )                   \ the engine's next event (0.5 s)
  SSP_TICK_US @
  begin
    SSP_FP_EVT @ dup $E0 and if nip exit then drop   \ DONE / REJECT / ERR
    SSP_TICK_US @ over - 500000 u>
  until drop 0 ;
: m-evt. ( evt -- )
  dup 0= if drop ." NO EVENT" cr exit then
  dup SSP_FP_EVT_CODE and m-fname
  dup SSP_FP_EVT_DONE and if ."  DONE" then
  dup SSP_FP_EVT_REJECT and if ."  REJECTED" then
  SSP_FP_EVT_ERR and if ."  ERROR" then
  ."  AR=" SSP_AR @ m-phys? if m-h7 else m-h4 then
  ."  DR=" SSP_DR @ m-h2  ."  PR=" SSP_PR @ m-h2 cr ;
: m-lever? ( -- line true | false )           \ token F1+ .. F9-: line 0..17
  m-tl @ 3 <> if false exit then
  m-tok @ c@ m-up [char] F <> if false exit then
  m-tok @ 1+ c@ 49 - dup 8 u> if drop false exit then
  2*  m-tok @ 2 + c@
  dup [char] + = if drop true exit then
  [char] - = if 1+ true exit then
  drop false ;
: m-lname ( line -- )  ." F" dup 2/ 1+ m-h1 1 and if 45 else 43 then emit ;
: m-plever ( line -- )                        \ PANEL Fn+ [sw]
  m-k !  0 m-n !
  m-spaces m-getc if m-num 0= if m-q exit then m-a !  1 m-n ! then
  m-end  m-bad @ if m-q exit then
  m-need-von 0= if exit then
  m-n @ if m-a @ m-psw then
  SSP_FP_EVT @ drop                           \ forget an older event
  m-k @ m-lname space  col-reset m-drain      \ RUN may hand the console back
  1 m-k @ 4 + lshift  dup m-vset m-hold m-frames  m-vclr m-hold m-frames
  m-console? 0= if 1 m-state ! exit then      \ the Z80 has it: as after G
  col-output m-evt-wait m-evt. ;
: m-detent ( cw -- )                          \ A = $4, B = $2, rest = both high
  if   $4 m-vclr m-estep m-frames  $2 m-vclr m-estep m-frames
       $4 m-vset m-estep m-frames  $2 m-vset m-estep m-frames
  else $2 m-vclr m-estep m-frames  $4 m-vclr m-estep m-frames
       $2 m-vset m-estep m-frames  $4 m-vset m-estep m-frames
  then ;
: m-penc ( -- )                               \ PANEL ENC [+|-][n]
  m-spaces 1
  m-getc [char] - = if drop 0 m-adv else m-getc [char] + = if m-adv then then
  m-k !  1 m-arg m-n !  m-end
  m-bad @ m-n @ $FF u> or if m-q exit then
  m-need-von 0= if exit then
  m-n @ 0 ?do m-k @ m-detent loop
  ." ENC=" SSP_FP_ENC_CNT @ m-h2 cr ;
: m-ppush ( -- )                              \ PANEL PUSH
  m-end  m-bad @ if m-q exit then
  m-need-von 0= if exit then
  SSP_FP_ENC_STAT @ drop                      \ clear the sticky event bits
  $8 m-vset m-hold m-frames  $8 m-vclr m-hold m-frames
  SSP_FP_ENC_STAT @
  dup SSP_FP_ENC_STAT_COMMIT_EVT and if ." COMMIT " dup $FF and m-h2 then
  SSP_FP_ENC_STAT_DBL_ZERO_EVT and if ." ZERO" then
  ."  ENC=" SSP_FP_ENC_CNT @ m-h2 cr ;
: m-pesc ( -- )                               \ PANEL ESC
  m-end  m-bad @ if m-q exit then
  m-need-von 0= if exit then
  ." ESCAPE: MONITOR OFF FOR ~2 S" cr col-reset m-drain
  1 m-vset                                    \ the hardware clears it (dead-man)
  SSP_TICK_US @
  begin SSP_TICK_US @ over - 4000000 u>  m-vf1@ 1 and 0=  or until drop
  SSP_TICK_US @                               \ then the Z80 re-parks
  begin SSP_TICK_US @ over - 1000000 u>  m-console?  or until drop
  m-console? 0= if 1 m-state ! exit then
  col-output ." ESCAPE OFF" cr ;
: m-is? ( a u -- f )  dup m-tl @ = if m-pfx? else 2drop false then ;
: m-pname? ( -- line true | false )           \ a lever by its function's name
  s" EXAMINE" m-is? if  0 true exit then      \ F1+
  s" EXNEXT"  m-is? if  1 true exit then      \ F1-
  s" DEPOSIT" m-is? if  2 true exit then      \ F2+
  s" DEPNEXT" m-is? if  3 true exit then      \ F2-
  s" INPUT"   m-is? if  4 true exit then      \ F3+ PORT READ
  s" INNEXT"  m-is? if  5 true exit then      \ F3- PORT READ NEXT
  s" OUTPUT"  m-is? if  6 true exit then      \ F4+ PORT WRITE
  s" OUTNEXT" m-is? if  7 true exit then      \ F4- PORT WRITE NEXT
  s" ADDRESS" m-is? if  8 true exit then      \ F5+ LOAD ADDRESS
  s" PORT"    m-is? if  9 true exit then      \ F5- LOAD PORT
  s" RUN"     m-is? if 12 true exit then      \ F7+
  s" STOP"    m-is? if 13 true exit then      \ F7-
  s" STEP"    m-is? if 14 true exit then      \ F8+
  s" STEPCYC" m-is? if 15 true exit then      \ F8- STEP CYCLE
  s" MMUEX"   m-is? if 16 true exit then      \ F9+ MMU EXAMINE
  s" MMUDEP"  m-is? if 17 true exit then      \ F9- MMU DEPOSIT
  false ;
: m-panel ( -- )
  0 m-bad !
  m-token m-tl @ 0= if m-pstat exit then
  m-lever? if m-plever exit then
  m-pname? if m-plever exit then
  s" RESET" m-is? if                          \ RESET CPU = F6+, RESET SYSTEM = F6-
    m-rtarget dup 0= if drop exit then 9 + m-plever exit
  then
  s" ON"   m-is? if m-end m-bad @ if m-q exit then m-pon  exit then
  s" OFF"  m-is? if m-end m-bad @ if m-q exit then m-poff exit then
  s" SW"   m-is? if
    m-num 0= if m-q exit then m-end m-bad @ if drop m-q exit then
    m-need-von 0= if drop exit then
    m-psw m-pstat exit
  then
  s" ENC"  m-is? if m-penc  exit then
  s" PUSH" m-is? if m-ppush exit then
  s" ESC"  m-is? if m-pesc  exit then
  m-q ;

\ ---- T : the instruction history (ssp_hist) ------------------------------------------
\ HIST_IDX picks an entry (0 = newest); HIST_ENT0 = {FRAME 29:28, PHYS 27:0}, HIST_ENT1 =
\ REP.  logical = {FRAME, PHYS[13:0]}: the MMU only remaps A15:A14 into a 14-bit page.
\ Recording is stopped while the list is read (HIST_CTL.EN), so nothing moves under it.
$10 constant m-tdef                           \ entries shown by a bare T
0 variable m-hi                               \ the entry being shown
0 variable m-hp                               \ its physical / logical address, repeat count
0 variable m-hl
0 variable m-hr
0 variable m-tn
0 variable m-tmd                              \ MD, restored after the listing
0 variable m-ten                              \ HIST_CTL.EN, restored likewise
0 variable m-treg                             \ T R: show the registers
0 variable hist-busy                          \ somebody holds the history still
: m-hcount ( -- n )  SSP_HIST_STAT @ SSP_HIST_STAT_COUNT and ;
: m-hstate ( -- )   \ HISTORY ON  ENTRIES=0123 OF 1000
  ." HISTORY "
  SSP_HIST_CTL @ SSP_HIST_CTL_EN and if ." ON  " else ." OFF " then
  ." ENTRIES=" m-hcount m-h4  ."  OF "  1 SSP_HIST_STAT @ SSP_HIST_STAT_LOG2DEPTH and
  16 rshift lshift m-h4
  ."  REGS=" SSP_HIST_STAT @ SSP_HIST_STAT_LOG2RDEPTH and 21 rshift
  dup if 1 swap lshift then m-h4 cr ;
: m-hload ( i -- )
  SSP_HIST_IDX !  SSP_HIST_IDX @ drop         \ the entry follows the index a clock later
  SSP_HIST_ENT0 @  dup SSP_HIST_ENT0_PHYS and m-hp !
  28 rshift 3 and 14 lshift  m-hp @ $3FFF and or  m-hl !
  SSP_HIST_ENT1 @ $3FF and m-hr ! ;
\ Where the instruction's bytes can be read now: its physical address if that is in
\ SDRAM (right whatever the map is today), else (block RAM, which PHY cannot reach)
\ its logical address if the map still sends it to the same physical address.
: m-hsrc ( -- addr true | false )
  m-hp @ $8000000 u< if  1 m-pa !  1 SSP_MD !  m-hp @ true exit then
  m-hl @ m-xlate 0= if false exit then
  m-hp @ = 0= if false exit then
  0 m-pa !  0 SSP_MD !  m-hl @ true ;
: m-hdis ( -- )
  m-hsrc 0= if ." (NOT MAPPED NOW)" exit then
  m-a !  0 m-dzbad !
  m-a @ m-dlen m-k !
  m-dzbad @ if ." RD ERR" exit then
  m-a @ m-k @ m-ubytes  m-a @ dz-op drop ;
: m-hregs ( -- )                              \ the registers line of the entry just loaded
  SSP_HIST_ENT1 @ SSP_HIST_ENT1_REGS and 0= if exit then
  ."      A=" SSP_HIST_ENT2 @ dup 24 rshift m-h2
  ."  F=" dup 16 rshift m-h2
  ."  BC=" $FFFF and m-h4
  ."  DE=" SSP_HIST_ENT3 @ dup 16 rshift m-h4
  ."  HL=" $FFFF and m-h4
  ."  SP=" SSP_HIST_ENT4 @ dup 16 rshift m-h4
  ."  IX=" $FFFF and m-h4
  ."  IY=" SSP_HIST_ENT5 @ $FFFF and m-h4 cr ;
: m-hline ( i -- )
  dup m-hi !  m-hload
  m-hi @ m-h4 space  m-hl @ m-h4 space  m-hp @ m-h7 space space
  m-hdis
  m-hr @ 1 > if ."   X" m-hr @ . then cr
  m-treg @ if m-hregs then ;
: m-tlist ( n -- )                            \ the n newest, oldest first
  m-tn !
  begin hist-busy @ while pause repeat  1 hist-busy !
  SSP_MD @ m-tmd !  SSP_HIST_CTL @ SSP_HIST_CTL_EN and m-ten !
  0 SSP_HIST_CTL !                            \ freeze while reading
  begin m-tn @ while
    -1 m-tn +!  m-tn @ m-hline
    m-key? if ." BREAK" cr 0 m-tn ! then  pause
  repeat
  m-ten @ SSP_HIST_CTL !  m-tmd @ SSP_MD !  0 hist-busy ! ;
: m-trace ( -- )                              \ T [n] | T CLEAR | T ON | T OFF
  0 m-bad !
  m-pos @  m-token
  s" CLEAR" m-is? if
    drop m-end m-bad @ if m-q exit then
    SSP_HIST_CTL @ SSP_HIST_CTL_EN and SSP_HIST_CTL_CLR or SSP_HIST_CTL !
    m-hstate exit then
  s" ON"    m-is? if
    drop m-end m-bad @ if m-q exit then
    SSP_HIST_CTL_EN SSP_HIST_CTL !  m-hstate exit then
  s" OFF"   m-is? if
    drop m-end m-bad @ if m-q exit then
    0 SSP_HIST_CTL !  m-hstate exit then
  m-pos !                                     \ not a word: read a count
  m-tdef m-arg m-n !
  0 m-treg !  m-spaces m-getc m-up [char] R = if
    m-pos @ if m-pos @ 1- m-line + c@ m-digit 0< 0= if 1 m-bad ! then then   \ 2R is not 2 R
    m-adv 1 m-treg !
  then
  m-end
  m-bad @ m-n @ 0= or if m-q exit then
  m-hcount dup 0= if drop ." HISTORY EMPTY" cr exit then
  m-n @ min m-tlist ;

\ ---- the service task ----------------------------------------------------------------
\ It runs beside the prompt, the Forth REPL and anything else that calls PAUSE (the waits
\ for a key and for the transmitter do), and deals with what the hardware reports:
\   a breakpoint   the hooked slots' words run here, in this task; then the Z80 goes on (an
\                  execute hit is stepped over first: the hardware suppresses execute
\                  matches during a step), or stays parked for the operator
\   the escape     the Z80 stays parked
\   Enter SSP Monitor   the hardware parks the Z80.  On the video terminal it is let go at
\                  once -- the serial port is still its own -- and on the serial port it
\                  stays parked, as for the escape
\ and tells the operator, if the console is waiting for a key.  The park watchdog is kicked
\ once per round, so a hook word may take up to ~0.4 s.
0 variable m-hh
0 variable z-rep                              \ a hit to report
0 variable m-herr                             \ a step went wrong
0 variable z-cnt                              \ rounds of the service task
0 variable z-note                             \ the operator came in by another way
0 variable m-mon                              \ the monitor's prompt is showing
: z-halt ( -- )                               \ stay parked, for the operator
  1 z-op !  SSP_CTRL @ SSP_CTRL_CONSOLE_OWN or SSP_CTRL ! ;
: z-slots ( hit -- hit' )                     \ without the slots cleared since (BC)
  4 0 do  i m-bpreg @ SSP_BP0_EN and 0= if 1 i lshift invert and then  loop ;
: z-hit ( -- done? )                          \ one hit
  0 SSP_WDG_PARK_KICK !  m-bpirq-clr
  SSP_BP_HIT @ $7F and z-slots m-hh !
  m-hh @ $F and 0= if true exit then
  0 m-hstop !
  m-hh @ m-hooks  m-hstop @ if drop m-hh @ then    \ BP-STOP: report all of it, else the rest
  dup $F and if z-rep !  z-halt true exit then  drop
  z-op @  m-hh @ SSP_BP_HIT_X and 0=  or if true exit then
  SSP_STEP_CTL_MODE 2/ SSP_STEP_CTL_MODE and 1 or SSP_STEP_CTL !
  m-stepwait if false else 1 m-herr !  z-halt true then ;
: z-bp ( -- )
  m-parked? 0= if m-bpirq-clr exit then
  z-take drop  begin z-hit until  z-give ;
: z-serve ( -- )
  1 z-cnt +!
  z-in @ if exit then  1 z-in !
  SSP_IRQ_PENDING @ SSP_IRQ_PENDING_ESC and if
    SSP_IRQ_PENDING_ESC SSP_IRQ_PENDING !  z-hold z-halt  1 z-note !
  then
  m-bpirq? if z-bp then
  SSP_CTRL @ SSP_CTRL_Z_BUSRQ_N and if
    z-op @ z-ev? or 0= if                     \ nobody we know: the OSD's Enter SSP Monitor
      SSP_CONN_ROUTE @ SSP_CONN_ROUTE_OUT_HDMI and if z-free else 1 z-op ! then
      1 z-note !
    then
    0 SSP_WDG_PARK_KICK !
  else 0 z-op ! then                          \ the panel's RUN
  0 z-in ! ;
: z-events. ( -- )                            \ what there is to report
  m-herr @ if 0 m-herr ! ." HOOK STEP ERR" cr then
  z-rep @ ?dup if 0 z-rep ! m-bpreport then ;
: m-banner ( -- )
  0 z-note !
  col-output cr ." MrZ80 SSP MONITOR  ? = HELP" cr
  z-op @ 0= if ." Z80 RUNNING (STOP PARKS IT)" cr then ;
: z-tell ( -- )
  key-wait @ 0=  m-console? 0=  or if exit then
  z-rep @ m-herr @ or z-note @ or 0= if exit then
  z-note @ if m-banner else col-output cr then
  z-events.
  m-mon @ if ." ." col-input else col-reset then ;
task: z-task
: z-sync ( -- )                               \ until the service task has looked at everything
  z-cnt @ begin pause z-cnt @ over - 2 u< 0= until drop ;
: z-start ( -- )  z-task activate  begin z-serve z-tell pause again ;
\ `quit` resets the stacks to the console task's.  In another task that means: drop the task,
\ go on as the console.
: z-quit ( -- )
  up @ boot-task <> if
    up @ z-task = if m-hh @ z-rep !  z-halt then       \ in a hook: stop there
    false up @ cell+ !  boot-task up !  true boot-task cell+ !
    0 z-n !  0 z-in !  0 hist-busy !  z-start  ." TASK STOPPED" cr
  then (quit) ;

\ ---- command loop -----------------------------------------------------------------
: m-help ( -- )
  ." E [AAAA [N]]  EXAMINE" cr
  ." D [AAAA]      DEPOSIT: HEX=SET  CR=SKIP  .=END" cr
  ." G [AAAA]      GO (NO ADDRESS = CONTINUE)" cr
  ." RUN / STOP   LET THE Z80 RUN AND STAY HERE / PARK IT" cr
  ." R [NAME VAL]  REGISTERS: SHOW / SET ONE (A F BC DE HL IX IY SP PC I R IM IFF;" cr
  ."               B C D E H L; ' = SHADOW SET: AF' HL' ...)" cr
  ." I AAAA       INPUT: READ Z80 I/O PORT" cr
  ." O AAAA DD    OUTPUT: WRITE Z80 I/O PORT" cr
  ." MAP          MMU FRAMES: LOGICAL -> PHYSICAL" cr
  ." S [N]        STEP N, SHOWING EACH NEXT INSN (INT OFF; CR=REPEAT, KEY=BREAK)" cr
  ." U [AAAA [N]]  UNASSEMBLE N INSTRUCTIONS (DEFAULT 10)" cr
  ." PHY / LOG    E/D ADDRESS MODE: PHYSICAL (SDRAM) / LOGICAL" cr
  ." RESET CPU    RESET THE Z80 ONLY (MMU, I/O, MEMORY KEEP STATE)" cr
  ." RESET SYSTEM RESET THE WHOLE CORE, MONITOR TOO (MEMORY KEEPS STATE)" cr
  ." B [N AAAA [T] [WORD]] BREAKPOINTS: LIST / SET SLOT N, T = X R W (DEFAULT X)" cr
  ."               WORD = HOOK ( N TYPE PADDR PC BY -- ) RUN ON A HIT, Z80 KEEPS GOING" cr
  ." BC [N]       CLEAR BREAKPOINT N (NO N = ALL)" cr
  ." T [N] [R]     HISTORY: THE LAST N (HEX, DEFAULT 10) INSTRUCTIONS RUN, OLDEST FIRST" cr
  ."               R = ALSO THE REGISTERS AT EACH INSTRUCTION'S START (NEWEST ONLY)" cr
  ." T CLEAR|ON|OFF  EMPTY THE HISTORY / STOP / RESUME RECORDING" cr
  ." PANEL [ON|OFF]  VIRTUAL FRONT PANEL: STATUS / PLUG IN / TAKE OUT" cr
  ." PANEL SW XXXXXXXX  SET THE TOGGLES S31..S0" cr
  ." PANEL FN+ / FN- [XXXXXXXX]  FLICK LEVER N (1-9), OPTIONALLY SET SW FIRST" cr
  ." PANEL NAME [XXXXXXXX]  A LEVER BY NAME, SAME AS ITS FN+ / FN-:" cr
  ."   EXAMINE EXNEXT DEPOSIT DEPNEXT  F1+ F1- F2+ F2-" cr
  ."   INPUT INNEXT OUTPUT OUTNEXT     F3+ F3- F4+ F4-" cr
  ."   ADDRESS PORT  RESET CPU|SYSTEM  F5+ F5- F6+ F6-" cr
  ."   RUN STOP STEP STEPCYC MMUEX MMUDEP  F7+ F7- F8+ F8- F9+ F9-" cr
  ." PANEL ENC [+|-][N] / PUSH / ESC  TURN / PRESS THE ENCODER, ESCAPE ~2 S" cr
  ." F             FORTH" cr
  ." ANY UNIQUE PREFIX OF A COMMAND NAME WORKS; RESET IS SPELLED OUT" cr ;
: m-run ( code -- )
  dup 1 = if drop m-examine exit then
  dup 2 = if drop m-deposit exit then
  dup 3 = if drop m-go exit then
  dup 4 = if drop m-rcmd exit then
  dup 5 = if drop m-port-r exit then
  dup 6 = if drop m-port-w exit then
  dup 7 = if drop m-map exit then
  dup 8 = if drop m-step exit then
  dup 9 = if drop m-unasm exit then
  dup 10 = if drop m-phy exit then
  dup 11 = if drop m-log exit then
  dup 12 = if drop 2 m-state ! exit then
  dup 13 = if drop m-help exit then
  dup 14 = if drop m-break exit then
  dup 15 = if drop m-bclear exit then
  dup 16 = if drop m-panel exit then
  dup 17 = if drop m-trace exit then
  dup 18 = if drop m-runz exit then
  dup 19 = if drop m-stopz exit then
  dup 20 = if drop m-reset exit then
  drop ;
: m-cmd ( -- )
  m-spaces m-getc 0= if m-repeat exit then         \ bare CR: repeat S
  m-token  m-pick
  dup 8 <> if 0 m-stepn ! then                     \ any other command forgets S
  m-run ;

: mon ( -- )
  begin
    begin m-console? 0= while                 \ the Z80 has the console, until somebody comes in
      m-auto? if m-autoload then  pause
    repeat
    z-sync                                    \ the service task has seen why
    m-banner
    m-afail @ if 0 m-afail ! ." AUTOLOAD FAILED (0 LOADT SHOWS WHY)" cr then
    z-events.
    0 m-state !  1 m-mon !
    begin ." ." m-prompt-wait m-line-in
          cr m-cmd
          m-state @ until
    0 m-mon !
    m-state @ 2 = if col-reset ." FORTH  (TYPE MON TO RETURN TO THE MONITOR)" cr exit then
  again ;

: init ( -- )  0 m-next !  0 m-nextp !  m-dis-reg
  4 0 do -1 i m-bpl! loop                     \ R50: listing shadow (RAM)
  0 SSP_BP_HOOK !  4 0 do 0 i cells m-bph + ! loop   \ the hook table is RAM: after a
  0 m-hstop !  0 m-hafter !                          \ Reset SSP every slot is interactive again
  ['] mon m-again !  ['] z-quit hook-quit !
  z-start multitask
  mon ;
