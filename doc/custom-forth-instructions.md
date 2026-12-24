---
date: 2026-10-29 12:00:00 UTC-04:00
description: 'Custom Z80 instructions for the CamelFORTH inner interpreter on MrZ80: F_NEXT (ED 92), PUSHIX and POPIX, and the F_ENTER/F_DOVAR code fields — design, VHDL, and measured results'
order: 20
slug: custom-forth-instructions
tags: 'mrz80, z80, forth, romwbw, mister, fpga'
title: 'Custom Z80 Instructions for the FORTH Inner Interpreter'
type: text
---

# Custom Z80 Instructions for the FORTH Inner Interpreter

The "MrZ80" is a MiSTer FPGA core that implements a Z80-based
single-board computer — 64 KB of block RAM, 128 MB of SDRAM behind a
small MMU, and a boot flow that can run CP/M, or our port of **Camel
Forth** as a monitor.

Why this fascination with FORTH?  It's a great environment for
interactively exploring and debugging hardware.  FORTH is pretty
compact, and more importantly, extensible at runtime.  The usage
contemplated is using FORTH as a replacement for a ROM monitor; but
this monitor can be easily extended while _using_ it in a debugging
session.  Dumping memory, poking at hardware peripherals, and
incrementally extending and expanding the interactions in real time.
And perhaps just as important, FORTH has it's own elegance in design.
Very powerfully and flexible, like a chainsaw with no guards, it won't
get in your way or prevent you from doing questionable/stupid things.

One of the recent changes to the FPGA Z80 core is a set of **custom
Z80 instructions** aimed squarely at FORTH's interpreter overhead.
The first was a single instruction for the `NEXT` primitive - the
heart of FORTH's direct-threaded interpreter - absorbing a
seven-instruction sequence into one opcode.  Profiling after that
pointed at the next bottleneck, the return stack used by every
colon-definition call and return, which led to a second pair of
instructions, `PUSHIX` and `POPIX`.  This post describes both.

## Measuring in T-states

The measurements in this post are mostly given in **T-states**.  A
T-state ("timing state") is one period of the CPU clock, the smallest
unit of time in which a Z80 does anything.  At 10 MHz one T-state is
100 ns, and 10 T-states are one microsecond.

> **The CPU has become faster since.** Unless another speed is given,
> the times and benchmark results in this post were taken with the CPU
> at 10 MHz, the only speed MrZ80 had then. It now runs at 25 MHz unless
> 16.7 or 10 MHz is selected (**CPU Speed** in the OSD), so programs
> finish sooner than the times given here: the Life benchmark below runs
> about 2.5 times as fast at 25 MHz. Counts in T-states are the same at
> every speed. The percentages compare two kernels at the same speed and
> should hold approximately at the others, but they have not been
> measured again.

The T-states an instruction takes come from the steps it performs:
fetching each opcode byte (normally 4 T-states), reading or writing each
byte of memory (normally 3), and sometimes a few more for internal work.
Slow memory can add wait states on top; the counts here are without
them.  For example:

| Instruction | What it does | T-states | Time at 10 MHz |
|---|---|---:|---:|
| `inc hl` | 1 opcode fetch, plus 2 T-states of 16-bit arithmetic | 6 | 0.6 us |
| `ld e,(hl)` | 1 opcode fetch, 1 memory read | 7 | 0.7 us |
| `ld e,(ix+0)` | 2 opcode fetches, 1 displacement read, 5 T-states to add it to `IX`, 1 memory read | 19 | 1.9 us |

Adding up the T-states of a sequence gives its running time, and fewer
is faster.  T-states are the useful unit here because they do not
depend on the clock speed: a sequence that drops from 38 T-states to 14
is 2.7 times as fast at any clock speed.  Listings and tables below
shorten "14 T-states" to "14 T".

## Why `NEXT`

Camel Forth is a classic direct-threaded system.  Every word in the
dictionary ends with a short stub whose job is to fetch the address of
the *next* word in the thread, advance the interpreter pointer, and
jump to the new word.  That stub is the `NEXT` macro, and it executes
**once per word step** - so for any non-trivial program, a large
fraction of the CPU's time and a large fraction of the dictionary's
byte count is spent on exactly this code.

