; ============================================================================
; sim_unused_io.asm - payload for sim/tb_sdram_perf.vhd (-gBIN=..., EXPECT_SUM=0).
;
; Checks that a read from an I/O port that no peripheral decodes returns 0FFh
; (floating, pulled-up data bus) instead of stale memory data. The MMU
; translates the CPU address on I/O cycles as well, so with the high address
; byte (B in IN A,(C)) selecting a frame that maps to block RAM or SDRAM, an
; unqualified memory leg in the cpuDataIn mux used to answer the port read
; (observed: 78h).
;
;   1. maps frame 1 to SDRAM page 1 and fills 4000h-40FFh with 78h,
;   2. for B in {40h (SDRAM page 1), 00h (block RAM), 80h, 0C0h (SDRAM)}:
;      primes the SDRAM read data register with a read of 78h, then
;      IN A,(C) for every port C that nothing decodes (see skip list), and
;      counts the reads that do not return 0FFh,
;   3. stores the error count at RESULT (expect 0) and 0AAh at DONE_FLAG.
;
; Decoded ports skipped: 0E-0F Dazzler (R48), 18-1F joysticks, 50-51 PSG 1, 60 and 68 PSG 2,
; 70-71 RTC, 80-85 terminal and serial ports, 88-8F SD, 90-97 HPS block device, A0-A7 front panel,
; A8-AF title line indicators, B0-BF MMU, C0-CF benchmark timers, D0-D7 interval timer, D8 CPU speed, D9 performance counters, DA-DB floating point unit, DC-DF bitmap graphics, F8-FF front-panel
; sense ports (R50: reads; FF is also the latch, write-only).
;
; Build: tools/z80asm.sh -o /tmp/sim_unused_io sim/sim_unused_io.asm
; ============================================================================

                .z80
                aseg
                org     0000h

MMU_F1          equ     0B1h            ; frame 1 mapping, bits 7:0
MMU_F1H         equ     0B5h            ; frame 1 mapping, bits 15:8
RESULT          equ     0900h
DONE_FLAG       equ     0908h
STACK           equ     0A00h

start:          ld      sp,STACK
                ld      a,1             ; frame 1 -> SDRAM page 1
                out     (MMU_F1),a
                xor     a
                out     (MMU_F1H),a
                ld      hl,4000h        ; fill 4000h-40FFh with 78h
                ld      (hl),78h
                ld      de,4001h
                ld      bc,00FFh
                ldir

                ld      d,0             ; D = error count
                ld      e,4             ; E = number of B values left
                ld      hl,btab
nextb:          ld      a,(4000h)       ; prime SDRAM read data (78h)
                ld      b,(hl)
                inc     hl
                ld      c,0
nextc:          ld      a,c
                cp      0Eh
                jr      c,test          ; 00-0D
                cp      10h
                jr      c,skip          ; 0E-0F Dazzler
                cp      18h
                jr      c,test          ; 10-17
                cp      20h
                jr      c,skip          ; 18-1F joysticks
                cp      50h
                jr      c,test          ; 20-4F
                cp      52h
                jr      c,skip          ; 50-51 PSG 1
                cp      60h
                jr      z,skip          ; 60 PSG 2 DATA
                cp      68h
                jr      z,skip          ; 68 PSG 2 SELECT
                cp      70h
                jr      c,test          ; 52-6F (except 60, 68)
                cp      72h
                jr      c,skip          ; 70-71 RTC
                cp      80h
                jr      c,test          ; 72-7F
                cp      86h
                jr      c,skip          ; 80-85
                cp      88h
                jr      c,test          ; 86-87
                cp      90h
                jr      c,skip          ; 88-8F
                cp      9Ah
                jr      c,skip          ; 90-97 HPS block device, 98-99 TMS9918A
                cp      0A0h
                jr      c,test          ; 9A-9F
                cp      0D0h
                jr      c,skip          ; A0-CF
                cp      0E0h
                jr      c,skip          ; D0-D7 interval timer + tick latch, D8 CPU speed, D9 counters,
                                        ; DA-DB floating point unit, DC-DF bitmap graphics
                cp      0F8h
                jr      nc,skip         ; F8-FF panel sense ports (R50)
test:           in      a,(c)
                inc     a               ; 0FFh -> 0
                jr      z,skip
                ld      a,d             ; not 0FFh: count an error (saturating)
                inc     a
                jr      z,skip
                inc     d
skip:           inc     c
                jr      nz,nextc
                dec     e
                jr      nz,nextb

                ld      a,d
                ld      (RESULT),a
                ld      a,0AAh
                ld      (DONE_FLAG),a
fin:            jr      fin

btab:           db      40h,00h,80h,0C0h

                end
