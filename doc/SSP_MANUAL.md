# The SSP monitor: using it and extending it

The **System Support Processor** (SSP) is a second processor beside the Z80, with its own
memory, its own screen and its own Forth. The debug monitor is a program on it. This manual
shows how to work with the monitor while the Z80 runs, how to have it do things for you when
the Z80 reaches a certain place, and how to write tools of your own. The profiler that comes
with the machine is the worked example for all of that.

[`USER.md`](../USER.md) §12 has the short introduction and the table of all commands.

* [1. Getting in and out](#1-getting-in-and-out)
* [2. The Z80 running, and stopped](#2-the-z80-running-and-stopped)
* [3. The two prompts](#3-the-two-prompts)
* [4. Breakpoints](#4-breakpoints)
* [5. Breakpoint hooks](#5-breakpoint-hooks)
* [6. The profiler](#6-the-profiler)
* [7. Loading your own files](#7-loading-your-own-files)
* [8. Writing tools](#8-writing-tools)
* [9. How the profiler is built](#9-how-the-profiler-is-built)
* [10. Word and register reference](#10-word-and-register-reference)
* [11. When something goes wrong](#11-when-something-goes-wrong)

## 1. Getting in and out

Turn on **SSP Enable** on the **SSP Monitor** page of the OSD. There are two ways in, and they
differ in what happens to the Z80:

| Way in | Where the monitor appears | The Z80 |
|---|---|---|
| **Enter SSP Monitor** with **SSP Console: Video** | its own screen, with the keyboard | **runs on**, with its console on a serial port |
| **Enter SSP Monitor** with **SSP Console: Serial** | the serial port | is stopped |
| `^]` typed on the serial console (**Serial Escape: On**) | the serial port | is stopped |

The monitor's serial port is the one at I/O port `$82` (OSD **Serial at $82**); the Z80 keeps the other one.
On the serial port the Z80 has to stop, because the monitor needs the line the program is
using. The video terminal is a screen of its own, so there is no reason to stop anything, and
the monitor says so:

```
MrZ80 SSP MONITOR  ? = HELP
Z80 RUNNING (STOP PARKS IT)
.
```

A program that uses the *video* terminal also runs on, but its screen is out of sight and
the keyboard is yours until you leave.

`G` leaves the monitor: the console goes back to the Z80, which goes on if it was stopped.
What you have set up stays: breakpoints, hooks, and background work such as the profiler.

**The best arrangement for debugging** is the program on the serial port and the monitor on
the video terminal. You see both, and can type at both.

## 2. The Z80 running, and stopped

| Command | |
|---|---|
| `STOP` | stop the Z80 at the end of the current instruction; shows its `PC` |
| `RUN` | let it go on, and stay in the monitor |
| `G` | let it go on, and give it the console |
| `G aaaa`, `RESET CPU` | restart it, at `aaaa` or at 0; also gives it the console |

"Stopped" means parked between two instructions. Nothing is lost: the registers and interrupts
wait, and the program cannot tell, except by a clock.

Most commands do not need a stopped Z80. `E`, `D`, `U`, `I`, `O`, `MAP`, `R`, `T` and `B`
stop it for some microseconds when they need its bus, and let it go again. What you see is then
a moving target: a dump of memory that the program is changing is not one consistent snapshot,
and `R` shows the registers at some moment. Use `STOP` first when that matters.

`S` (single step) and `R name value` (change a register) make no sense on a running Z80 and
answer `NOT PARKED (STOP PARKS THE Z80)`.

A session on the video terminal, with a program running on the serial port:

```
.STOP
STOPPED PC=0606
.S 2
0600: 3A 34 12 32 AF=005A BC=0000 DE=0000 HL=0000 SP=FFFE LD A, (1234h)
0603: 32 35 12 C3 AF=005A BC=0000 DE=0000 HL=0000 SP=FFFE LD (1235h), A
.RUN
Z80 RUNNING
.
```

## 3. The two prompts

The `.` prompt is the monitor: one-letter commands, numbers in hex. `F` takes you to the
**Forth prompt**, where the whole language is available and numbers are **decimal** unless they
start with `$`. `MON` goes back.

```
.F
FORTH  (TYPE MON TO RETURN TO THE MONITOR)
$1234 gc@ drop .  90  ok.
mon
```

It is [Mecrisp-Quintus](https://mecrisp.sourceforge.net/) Forth, which compiles to native
RISC-V code. Upper and lower case are the same. The monitor's commands are for the `.` prompt;
words you define are for the Forth prompt, and for hooks.

Breakpoints, hooks and background work go on at both prompts.

## 4. Breakpoints

There are four slots, 0 to 3.

```
B 0 0100            stop before the instruction at 0100
B 1 1234 W          stop after an instruction that writes to 1234
B 2 1234 RW         ... that reads or writes it
B                   list them
BC 1                clear slot 1        BC   clear all
```

When the Z80 reaches one, it stays stopped and the monitor reports it, whatever you are doing at
the time:

```
BREAK 1 W @0271234 BY 0603 PC=0606
```

That is slot 1, a write, to physical address `0271234`, by the instruction at `0603`; the Z80
will go on at `0606`. Then `R`, `U`, `T` and `S` show where you are, and `RUN` or `G` goes on.

If the monitor is not open, the breakpoint opens it.

**Addresses are physical.** The hardware compares physical addresses, so a breakpoint set in one
memory bank does not stop at the same address in another. `B 0 0100` means "the place that
address `0100` is mapped to *now*". With a program running under RomWBW, the mapping at the moment you
type may be that of the system and not of your program. Either set the breakpoint
while the Z80 is stopped in your program, or type `PHY` first and give the physical address,
which `MZINFO` shows (`USER.md` §9.2). `LOG` goes back to logical addresses.

While an `R` or `W` slot is set, the Z80 runs at 10 MHz.

## 5. Breakpoint hooks

Name a Forth word as the last thing in a `B` command, and the breakpoint does not stop the
Z80 for you. It calls the word, and the Z80 goes on. The program and its console notice nothing but
the time it takes.

### 5.1 Counting

At the Forth prompt, define a counter:

```forth
0 variable hits
: tally ( n type paddr pc by -- )  2drop 2drop drop  1 hits +! ;
```

and in the monitor, hang it on a breakpoint:

```
B 0 0100 TALLY
F
hits @ .
```

`hits @ .` shows the count so far, as often as you ask. `B` lists the slot with its word, and
`BC 0` ends it.

### 5.2 What a hook word is given

Five numbers, which it must take off the stack:

| | |
|---|---|
| `n` | the slot, 0 to 3 |
| `type` | the kind of access: `BP-X` executed, `BP-R` read, `BP-W` written |
| `paddr` | its physical address |
| `pc` | where the Z80 will go on |
| `by` | the instruction that made the access |

The Z80 is stopped while the word runs, so everything in it can be looked at: memory with
`GC@`, ports with `M-IO@`, and the registers in the `SSP_SNAP_REG` words (§10).

### 5.3 Example: which BDOS calls does a program make?

A CP/M program calls address 5 with the function number in register C. This counts them:

```forth
128 cells buffer: calls
: calls-clear ( -- )  calls 128 cells 0 fill ;
: bdos-call ( n type paddr pc by -- )
  2drop 2drop drop
  SSP_SNAP_REG2 @ 16 rshift 127 and     \ BC is the upper half; C its low byte
  cells calls +  1 swap +! ;
: calls. ( -- )
  cr 128 0 do  i cells calls + @ ?dup if  i . ." : " . cr then  loop ;
calls-clear
```

Stop the Z80 in your program, type `B 0 5 BDOS-CALL` and `RUN`, use the program for a while, and
look with `calls.`:

```
2 : 1184
6 : 37
11 : 5120
```

The program spends its calls asking whether a key was pressed (11).

### 5.4 Stopping when a condition is met

A hook word that calls `BP-STOP` turns the hit into an ordinary breakpoint. Here the Z80 is to
stop only when the byte at `$1235` becomes 5:

```forth
: stop-on-5 ( n type paddr pc by -- )
  2drop 2drop drop  $1235 gc@ drop 5 = if bp-stop then ;
```

```
B 1 1235 W STOP-ON-5
```

A write breakpoint is reported after the instruction, so the new value is already in memory.
The same pattern stops on the thousandth pass, or on a certain register value.

### 5.5 Measuring a piece of a program

The machine counts clocks, instructions, cache misses and more (`USER.md` §13). Ready-made
hooks read the counters where a piece of code begins and where it ends:

```
B 0 0270100 BP-PERF-START
B 1 0270180 BP-PERF-LAP
```

| Hook at the end | |
|---|---|
| `BP-PERF-LAP` | adds this run to a series. `.PERF-LAPS` at the Forth prompt shows the number of runs, and the average, least and most of each counter. `PERF-CLEAR` starts a new series |
| `BP-PERF-BREAK` | stops, and prints the counts of this run |
| `BP-PERF-STOP` | goes on. With the monitor on its own screen the counts of every run are printed there; `.PERF` shows the last run at any time |

The Z80 is stopped while the counters are read, and they stand still, so the measurement does
not count itself.

### 5.6 What it costs, and the limits

* A hit holds the Z80 for about **80 µs** with a short word, more with a longer one. That is nothing
  at a place reached a few hundred times a second. In a tight loop it is most of the time.
* A word must be finished within about 0.4 s, after which a watchdog lets the Z80 go.
* A word should not print. It runs beside whatever you are doing, and its output would fall in between.
  Have it count or store, and print from the Forth prompt.
* `^]` is not seen while the Z80 is stopped. If a hook is hit almost all the time, use **Enter SSP
  Monitor** instead.
* After **Reset SSP** the breakpoints are still set, but without their words: they stop the Z80.

## 6. The profiler

The profiler shows where a Z80 program spends its time and what kinds of instructions it runs.
The program needs no preparation, keeps its console, and runs at full speed.

### 6.1 A first profile

1. Start the program, with its console on the serial port.
2. OSD → **SSP Console: Video**, and **SSP Source File** → `ssp/profile.fs`.
3. OSD → **Enter SSP Monitor**, and type:

```
F
0 loadt
profile
```

Loading takes some seconds, during which the program runs on. Then the profile appears and is
redrawn every second:

```
 Z80 PROFILE  SAMPLING  12 s  48210 time samples  192840 instructions

TIME% instr%  addr  physical instruction        |MIX              instr%  time%
 37.8   33.4  0600  0270600  LD A, (1234h)      |Call, RST           0.0    0.0
 35.3   33.7  0603  0270603  LD (1235h), A      |Conditional call    0.0    0.0
 26.8   32.7  0606  0270606  JP 0600h           |Return              0.0    0.0
```

| Key | |
|---|---|
| `T`, `I` | order the list by time or by instructions |
| `P` | pause the sampling, and go on |
| `C` | start again from zero |
| `Q` | close the view. **The sampling goes on** |

### 6.2 Reading it

On the left are the 20 busiest instructions, on the right all instructions by kind.

* **Time** is the share of the time the Z80 was at that instruction, wait states included. An
  `LDIR` or a `HALT` counts for as long as it takes. This is the column that tells you what to speed up.
* **Instr** is the share of the instructions executed. An instruction that repeats in place,
  such as `LDIR`, counts once each time the program comes to it.
* An address high in *time* and low in *instr* is one slow instruction: a block move, a wait, slow memory.
  High in both means a tight loop.
* `* reads data` and `* writes data` overlap the other kinds, and leave out the stack.
* **Conditions met**, at the bottom, is how often conditional jumps, calls and returns were taken.
* **No room** counts samples that found the table full. There is room for 1,400
  different addresses; `prof-range` helps then.

A program that waits for you shows its waiting loop at the top. That is the truth, but
rarely the answer: give it work to do, press `C`, and look again.

### 6.3 In the background

The view is only a window on the counts. Close it with `Q`, use the monitor, or leave it with `G`;
the sampling goes on until you end it. While the Z80 is stopped, nothing is counted.

| Word | |
|---|---|
| `profile` | clear the counts, start sampling, open the view. Lets a stopped Z80 go |
| `prof-on`, `prof-off` | start or continue sampling without the view; end it |
| `prof-view` | open the view |
| `prof-clear` | clear the counts |
| `.prof` | show the result once |
| `prof-dump` | list every address with its counts, for use on a PC: logical and physical address, time samples, instructions, how many were not followed by the next instruction, the bytes, and the kind |
| `$100 $7FFF prof-range` | count only instructions at these logical addresses, for example without the BIOS |
| `prof-all` | count everything again |

A breakpoint, `^]` on the serial port and `STOP` close the view; the counts stay, and `RUN` or `G`
goes on sampling.

### 6.4 Only one part of a program

Two hooks (§5) switch the sampling on and off:

```
B 0 0270100 BP-PROF-START
B 1 0270180 BP-PROF-STOP
F
prof-arm
prof-view
```

`prof-arm` clears the counts and waits for the first hook. Each pass through that part then adds
to them. The part should take some milliseconds: one shorter than about 0.3 ms gets few time
samples or none, though its instructions are still counted.

### 6.5 How far to trust it

It is statistics. 10,000 time samples, a few seconds, give a 50 % share to about ±1, and
a 1 % share to about ±0.2. An instruction executed rarely may not appear at all.

The Z80 is stopped only to read the bytes of an instruction not seen before, and to disassemble one
that is new on the screen: a fraction of a millisecond at the start, and next to nothing later.
Instructions that a program overwrites are shown as they were when first seen.

The profiler uses the instruction history, so while it samples, `T` shows only the last few milliseconds.
After a stop, `T` shows what led to it as usual.

## 7. Loading your own files

Keep your tools as text files on the PC, copy them to the MiSTer, and choose one with OSD
**SSP Source File**. Nothing is reset. Then, at the Forth prompt:

```
file-info           \ SIZE 1152 BLOCKS 2 GEN 1
0 loadt             \ compile it
```

`n LOADT` compiles lines from the 1 KB block `n` of the file on, `n LISTT` shows them. An error ends the
load and names the place: `STOPPED IN BLOCK 2 LINE 14`. A line may have 255 characters.
Files may also be laid out as classic Forth blocks, or packed into a library;
[`FORTH-STORAGE.md`](FORTH-STORAGE.md) explains both.

With **SSP Autoload: On**, the monitor compiles block 0 of each new file by itself while it is waiting at
the `.` prompt or the Z80 has the console, and again after a reset. If that fails, the
next monitor banner says `AUTOLOAD FAILED`; `0 LOADT` shows why.

Loading goes on beside the running Z80, which is stopped for a fraction of a millisecond at a time.

### Where the words go

New definitions go into the SSP's RAM, and a **Reset SSP** clears them. That is the place for nearly
everything: about 90 KB are free in a fresh monitor. The unused part of the monitor's ROM, about 42 KB,
can be written too, and what is there survives a **Reset SSP**, until a monitor ROM or the core is loaded:

```
compiletoflash
\ ... definitions ...
compiletoram
```

`compiletoflash unused . compiletoram unused .` shows the bytes left in both. A file goes where new
definitions go at that moment, so `compiletoflash 0 loadt compiletoram` puts one into ROM. Variables
and buffers take RAM in either case, and variables start from their initial values
after a reset. Words cannot be removed one at a time: a file loaded twice is there twice. **Reset SSP** clears
the RAM, and picking **SSP Monitor ROM** again the ROM.

## 8. Writing tools

### 8.1 Looking at the Z80 from a program

| Word | |
|---|---|
| `gc@ ( addr -- b f )` | read a byte of the Z80's memory; `f` is false if that failed |
| `gc! ( b addr -- f )` | write one |
| `m-io@ ( port -- b true / false )` | read a port |
| `m-io! ( b port -- f )` | write one |
| `m-xlate ( addr -- paddr true / false )` | where a logical address is mapped to now |

Each stops the Z80 for the few microseconds it needs, unless it is stopped already. Addresses are
logical or physical as last set with `LOG` or `PHY`. A program that must be sure sets it
itself, and puts it back:

```forth
: z@ ( addr -- b )                      \ logical, whatever LOG / PHY says
  SSP_MD @ >r  0 SSP_MD !  gc@ drop  r> SSP_MD ! ;
```

To read several bytes that belong together, keep the Z80 stopped in between with `Z-TAKE` and `Z-GIVE`:

```forth
: zw@ ( addr -- u )                     \ a 16-bit word, both bytes from the same moment
  z-take drop  dup z@  swap 1+ z@ 8 lshift or  z-give ;
```

`Z-TAKE ( -- f )` stops the Z80, or does nothing if it is stopped already; `Z-GIVE` lets it go, but
only if nobody else wants it stopped: not the operator, not a breakpoint that was reached
meanwhile, not another `Z-TAKE` around this one. So always use the two as a pair, and never
write to the control register yourself.

### 8.2 Sharing the processor

Several tasks take turns on the SSP: the prompt you type at, the monitor's service task,
which attends to breakpoints, and any of your own. A task keeps the processor **until it
calls `PAUSE`**. The words that wait for a key do so by themselves.

This gives you one rule: *anything that waits, or takes longer than about a millisecond, calls `PAUSE`
in its loop.* While it does not, breakpoints wait too, with the Z80 stopped. A
polite way to wait:

```forth
: ms ( n -- )
  1000 *  SSP_TICK_US @                 \ a clock that counts microseconds
  begin pause  SSP_TICK_US @ over -  2 pick u> until  2drop ;
```

And one thing in return: **between two `PAUSE`s nobody interferes**. You need no locks for a
sequence without one. So do not call `PAUSE` between `Z-TAKE` and `Z-GIVE`, nor while you have changed `SSP_MD`.
Printing may pause as well; print after `Z-GIVE`.

### 8.3 A background task

This one looks at a byte of the program's memory a hundred times a second, and counts how often it
has changed:

```forth
$1234 variable w-addr
0 variable w-last   0 variable w-count   0 variable w-next
: w-look ( -- )
  w-addr @ z@
  dup w-last @ <> if  1 w-count +!  w-last !  else drop then ;
: w-step ( -- )                         \ one short piece of work, if it is time
  SSP_TICK_US @ w-next @ - 0< if exit then
  10000 w-next +!  w-look ;
task: watcher
: watch ( addr -- )
  w-addr !  0 w-count !  SSP_TICK_US @ w-next !
  watcher activate  begin w-step pause again ;
```

`task:` reserves the task's stacks, about 1 KB. `watcher activate` starts it: the rest of that definition
is what the task does, and `watch` itself returns at once.

```
$1234 watch
w-count @ .
watcher idle        \ rest
watcher wake        \ go on
```

Three habits make a good background task:

* **Short steps.** Do a little, then `PAUSE`. Work that takes long is cut into slices, with a variable to
  remember how far it has come.
* **No printing.** Keep results in variables, and give the operator a word that shows them.
* **No `QUIT` or `ABORT`.** If a task does end that way, the monitor drops it, says `TASK STOPPED`, and the prompt lives on.

A task cannot stop itself for good by reaching the end of its definition: end it with `begin stop again`, or loop
as above.

### 8.4 Hooks and tasks together

A hook word runs with the Z80 stopped, so it should do as little as possible: set a flag, store a number.
A task then does the slow part, with the Z80 running. The profiler works in exactly this way.

## 9. How the profiler is built

`ssp/profile.fs` is an ordinary file for the loader, some 400 lines of Forth. It is worth reading, as an example of a
tool that does real work without getting in the way.

**The source of the data.** The SSP keeps a history of the last 4,096 instructions in hardware (`T` shows it).
Recording costs the Z80 nothing. The profiler takes two kinds of samples from it:

* *Time.* At random moments, some thousands of times a second, it looks at the newest entry. A slow
  instruction is the newest for longer, so it is seen more often.
* *Instructions.* Every so often it holds the history still, counts 64 entries picked at random, and lets it go on.
  The Z80 does not notice.

The moments and picks are random because programs run in loops: even steps would fall into step with
a loop, and see the same instruction every time.

**The task.** All of this is one task whose loop is `begin pr-turn pause again`. A turn does one small thing:
one time sample, or four entries of a window, or a look at eight table entries. A
turn takes some microseconds, so the prompt stays quick and breakpoints are served in between.

**Stopping the Z80 as little as possible.** The history has addresses, not instructions. The bytes at an address
are read once, when it is first seen, between `Z-TAKE` and `Z-GIVE`. Each address gets a mark, so it is never read again.

**Sharing the history.** `T` and the profiler both need the history to stand still for a while. Whoever holds it sets
`HIST-BUSY`, and the other waits with `begin hist-busy @ while pause repeat`. This is the pattern for anything
that two tasks use across a `PAUSE`.

**The hooks** are short: `BP-PROF-START` empties the history and sets the state to sampling, and `BP-PROF-STOP` counts what
the history holds and sets it back to waiting.

**The view** runs at the prompt, not in the task. It sorts and prints what the task has counted, with a `PAUSE` in
every loop. That is why it can be closed and opened without touching the sampling.

**Memory.** The code takes 16 KB and the tables 33 KB, all in RAM, which leaves about 42 KB. The file checks that there is room
before it starts, and refuses to load a second time.

## 10. Word and register reference

Useful in your own words, besides those of §8.1. `SSP_…` words give the address of a register; read it with `@`.
Every register of the SSP has one; those that are useful in tools are below. Use the names, at the prompt as well as in
files: the addresses may change from one version of the core to the next.

| | |
|---|---|
| `m-h2 m-h4 m-h7 ( u -- )` | print as 2, 4 or 7 hex digits |
| `dz-op ( addr -- addr' )` | print the instruction at `addr`; gives the address of the next |
| `m-hcount ( -- n )` | entries in the instruction history |
| `z-stop ( -- f )`, `z-run ( -- f )` | as `STOP` and `RUN`, without a message |
| `z-op @` | not 0 while the Z80 is stopped for the operator |
| `task: activate idle wake stop pause` | tasks |
| `catch throw` | errors, handled within a task |
| `platform ( -- n )` | 132: the SSP (4) of a MrZ80 (128). CamelFORTH has the same word with other numbers ([`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md#where-forth-is-running)), so a source file for both can ask where it is |
| `bp-stop` | in a hook word: stop here |

The Z80's registers, taken at the moment it stopped. Read them in a hook word, or between `Z-TAKE` and `Z-GIVE`:

| Word | Bits 0–7 | 8–15 | 16–23 | 24–31 |
|---|---|---|---|---|
| `SSP_SNAP_REG0` | A | F | A' | F' |
| `SSP_SNAP_REG1` | I | R | SP low | SP high |
| `SSP_SNAP_REG2` | PC low | PC high | C | B |
| `SSP_SNAP_REG3` | E | D | L | H |
| `SSP_SNAP_REG0 4 cells +` | IX low | IX high | C' | B' |
| `SSP_SNAP_REG0 5 cells +` | E' | D' | L' | H' |
| `SSP_SNAP_REG6` | IY low | IY high | bits 16–17 IM, 18 IFF1, 19 IFF2 | |

Others:

| Word | |
|---|---|
| `SSP_TICK_US` | microseconds, counting up; wraps after 71 minutes, so compare by subtracting |
| `SSP_MD` | 0 logical, 1 physical addresses for `gc@` and `gc!` |
| `SSP_PC_LATCH` | the Z80's PC when it stopped |
| `SSP_HIST_IDX` | which history entry to read, 0 = the newest. Set it, read it back once, then read: |
| `SSP_HIST_ENT0` | bits 0–27 the physical address, 28–29 the top two bits of the logical one |
| `SSP_HIST_ENT1` | bits 0–9 how many times in a row it was executed |
| `SSP_HIST_CTL` | 1 record, 0 hold still. Hold it only with `HIST-BUSY` set, and put it back |

## 11. When something goes wrong

* **`NOT PARKED (STOP PARKS THE Z80)`** — the command needs a stopped Z80: type `STOP`.
* **`?`** — the monitor did not understand. At the `.` prompt numbers are hex and Forth words are unknown;
  `F` goes to Forth.
* **`TASK STOPPED`** — a background task or a hook word ended with an error. The prompt is all right. If it was a
  hook word, the Z80 stays stopped at the breakpoint: clear it with `BC` before going on.
* **The program slows to a crawl** — a hook is hit too often. `B` lists them, `BC` clears them.
* **A breakpoint never stops** — the address was probably mapped elsewhere when you set it (§4). `MAP` shows the mapping,
  `T` shows the physical addresses in use.
* **Nothing answers** — a word of yours loops without `PAUSE`. **Reset SSP** in the OSD restarts the monitor. The
  Z80's memory is untouched; words in RAM are gone, those in ROM are still there.
* **`THIS SSP MONITOR NEEDS A NEWER MrZ80 CORE`** — the monitor file was made for a core with more memory for the
  SSP. Install the core and the `mrz80-ssp.mrz` of the same distribution. The Z80 runs as usual meanwhile.
* **After a load that failed** half way with `compiletoflash`, the words compiled so far are still in ROM. Pick
  **SSP Monitor ROM** again before the next try.