The Z80 register allocation in the Camel Forth port is:

| Register | Role |
|----------|------|
| `BC`     | TOS - top of the parameter stack |
| `HL`     | W - volatile working register |
| `DE`     | IP - interpreter pointer |
| `SP`     | PSP - parameter stack pointer |
| `IX`     | RSP - return stack pointer |
| `IY`     | UP - user-area pointer |

`HL` is the register that does the most flexible memory addressing on the
Z80, so it is kept free as the general working register; the interpreter
pointer lives in `DE` and the parameter stack top in `BC`.  That allocation
dictates the shape of the standard `NEXT` implementation.

## The standard implementation

Here is the stock macro, inlined at the end of every code word:

```asm
; entry: DE = IP, HL = W
ex de,hl    ; DE = W (stashed), HL = IP - we need IP to fetch
ld e,(hl)   ; E  = (IP)       low byte of next cell
inc hl      ; HL = IP + 1
ld d,(hl)   ; D  = (IP + 1)   high byte of next cell
inc hl      ; HL = IP + 2
ex de,hl    ; DE = IP + 2 (new IP), HL = next cell
jp (hl)     ; PC <- HL  (register value, no memory access)
```

Two points are worth calling out:

- **`JP (HL)` does not dereference memory.** It loads the *value
  already in* the HL pair into the program counter.  So the job of the
  sequence is to get the 16-bit cell out of memory and *into HL*, and
  with the effect of leaving the advanced IP in DE.

- The two `EX DE,HL` instructions are pure register shuttling: HL must
  hold the IP while we fetch the cell, must then hold the cell so `JP
  (HL)` can jump on it, and DE has to end up as the new IP.  The
  shuttling is the tax we pay for the Z80 having exactly one
  indirect-jump destination register.

Seven instructions, seven bytes and **38 T-states** per word, executed
on every single step of interpreter execution.  Which is what makes it
such a good candidate for a workload-specific instruction.

## The custom instruction

Since we own the silicon, we are not stuck with the 200-opcode ISA the
Z80 happens to have.  The instruction we chose sits in the
`ED`-prefixed "Miscellaneous" space, at the previously-undefined slot
**`ED 92`**, and its operation is exactly the essential kernel of the
macro:

```
F_NEXT:   PC <- (DE)        ; fetch 16-bit cell from memory at DE
         DE <- DE + 2      ; advance the interpreter pointer
```

That is all.  Flags are untouched.  `HL` is *not* written - because in
this FORTH it is a volatile working register, there is no requirement
that `NEXT` leave anything useful in it.  Everything the runtime needs
(the new PC) comes from the jump itself, and words that need the
parameter-field address simply pop it from the return stack into
whichever register is convenient.  Dropping the "store the cell into
HL" requirement is what lets the instruction be this small: it is a
16-bit memory read plus a jump, not a read, a register load, and a
jump.

Net effect per word step: **one instruction instead of seven, two
bytes instead of seven, 14 T-states instead of 38**, at the most
frequently executed point in the whole system.

## The VHDL side

The CPU core is T80, a well-known VHDL Z80 implementation.  Its
datapath is generic; the ISA is defined entirely by a microcode table
(`Components/Z80/T80_MCode.vhd`) that, for each opcode, emits the same
bundle of control signals - address-unit selects, register-file
writes, the ALU operation, and the jump/call/branch strobes - for each
machine cycle of the instruction.  Adding an instruction therefore
means adding one decode arm to that table, composed entirely out of
signals the core already has.  For `NEXT`, no other core file changes,
and the core's port interface is untouched.

The decode lives in the `ED`-prefixed case, alongside `RETI`/`RETN` -
which it closely resembles, since both load the PC from bytes just
read from memory:

1. **Carve the slot out.** `0x92` was one of the bits in the long
   OR-list of "unknown ED opcode" arms; it is removed from that list
   and given a dedicated arm.

