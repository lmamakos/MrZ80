\ z80class.fs -- what kind of work a Z80 instruction does, from its first
\ four bytes.  No hardware access; checked against the disassembler by
\ ssp/fw/apps/profile_check.py.  Included by profile.fs.
\
\ Z80-CLASS ( u -- c )  u = the bytes, first one in the low 8 bits.
\ c = group (bits 4-0) + 64 if it reads data memory + 128 if it writes it.
\ The stack traffic of calls, returns, PUSH, POP and EX (SP) is not marked:
\ those groups imply it.  Groups:
\    1 call, RST        7 PUSH, POP, EX (SP)    13 rotate, shift, bit
\    2 conditional call 8 load from memory      14 block move, search
\    3 return           9 store to memory       15 input, output
\    4 conditional ret 10 register load, EX     16 CPU control, NOP
\    5 jump            11 arithmetic, compare   17 the custom Forth opcodes
\    6 conditional jump, DJNZ       12 logic         (0 is left for "unknown")

: zc-y ( op -- y )  3 rshift 7 and ;
: zc-z ( op -- z )  7 and ;
: zc-alu ( op -- g )  zc-y dup 3 > swap 7 < and if 12 else 11 then ;

: zc-cb ( op mem? -- c )                  \ after CB; mem?: DD CB d op, FD CB d op
  over zc-z 6 = or
  if 6 rshift 1 = if 64 else 192 then else drop 0 then 13 or ;

: zc-ed1 ( op -- c )                      \ ED 40..7F
  dup zc-z case
    0 of drop 15 endof
    1 of drop 15 endof
    2 of drop 11 endof
    3 of 8 and if 72 else 137 then endof
    4 of drop 11 endof
    5 of drop 3 endof
    6 of drop 16 endof
    swap zc-y dup 4 < if drop 10 else 6 < if 205 else 16 then then swap
  endcase ;
: zc-ed2 ( op -- c )                      \ ED A0..BF with z < 4
  zc-z case 0 of 206 endof  1 of 78 endof  2 of 143 endof  79 swap endcase ;
: zc-ed ( op -- c )
  dup $90 = if drop 209 exit then         \ F_ENTER
  dup $91 = over $92 = or if drop 81 exit then   \ F_DOVAR, F_NEXT
  dup $C0 > over $E6 < and  over $B and 1 = and   \ PUSHIX, POPIX
  if drop 17 exit then
  dup 6 rshift 1 = if zc-ed1 exit then
  dup $E4 and $A0 = if zc-ed2 exit then
  drop 16 ;

: zc-0 ( op -- c )                        \ 00..3F
  dup zc-z case
    0 of zc-y case 0 of 16 endof  1 of 10 endof  2 of 6 endof  3 of 5 endof
           6 swap endcase endof
    1 of 8 and if 11 else 10 then endof
    2 of 8 and if 72 else 137 then endof
    3 of drop 11 endof
    6 of $36 = if 137 else 10 then endof
    7 of zc-y case 4 of 11 endof  5 of 12 endof  6 of 16 endof  7 of 16 endof
           13 swap endcase endof
    swap zc-y 6 = if 203 else 11 then swap   \ INC, DEC
  endcase ;
: zc-1 ( op -- c )                        \ 40..7F
  dup $76 = if drop 16 exit then
  dup zc-y 6 = if drop 137 exit then
  zc-z 6 = if 72 else 10 then ;
: zc-2 ( op -- c )  dup zc-alu swap zc-z 6 = if 64 or then ;    \ 80..BF
: zc-3 ( op -- c )                        \ C0..FF but the prefixes
  dup zc-z case
    0 of drop 4 endof
    1 of dup 8 and 0= if drop 7 else
           zc-y case 1 of 3 endof  5 of 5 endof  10 swap endcase then endof
    2 of drop 6 endof
    3 of zc-y case 0 of 5 endof  2 of 15 endof  3 of 15 endof  4 of 7 endof
           5 of 10 endof  16 swap endcase endof
    4 of drop 2 endof
    5 of 8 and if 1 else 7 then endof
    6 of zc-alu endof
    swap drop 1 swap
  endcase ;
: zc-main ( op -- c )
  dup 6 rshift case
    0 of zc-0 endof  1 of zc-1 endof  2 of zc-2 endof
    swap zc-3 swap
  endcase ;
: z80-class ( u -- c )
  0 >r
  begin dup $DF and $DD = while 8 rshift  r> drop 1 >r repeat
  dup $FF and $CB = if
    8 rshift  r@ if 8 rshift then  $FF and  r> zc-cb exit
  then
  r> drop
  dup $FF and $ED = if 8 rshift $FF and zc-ed exit then
  $FF and zc-main ;