2. **Machine cycle 1** (the `ED` second-byte fetch) simply points the
   address unit at `DE` (`Set_Addr_To <= aDE`), so the upcoming data
   reads come from the interpreter pointer.

3. **Machine cycle 2** reads the low byte of the cell into the core's
   W/Z temporary area (`LDZ`) and, at the end of the cycle, bumps DE
   by one through the shared 16-bit increment/decrement unit.

4. **Machine cycle 3** reads the high byte into the same area (`LDW`)
   and fires the ordinary **`Jump`** strobe - the same one `RET` and
   `RETI` use, which latches the program counter directly from the
   freshly-read byte pair (`DI_Reg & WZ`), with no register-file read
   hazard.  DE is incremented a second time, ending as `DE + 2`.

Three machine cycles, two memory reads, and the standard jump path.
Because the arm drives only pre-existing control signals, synthesis
treats it like any other opcode: the implementation cost is a handful
of extra rows in the decode logic.

## The Camel Forth side

The software change is a build-time switch, so the *same kernel
source* still assembles for a stock Z80.  The `next` macro is wrapped
in `IFDEF CUSTNEXT`:

```asm
    IFDEF CUSTNEXT
next    MACRO
        DB  0EDh,092h   ; one custom instruction
    ENDM
    ...
    ELSE
next    MACRO
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ex de,hl
        jp (hl)
    ENDM
    ENDIF
```

Two more adjustments:

- **`ENTER` (the `DOCOLON` entry point)** had to be re-plumbed.  Stock
  FORTH does `pop hl` + a `nexthl` variant, because the stock `NEXT`
  gets its target from HL.  Since the custom instruction reads its
  target from DE, the CUSTNEXT build does `pop de` + `next` - the
  parameter-field address is popped straight into the IP register and
  `HL` stays free for the word that follows.

- **The build system** keeps two variants of the kernel side by side:
  the Makefile assembles `camel80.bin` without the define (stock
  macro, for a plain Z80) and `camelf.bin` with the custom
  instructions enabled (for the FPGA core).  The boot banner picks up
  a `", with custom NEXT instruction"` suffix in the custom build so
  you can tell at a glance which kernel is running.


## The next bottleneck: the return stack

With `NEXT` reduced to 14 T-states, the most expensive remaining
overhead is calling and returning from colon definitions.  FORTH keeps
return addresses on a **return stack** separate from the parameter
stack; Camel Forth puts it in memory addressed by `IX`, growing
downward, with `IX` pointing at the low byte of the top item.  Every
colon-definition call (`ENTER`) pushes the interpreter pointer onto
it, and every `EXIT` pops it back.  The words `>R`, `R>`, `DO` and
`DOES>` use the same stack.

The Z80 has no push or pop for an `IX`-addressed stack, so each
operation is four instructions:

```asm
; push DE onto the return stack   ; pop DE from the return stack
dec ix          ; 10 T            ld e,(ix+0)     ; 19 T
ld (ix+0),d     ; 19 T            inc ix          ; 10 T
dec ix          ; 10 T            ld d,(ix+0)     ; 19 T
ld (ix+0),e     ; 19 T            inc ix          ; 10 T
```

That is **58 T-states and 10 bytes** for each push and each pop - more
than the stock `NEXT` itself, and four times what the custom `NEXT`
now costs.  The indexed `(IX+d)` instructions are the slowest common
addressing mode on the Z80, because each one fetches a prefix, an
opcode and a displacement byte before touching memory.

## `PUSHIX` and `POPIX`

The second pair of instructions does exactly these stack operations,
for any of the three general register pairs:

| Instruction | Encoding | Operation |
|---|---|---|
| `PUSHIX BC` / `DE` / `HL` | `ED C5` / `ED D5` / `ED E5` | `(IX-1) <- high`, `(IX-2) <- low`, `IX <- IX-2` |
| `POPIX BC` / `DE` / `HL`  | `ED C1` / `ED D1` / `ED E1` | `low <- (IX)`, `high <- (IX+1)`, `IX <- IX+2` |

Each takes **14 T-states and 2 bytes**, versus 58 T-states and 10
bytes.  Flags are untouched, and the memory layout is exactly what the
four-instruction sequences produce, so the remaining `(IX+d)`-based
words (`R@`, `I`, `J`, `LOOP`) keep working on the same stack
unchanged.

### Why the `ED` page and not `DD`

The natural home for an `IX` instruction would seem to be the `DD`
prefix, which is how the Z80 normally selects `IX`.  But in T80, as on
the real chip, `DD` is not a separate instruction table: it is a
*modifier* on the unprefixed instructions.  The prefix just sets an
internal "use IX" flag, and then:

- the microcode decodes the following opcode from the ordinary
  unprefixed table, so it cannot tell `DD C0` from a plain `C0` (`RET
  NZ`);

- every reference to `H` or `L` is quietly redirected to the halves of
  `IX` (that's how the undocumented `LD IXH,n` works), so a "push HL"
  under `DD` would actually push `IX`;

- any "address from HL" becomes `(IX+d)`, automatically inserting the
  extra displacement-fetch cycle - exactly what we were trying to get
  rid of.

The `ED` page has its own fully decoded table, none of those side
effects, and plenty of undefined slots.  The chosen encodings also
mirror the Z80's own `PUSH`/`POP` opcodes (`C5/D5/E5` and `C1/D1/E1`),
so the same two opcode bits select the register pair.  And it keeps
all of the project's custom FORTH instructions together in one place,
next to `ED 92`.

### The VHDL side, part two

Unlike `NEXT`, these instructions could not be built purely from
existing control signals, because T80 had no way to do two things
outside of `DD` mode:

1. put `IX` on the address bus *without* adding a displacement, and
2. increment or decrement `IX` with the 16-bit increment/decrement
unit (which only knows BC, DE, HL and SP).

Both were added with small, isolated changes to `T80.vhd`: a new
address source (`aIX`, using a previously unused code of the
address-select field) that reads `IX` straight from the register file,
and a new microcode output (`IncDec_IX`) that steers the existing
increment/decrement unit from HL to IX.  The rest - memory read and
write cycles, register write-back, wait-state handling - is the same
machinery the standard `PUSH`/`POP` instructions use.  The CPU's
external interface is still unchanged.

One detail is worth mentioning because it is an easy mistake.  The
register file stores BC, DE and HL in slots 0–2, `IX` in slot 3, the
`EXX` alternate set in slots 4–6, and `IY` in slot 7.  Most register
selects are formed by prefixing the `EXX` bank bit - but doing that
for `IX` would silently select `IY` whenever the alternate bank is
active.  The `IX` select is therefore hard-wired, and the testbench
includes an `EXX` case specifically to catch this.

The timing comes out at the same 14 T-states as `NEXT`.  The Z80's own
`PUSH` needs a 5-T-state opcode fetch because SP is a separate
register updated late in the cycle; `IX` lives in the register file
and is updated a cycle earlier, so the opcode fetch can stay at the
normal 4 T-states: `ED` fetch (4) + opcode fetch (4) + two memory
cycles (3 + 3).

### The Camel Forth side, part two

As with `NEXT`, a build-time define (`CUSTRSP`) selects between the
custom instructions and the original code through a small set of
macros:

```asm
    IFDEF CUSTRSP
rpushde MACRO
        DB  0EDh,0D5h  ; custom PUSHIX DE
        ENDM
    ...
    ELSE
rpushde MACRO
        dec ix
        ld (ix+0),d
        dec ix
        ld (ix+0),e
        ENDM
    ...
    ENDIF
```

Seven sites use them: `EXIT`, `ENTER`, `DOES>`'s runtime (`DODOES`),
`>R`, `R>`, and the two pushes in the runtime for `DO`.  Built without
the define, the kernel is byte-for-byte identical to the original, so
the same source still runs on a stock Z80.  `EXIT` becomes simply:

```asm
    head EXIT,4,'EXIT',docode
        rpopde         ; pop old IP from ret stk
        next
```

Two custom instructions, 4 bytes, 28 T-states.

### Making sure the CPU matches the kernel

A kernel built for the custom instructions will crash on a CPU that
doesn't have them, so the custom builds now check at startup.  On a
stock Z80 (and on older versions of this core) the undefined `ED`
opcodes execute as harmless 2-byte NOPs, which makes the test simple:

- **`NEXT`:** point DE at a table entry and execute `ED 92`.  A
  working instruction jumps through the table; a NOP falls through to
  the error path.
  
- **`PUSHIX`/`POPIX`:** with BC = 0 and DE = 1234h, execute `PUSHIX
  DE` then `POPIX BC`.  BC must come back as 1234h.

If either test fails, the kernel prints a message naming the missing
instruction and then halts the standalone system, or returns to CP/M
in the CP/M build.  Loading the new kernel onto an older FPGA image
now produces a clear message instead of a crash.

## Results

### Simulation measurements

The instructions were verified in simulation (GHDL) before going to
hardware: each instruction in isolation, combinations of them,
behaviour with random memory wait states, and a real Camel Forth
kernel booting and running FORTH code on the simulated CPU.  The cycle
counts below were measured on the simulated core and match the Z80
datasheet figures for the stock instructions.

Per FORTH primitive, in T-states (including each primitive's own
trailing `NEXT`, and the `CALL` that enters `ENTER` and `DODOES`;
these counts do not depend on the clock speed):

| Primitive | Stock Z80 | Custom `NEXT` | `NEXT` + `PUSHIX`/`POPIX` |
|---|---:|---:|---:|
| `NEXT` | 38 | 14 | 14 |
| `ENTER` (start of a colon definition) | 119 | 99 | **55** |
| `EXIT` (end of a colon definition) | 96 | 72 | **28** |
| `>R` / `R>` | 106 / 107 | 82 / 83 | **38 / 39** |
| `DOES>` runtime | 152 | 128 | **84** |
| `DO` runtime | 241 | 217 | **129** |

The number that matters most for typical FORTH code is the overhead of
calling a colon definition: the `NEXT` that dispatches to it, its `ENTER`,
the `NEXT` that dispatches to its `EXIT`, and the `EXIT` itself:

| | Stock Z80 | Custom `NEXT` | `NEXT` + `PUSHIX`/`POPIX` |
|---|---:|---:|---:|
| Colon call + return overhead | 291 T | 199 T | **111 T** |
| relative to stock | 100 % | 68 % | **38 %** |

Idiomatic FORTH is built from many small definitions, so this overhead
is paid constantly; the return-stack instructions cut it by a further
44 % on top of the custom `NEXT`.  Code made mostly of machine-code
primitives benefits mainly from `NEXT`.

## FORTH performance with `NEXT` instruction on MiSTer

*Measured with the CPU at 10 MHz; it now runs at 25 MHz by default.*

On the MiSTer, timing with the custom `NEXT` alone showed running
FORTH code completing roughly **20% faster** than the same code under
the stock macro.  The custom build is also a more compact image: every
code word is five bytes shorter, and each converted return-stack
operation shrinks from 10 bytes to 2.  Since `NEXT` runs on every word
step and `ENTER`/`EXIT` on every colon call, their cost is multiplied
by the length of the program; collapsing them buys back both execution
time and dictionary space at once.

### FORTH performance with `ENTER/EXIT` instructions

Running a different synthetic benchmark on the actual MiSTer hardware..

```forth
: inner 8000 0 DO 1 2 3 + + DUP DUP DROP DROP DROP LOOP ;
: outer inner inner inner inner ;
: times CR 0 DO I . DUP EXECUTE LOOP DROP CR 7 EMIT ;
' outer 5 times 
```

..is about **30% faster** when running the FORTH kernel with the
custom `NEXT` instruction as well as the improved `ENTER/EXIT`
sequences and improved `LOOP` implementation.  This program completes
in approximately 9 seconds with the CPU at 10 MHz, and in less at the
present default of 25 MHz.

### Real-world FORTH workload

A more complex benchmark consisting of loading seven 1K "screens" of
FORTH code from a RAM disk yielded **36.8% better** performance.  This
workload required more string parsing and much more complex FORTH code
to perform the compiling step.  In Camel Forth, dictionary lookups of
words referenced in new definitions is implemented in FORTH words and
is a linear search of a linked-list.  This, too, was measured at 10 MHz.

These results are very encouraging, and validated the premise as well
as justification of the implementation effort.  The low-hanging fruit
has been harvested!

## Conway's Game of Life benchmark

The Life benchmark in `bench/life/forth/` runs the same high-level Forth on
both kernels, `camel80` (stock) and `camelf`, here with custom `NEXT` and
`PUSHIX`/`POPIX` only (the code fields of the next section came later).
Milliseconds per generation at 10 MHz, from emulation (the CPU now runs at
25 MHz by default):

| Case | `camel80` | `camelf` | Time saved |
|---|---:|---:|---:|
| 64×64 Dazzler, random soup | 544 | 337 | 38 % |
| 64×64 Dazzler, R-pentomino | 425 | 259 | 39 % |
| 32×8 panel, random soup | 78 | 50 | 36 % |
| 32×8 panel, R-pentomino | 54 | 33 | 38 % |

The emulator (`tools/z80sim.py --custom`) carries out the custom
instructions itself.  Its clock counts were checked against the T80 under
GHDL (`sim/run_forth.sh`): within 1 clock on each of 12 test lines, for all
three kernel builds.

## Code fields: `F_ENTER` and `F_DOVAR`

With `NEXT`, `EXIT` and the return stack down to one instruction each,
the biggest remaining waste was in how a word *starts*.  Every colon
definition begins with a 3-byte code field, `CALL docolon`, and every
VARIABLE or CREATEd word with `CALL dovar`.  The `CALL` pushes a return
address onto the hardware stack, and the very next instruction pops it
off again: it was never a return address, only the address of the word's
body.

| Code field | Instructions | T-states | Memory cycles |
|---|---|---:|---:|
| colon definition | `CALL docolon`, `PUSHIX DE`, `POP DE`, `F_NEXT` | 55 | 16 |
| VARIABLE | `CALL dovar`, `POP HL`, `PUSH BC`, `LD B,H`, `LD C,L`, `F_NEXT` | 60 | 14 |

Two more `ED`-page instructions replace the whole sequence and *are* the
code field:

- **`F_ENTER` (`ED 90`, 20 T):** push DE (the instruction pointer)
  on the IX return stack, set DE to the word's body, then `NEXT`.
- **`F_DOVAR` (`ED 91`, 21 T):** push BC (the top of stack) on the
  data stack, set BC to the word's body, then `NEXT`.

Both take the word's body to begin 3 bytes after the start of the
instruction, where it begins after a `CALL`, so `>BODY`, `DOES>`,
`DEFER` and friends never need to know which kind of word they are
looking at.  The byte between the 2-byte opcode and the body costs
nothing: it is never read.  The CPU steps the PC over it during the first
write cycle, while the address bus is busy with the IX or SP push.
Putting the body right after the opcode would save a byte per colon
definition but not a single cycle.

### The VHDL side, part three

Almost all of it is microcode that already existed.  The push half of
`F_ENTER` is `PUSHIX DE`, the push half of `F_DOVAR` is the standard
`PUSH qq` (with its 5-T opcode fetch, because SP is not in the register
file), and the last two cycles of both are `F_NEXT`'s.  The one new piece
of datapath writes PC into a register pair (DE or BC) in a single step:
T80 could only write a whole pair at once from `EX DE,HL` or the 16-bit
increment unit.  It is a new microcode output, `PC_To_RP`, built the same
way as `IncDec_IX`: at T2 of the second push cycle it selects the pair on
the register file's write port and drives PC onto it.  The pushed byte is
already latched for the write by then, and the next cycle's address is
taken from the new DE at the end of T3.  Both instructions take 5 machine
cycles after the `ED` prefix, as many as the longest stock instructions.

`sim/run_fcode.sh` checks both under GHDL: register, stack and flag
effects, the `EXX` bank, a small threaded program that goes `NEXT`,
`ENTER`, `ENTER`, `DOVAR`, `EXIT`, and the exact cycle counts, with and
without random wait states.

A fused constant (`DOCON`) was considered and dropped.  It needs 7 machine
cycles, and T80 reserves cycles 6 and 7 for the `(IX+d)` displacement
logic; constants are rare enough in the benchmarks that the gain would be
under 1 %.

### The Camel Forth side, part three

A third build define, `CUSTCF`, selects the new code fields through one
macro, `codefld`, used by the header macros, and through `!CF`, which
lays down a code field at run time (for `:`, `CREATE` and `VARIABLE`).
`camelf.bin` is built with all three defines.  The startup check gains a
test of `F_DOVAR`, which can be made safe on an old core: there, `ED 91`
runs as a NOP straight into the word's body, which holds a jump to the error
message.  `SEE` and the disassembler know the new code fields.

### Results

The kernel with the code fields boots on the T80 under GHDL
(`sim/run_forth.sh`) with the same transcript as the stock kernel, and the
emulator's clock counts match it within 1 clock on each of the 12 test
lines.  The Life benchmark, milliseconds per generation at 10 MHz, from
emulation (`tools/z80sim.py --custom` carries out the new instructions too):

| Case | `camel80` | `camelf` before | `camelf` with code fields | Time saved |
|---|---:|---:|---:|---:|
| 64×64 Dazzler, random soup | 544 | 337 | 293 | 13 % |
| 64×64 Dazzler, R-pentomino | 425 | 259 | 224 | 13 % |
| 32×8 panel, random soup | 78 | 50 | 44 | 12 % |
| 32×8 panel, R-pentomino | 54 | 33 | 29 | 12 % |

On the board at 10 MHz the new kernel runs the four cases in 289.6, 222.2, 43.4 and
28.8 ms, about 1 % under these figures and 12-13 % under the previous
`camelf` measured there (332.9, 255.6, 49.2, 32.7).  Loading the block
system (`INIT blocks`), which is mostly compiling, is about 3 % faster.

At the higher clock speeds the board runs the same four cases, with
`camelf`, in these times (milliseconds per generation):

| Case | 10 MHz | 16.7 MHz | 25 MHz |
|---|---:|---:|---:|
| 64×64 Dazzler, random soup | 289.6 | 172.8 | 117.4 |
| 64×64 Dazzler, R-pentomino | 222.2 | 132.6 | 90.2 |
| 32×8 panel, random soup | 43.4 | 25.9 | 17.6 |
| 32×8 panel, R-pentomino | 28.8 | 17.2 | 11.8 |

The two instructions help different code.  `F_ENTER` pays off in code
built from small colon definitions: a recursive Fibonacci runs 8 % faster
and the disassembler 7 %.  `F_DOVAR` pays off in code that works on
VARIABLE and CREATEd data, like Life (about 9 % of the 13 %) and the
BYTE sieve (6 %).  Loops made only of primitives are unchanged; they
were already as fast as `NEXT` makes them.

## Conclusion

The broader lesson is one that is easy to forget when working with a
documented ISA: on an FPGA, the ISA is just source code.  If a few
short sequences account for a disproportionate share of a single
workload's cycles (and FORTH's `NEXT`, `ENTER` and `EXIT` are the
textbook examples) the cleanest fix is often to add instructions that
do exactly those jobs, and let the assembler macros pick the right
encoding for the silicon they are targeting.

## More about Camel Forth

The best way to learn and appreciate FORTH is to write one of your
own.  Or maybe just read the code and adapt one, like I
did.. CamelForth is approachable in the regard.  CamelForth is written
in assembly code with macros to link things together; one you get
familiar with how they are used, it makes more sense.  "Higher level"
words/parts of Camel Forth also written in FORTH.

Regarding CamelForth, go right to the source and read a series of
articles called [Moving Forth](https://www.bradrodriguez.com/papers/index.html)
by Brad J. Rodriguez.  CamelForth has been ported to multiple
microprocessors and his series of articles describe implementation
choices in the context of these different CPUs.
