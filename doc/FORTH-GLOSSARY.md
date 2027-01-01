# CamelFORTH Z-80 — Word Glossary

The word set implemented by the CamelFORTH Z-80 port in [`forth/`](../forth/)
(the CamelFORTH `CAMEL80` kernel). It is reproduced here from the two
glossary source files that ship with the port:

- [`forth/glosslo.txt`](../forth/glosslo.txt) — "Glossary of words in
  `CAMEL80.AZM`": the low-level words, usually written in `CODE`.
- [`forth/glosshi.txt`](../forth/glosshi.txt) — "Glossary of high-level
  words" (from `CAMEL80D.AZM` and `CAMEL80H.AZM`).

For background on the port (the standalone and CP/M platforms, the
toolchain) see [`forth/README.md`](../forth/README.md); for the block system
and the Forth partition on a disk, [`forth/storage/README.md`](../forth/storage/README.md).

## Guide to stack diagrams

* `R:` = return stack
* `c` = 8-bit character
* `flag` = boolean (0 or -1)
* `n` = signed 16-bit
* `u` = unsigned 16-bit
* `d` = signed 32-bit
* `ud` = unsigned 32-bit
* `+n` = unsigned 15-bit
* `x` = any cell value
* `i*x j*x` = any number of cell values
* `a-addr` = aligned address
* `c-addr` = character address
* `p-addr` = I/O port address
* `sys` = system-specific

*Refer to the ANS Forth document for more details.*

# Low-Level Words (Written in CODE)

## ANS Forth Core Words

These are required words whose definitions are specified by the ANS Forth
document.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `!` | `x a-addr --` | Store cell in memory |
| `+` | `n1/u1 n2/u2 -- n3/u3` | Add n1+n2 |
| `+!` | `n/u a-addr --` | Add cell to memory |
| `-` | `n1/u1 n2/u2 -- n3/u3` | Subtract n1-n2 |
| `<` | `n1 n2 -- flag` | Test n1<n2, signed |
| `=` | `x1 x2 -- flag` | Test x1=x2 |
| `>` | `n1 n2 -- flag` | Test n1>n2, signed |
| `>R` | `x -- R: -- x` | Push to return stack |
| `?DUP` | `x -- 0 \| x x` | DUP if nonzero |
| `@` | `a-addr -- x` | Fetch cell from memory |
| `0<` | `n -- flag` | True if TOS negative |
| `0=` | `n/u -- flag` | Return true if TOS=0 |
| `1+` | `n1/u1 -- n2/u2` | Add 1 to TOS |
| `1-` | `n1/u1 -- n2/u2` | Subtract 1 from TOS |
| `2*` | `x1 -- x2` | Arithmetic left shift |
| `2/` | `x1 -- x2` | Arithmetic right shift |
| `AND` | `x1 x2 -- x3` | Logical AND |
| `CONSTANT` | `n --` | Define a Forth constant |
| `C!` | `c c-addr --` | Store char in memory |
| `C@` | `c-addr -- c` | Fetch char from memory |
| `DROP` | `x --` | Drop top of stack |
| `DUP` | `x -- x x` | Duplicate top of stack |
| `EMIT` | `c --` | Output character to console |
| `EXECUTE` | `i*x xt -- j*x` | Execute Forth word 'xt' |
| `EXIT` | `--` | Exit a colon definition |
| `FILL` | `c-addr u c --` | Fill memory with char |
| `I` | `-- n R: sys1 sys2 -- sys1 sys2` | Get the innermost loop index |
| `INVERT` | `x1 -- x2` | Bitwise inversion |
| `J` | `-- n R: 4*sys -- 4*sys` | Get the second loop index |
| `KEY` | `-- c` | Get character from keyboard |
| `LSHIFT` | `x1 u -- x2` | Logical L shift u places |
| `NEGATE` | `x1 -- x2` | Two's complement |
| `OR` | `x1 x2 -- x3` | Logical OR |
| `OVER` | `x1 x2 -- x1 x2 x1` | Per stack diagram |
| `ROT` | `x1 x2 x3 -- x2 x3 x1` | Per stack diagram |
| `RSHIFT` | `x1 u -- x2` | Logical R shift u places |
| `R>` | `-- x R: x --` | Pop from return stack |
| `R@` | `-- x R: x -- x` | Fetch from return stack |
| `SWAP` | `x1 x2 -- x2 x1` | Swap top two items |
| `UM*` | `u1 u2 -- ud` | Unsigned 16x16->32 mult. |
| `UM/MOD` | `ud u1 -- u2 u3` | Unsigned 32/16->16 div. |
| `UNLOOP` | `-- R: sys1 sys2 --` | Drop loop parameters |
| `U<` | `u1 u2 -- flag` | Test u1<n2, unsigned |
| `VARIABLE` | `--` | Define a Forth variable |
| `XOR` | `x1 x2 -- x3` | Logical XOR |

## ANS Forth Extensions

Optional words specified by the ANS Forth document.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `<>` | `x1 x2 -- flag` | Test not equal |
| `bye` | `i*x --` | Return to CP/M (standalone: restart). Note the lower case |
| `CMOVE` | `c-addr1 c-addr2 u --` | Move from bottom |
| `CMOVE>` | `c-addr1 c-addr2 u --` | Move from top |
| `KEY?` | `-- flag` | Return true if char waiting |
| `M+` | `d1 n -- d2` | Add single to double |
| `NIP` | `x1 x2 -- x2` | Per stack diagram |
| `TUCK` | `x1 x2 -- x2 x1 x2` | Per stack diagram |
| `U>` | `u1 u2 -- flag` | Test u1>u2, unsigned |

## Private Extensions

Words unique to CamelForth. Many are needed to implement ANS Forth words but
are not specified by the ANS document; others are useful functions.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `(DO)` | `n1\|u1 n2\|u2 -- R: -- sys1 sys2` | Run-time code for DO |
| `(LOOP)` | `R: sys1 sys2 -- \| sys1 sys2` | Run-time code for LOOP |
| `(+LOOP)` | `n -- R: sys1 sys2 -- \| sys1 sys2` | Run-time code for +LOOP |
| `><` | `x1 -- x2` | Swap bytes |
| `?BRANCH` | `x --` | Branch if TOS zero |
| `BDOS` | `DE C -- A` | Call CP/M BDOS |
| `BRANCH` | `--` | Branch always |
| `LIT` | `-- x` | Fetch inline literal to stack |
| `PC!` | `c p-addr --` | Output char to port |
| `PC@` | `p-addr -- c` | Input char from port |
| `RP!` | `a-addr --` | Set return stack pointer |
| `RP@` | `-- a-addr` | Get return stack pointer |
| `SCAN` | `c-addr1 u1 c -- c-addr2 u2` | Find matching char |
| `SKIP` | `c-addr1 u1 c -- c-addr2 u2` | Skip matching chars |
| `SP!` | `a-addr --` | Set data stack pointer |
| `SP@` | `-- a-addr` | Get data stack pointer |
| `S=` | `c-addr1 c-addr2 u -- n` | String compare (n<0: s1<s2, n=0: s1=s2, n>0: s1>s2) |
| `USER` | `n --` | Define user variable 'n' |

`PC!`/`PC@` are the raw I/O-port byte accessors (`OUT`/`IN`) that the console
and device words are built on.

# High-Level Words

## ANS Forth Core Words

These are required words whose definitions are specified by the ANS Forth
document.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `#` | `ud1 -- ud2` | Convert 1 digit of output |
| `#S` | `ud1 -- ud2` | Convert remaining digits |
| `#>` | `ud1 -- c-addr u` | End conversion, get string |
| `'` | `-- xt` | Find word in dictionary |
| `(` | `--` | Skip input until ) |
| `*` | `n1 n2 -- n3` | Signed multiply |
| `*/` | `n1 n2 n3 -- n4` | n1*n2/n3 |
| `*/MOD` | `n1 n2 n3 -- n4 n5` | n1*n2/n3, rem & quot |
| `+LOOP` | `adrs -- L: 0 a1 a2 .. aN --` | |
| `,` | `x --` | Append cell to dict |
| `/` | `n1 n2 -- n3` | Signed divide |
| `/MOD` | `n1 n2 -- n3 n4` | Signed divide, rem & quot |
| `:` | `--` | Begin a colon definition |
| `;` | | End a colon definition |
| `<#` | `--` | Begin numeric conversion |
| `>BODY` | `xt -- a-addr` | Address of param field |
| `>IN` | `-- a-addr` | Holds offset into TIB |
| `>NUMBER` | `ud adr u -- ud' adr' u'` | Convert string to number |
| `2DROP` | `x1 x2 --` | Drop 2 cells |
| `2DUP` | `x1 x2 -- x1 x2 x1 x2` | Dup top 2 cells |
| `2OVER` | `x1 x2 x3 x4 -- x1 x2 x3 x4 x1 x2` | Per diagram |
| `2SWAP` | `x1 x2 x3 x4 -- x3 x4 x1 x2` | Per diagram |
| `2!` | `x1 x2 a-addr --` | Store 2 cells |
| `2@` | `a-addr -- x1 x2` | Fetch 2 cells |
| `ABORT` | `i*x -- R: j*x --` | Clear stack & QUIT |
| `ABORT"` | `i*x 0 -- i*x R: j*x -- j*x` | Print msg & abort if x1<>0 |
| `ABS` | `n1 -- +n2` | Absolute value |
| `ACCEPT` | `c-addr +n -- +n'` | Get line from terminal |
| `ALIGN` | `--` | Align HERE |
| `ALIGNED` | `addr -- a-addr` | Align given addr |
| `ALLOT` | `n --` | Allocate n bytes in dict |
| `BASE` | `-- a-addr` | Holds conversion radix |
| `BEGIN` | `-- adrs` | Target for backward branch |
| `BL` | `-- char` | An ASCII space |
| `C,` | `char --` | Append char to dict |
| `CELLS` | `n1 -- n2` | Cells->adrs units |
| `CELL+` | `a-addr1 -- a-addr2` | Add cell size to adrs |
| `CHAR` | `-- char` | Parse ASCII character |
| `CHARS` | `n1 -- n2` | Chars->adrs units |
| `CHAR+` | `c-addr1 -- c-addr2` | Add char size to adrs |
| `COUNT` | `c-addr1 -- c-addr2 u` | Counted->adr/len |
| `CR` | `--` | Output newline |
| `CREATE` | `--` | Create an empty definition |
| `DECIMAL` | `--` | Set number base to decimal |
| `DEPTH` | `-- +n` | Number of items on stack |
| `DO` | `-- adrs L: -- 0` | Start of DO..LOOP |
| `DOES>` | `--` | Change action of latest def'n |
| `ELSE` | `adrs1 -- adrs2` | Branch for IF..ELSE |
| `ENVIRONMENT?` | `c-addr u -- false` | System query |
| `EVALUATE` | `i*x c-addr u -- j*x` | Interpret string |
| `FIND` | `c-addr -- c-addr 0` | If name not found |
| | `xt 1` | If immediate |
| | `xt -1` | If "normal" |
| `FM/MOD` | `d1 n1 -- n2 n3` | Floored signed division |
| `HERE` | `-- addr` | Returns dictionary pointer |
| `HOLD` | `char --` | Add char to output string |
| `IF` | `-- adrs` | Conditional forward branch |
| `IMMEDIATE` | `--` | Make last def'n immediate |
| `LEAVE` | `-- L: -- adrs` | Exit DO..LOOP |
| `LITERAL` | `x --` | Append numeric literal to dict |
| `LOOP` | `adrs -- L: 0 a1 a2 .. aN --` | |
| `MAX` | `n1 n2 -- n3` | Signed maximum |
| `MIN` | `n1 n2 -- n3` | Signed minimum |
| `MOD` | `n1 n2 -- n3` | Signed remainder |
| `MOVE` | `addr1 addr2 u --` | Smart move |
| `M*` | `n1 n2 -- d` | Signed 16*16->32 multiply |
| `POSTPONE` | `--` | Postpone compile action of word |
| `QUIT` | `-- R: i*x --` | Interpret from keyboard |
| `RECURSE` | `--` | Recurse current definition |
| `REPEAT` | `adrs1 adrs2 --` | Resolve WHILE loop |
| `SIGN` | `n --` | Add minus sign if n<0 |
| `SM/REM` | `d1 n1 -- n2 n3` | Symmetric signed division |
| `SOURCE` | `-- adr n` | Current input buffer |
| `SPACE` | `--` | Output a space |
| `SPACES` | `n --` | Output n spaces |
| `STATE` | `-- a-addr` | Holds compiler state |
| `S"` | `-- c-addr u` | In a definition, compile an in-line string; at the prompt, put the string in a buffer (up to 80 characters) that the next `S"` at the prompt reuses |
| `."` | `--` | Compile string to print |
| `S>D` | `n -- d` | Single -> double precision |
| `THEN` | `adrs --` | Resolve forward branch |
| `TYPE` | `c-addr +n --` | Type line to terminal |
| `UNTIL` | `adrs --` | Conditional backward branch |
| `U.` | `u --` | Display u unsigned |
| `.` | `n --` | Display n signed |
| `WHILE` | `-- adrs` | Branch for WHILE loop |
| `WORD` | `char -- c-addr n` | Parse word delim by char |
| `[` | `--` | Enter interpretive state |
| `[CHAR]` | `--` | Compile character literal |
| `[']` | `--` | Find word & compile as literal |
| `]` | `--` | Enter compiling state |

## ANS Forth Extensions

Optional words specified by the ANS Forth document.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `.S` | `--` | Print stack contents |
| `/STRING` | `a u n -- a+n u-n` | Trim string |
| `AGAIN` | `adrs --` | Uncond'l backward branch |
| `COMPILE,` | `xt --` | Append execution token |
| `DABS` | `d1 -- +d2` | Absolute value, dbl.prec. |
| `DEFER` | `"name" --` | Create a deferred-action word (see also `IS`) |
| `DNEGATE` | `d1 -- d2` | Negate, double precision |
| `HEX` | `--` | Set number base to hex |
| `IS` | `<action> "name" --` | Set the action of a `DEFER` word (e.g. `' EMIT IS ROUTE`) |
| `PAD` | `-- a-addr` | User PAD buffer |
| `TIB` | `-- a-addr` | Terminal Input Buffer |
| `WITHIN` | `n1\|u1 n2\|u2 n3\|u3 -- f` | Test n2<=n1<n3? |
| `WORDS` | `--` | List all words in dict. |
| `D+` `D-` | `d1 d2 -- d3` | Add or subtract double numbers |
| `D.` `UD.` | `d --`, `ud --` | Print a double number, signed or unsigned |
| `M*/` | `d1 n u -- d2` | d1 times n divided by u, with a triple-cell product; rounds towards zero |
| `2>R` `2R>` | `x1 x2 --`, `-- x1 x2` | Move two cells to the return stack, and back |
| `CATCH` | `i*x xt -- j*x 0 \| i*x n` | Run xt; return the `THROW` code, 0 if none |
| `THROW` | `k*x n -- k*x \| i*x n` | Unwind to the latest `CATCH` with code n; 0 does nothing. Uncaught: print `ERROR n` (silent for `ABORT`, `ABORT"` and an unknown word) and return to the prompt |
| `LOAD` | `i*x n -- j*x` | Interpret block n (bootstrap: blocks 0 and 1 of the boot unit; after `blocks`: any block of the current volume, nesting up to 4 deep). An error names the block and row |

## Private Extensions

Words unique to CamelForth. Many are needed to implement ANS Forth words but
are not specified by the ANS document; others are useful functions.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `!CF` | `adrs cfa --` | Set code action of a word |
| `!COLON` | `--` | Change code field to docolon |
| `!DEST` | `dest adrs --` | Change a branch dest'n |
| `#INIT` | `-- n` | #bytes of user area init data |
| `'SOURCE` | `-- a-addr` | Two cells: len, adrs |
| `(DOES>)` | `--` | Run-time action of DOES> |
| `(S")` | `-- c-addr u` | Run-time code for S" |
| `,BRANCH` | `xt --` | Append a branch instruction |
| `,CF` | `adrs --` | Append a code field |
| `,DEST` | `dest --` | Append a branch address |
| `,EXIT` | `--` | Append hi-level EXIT action |
| `>COUNTED` | `src n dst --` | Copy to counted str |
| `>DIGIT` | `n -- c` | Convert to 0..9A..Z |
| `>L` | `x -- L: -- x` | Move to Leave stack |
| `?ABORT` | `f c-addr u --` | Abort & print msg |
| `.ERROR` | `n --` | Report an uncaught `THROW` code |
| `BANNER` | `-- c-addr u` | The sign-on text (platform) |
| `BOOTLINE` | `addr row blk --` | Read 64 bytes, row 0-15 of block blk of the boot unit (platform) |
| `DEVICES` | `-- addr n` | The platform's storage units: n entries of read xt, write xt, size xt, kind |
| `DEVNAME` | `u -- c-addr u` | The name of storage unit u, empty if there is none |
| `HANDLER` | `-- a-addr` | The latest `CATCH` frame |
| `INIT` | `--` | Load the block library: basics, block system, line editor, `CASE`. On RomWBW it runs at the start |
| `?DNEGATE` | `d1 n -- d2` | Negate d1 if n negative |
| `?NEGATE` | `n1 n2 -- n3` | Negate n1 if n2 negative |
| `?NUMBER` | `c-addr -- n -1` | Convert string->number |
| | `-- c-addr 0` | If convert error |
| `?SIGN` | `adr n -- adr' n' f` | Get optional sign; advance adr/n if sign, return NZ if negative |
| `CELL` | `-- n` | Size of one cell |
| `COLD` | `--` | Cold start Forth system |
| `COMPILE` | `--` | Append inline execution token |
| `DIGIT?` | `c -- n -1` | If c is a valid digit |
| | `-- x 0` | Otherwise |
| `DP` | `-- a-addr` | Holds dictionary ptr |
| `ENDLOOP` | `adrs xt -- L: 0 a1 a2 .. aN --` | |
| `HIDE` | `--` | "hide" latest definition |
| `HP` | `-- a-addr` | HOLD pointer |
| `IMMED?` | `nfa -- f` | Fetch immediate flag |
| `INTERPRET` | `i*x c-addr u -- j*x` | Interpret given buffer |
| `L0` | `-- a-addr` | Bottom of Leave stack |
| `LATEST` | `-- a-addr` | Last word in dictionary |
| `LP` | `-- a-addr` | Leave-stack pointer |
| `L>` | `-- x L: x --` | Move from Leave stack |
| `NFA>CFA` | `nfa -- cfa` | Name adr -> code field |
| `NFA>LFA` | `nfa -- lfa` | Name adr -> link field |
| `R0` | `-- a-addr` | End of return stack |
| `REVEAL` | `--` | "reveal" latest definition |
| `S0` | `-- a-addr` | End of parameter stack |
| `TIBSIZE` | `-- n` | Size of TIB |
| `U0` | `-- a-addr` | Current user area adrs |
| `UD*` | `ud1 d2 -- ud3` | 32*16->32 multiply |
| `UD/MOD` | `ud1 u2 -- u3 ud4` | 32/16->32 divide |
| `UINIT` | `-- addr` | Initial values for user area |
| `UMAX` | `u1 u2 -- u` | Unsigned maximum |
| `UMIN` | `u1 u2 -- u` | Unsigned minimum |

## Platform words

Console words (`EMIT`, `KEY`, `KEY?`, `bye`) come from the platform file.

The table says which kernel has a word: *standalone*, *CP/M*, or *RomWBW* for the one in
the MrZ80's RomWBW ROM ([`USER.md`](../USER.md) §9.3). The
standalone kernel also has:

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `CONSOLE` | `n --` | Use another console: 0 the serial port, 1 (or any other number) the video terminal. Characters already waiting there are discarded |

These are the storage drivers each platform provides. A sector driver moves one
512-byte sector, `ud addr -- ior` (ior 0 = done, -1 = failed).

| Word | Stack Effect | Platform | Description |
|------|--------------|----------|-------------|
| `IMGSEC@` `IMGSEC!` | `ud addr -- ior` | standalone, RomWBW | sector of the mounted disk image (ports 90h-97h); `ior` is 0 if it worked |
| `SDSEC@` `SDSEC!` | `ud addr -- ior` | standalone, RomWBW | sector of the SD card (ports 88h-8Fh); `SDSEC!` waits until the card has stored it |
| `IMGSIZE` | `-- ud` | standalone, RomWBW | sectors in the mounted image, 0 if none |
| `SDSIZE` | `-- ud` | standalone, RomWBW | sectors on the SD card, 0 if there is no card or its size is unknown |
| `CPMSEC@` `CPMSEC!` | `ud addr -- ior` | CP/M | sector of the block file |
| `CPMSIZE` | `-- ud` | CP/M | sectors in the block file |
| `LIBSEC@` `LIBSEC!` | `ud addr -- ior` | RomWBW | sector of `FORTH.LIB`; `LIBSEC!` always fails |
| `LIBSIZE` | `-- ud` | RomWBW | sectors in `FORTH.LIB`, 0 if it was not found |

`P@` and `P!` ( `port -- c`, `c port --` ) read and write an I/O port. They are other names for
`PC@` and `PC!`, in every version.

### Where Forth is running

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `PLATFORM` | `-- n` | A constant that tells which version of Forth this is and what it can use |

| Part of `PLATFORM` | Meaning |
|---|---|
| `PLATFORM 63 AND` | 1 standalone, 2 CP/M, 3 RomWBW ROM, 4 the SSP monitor's Forth |
| `PLATFORM 64 AND` | not zero: it uses the CPU's custom instructions |
| `PLATFORM 128 AND` | not zero: it was built for the MrZ80. CamelFORTH then has the words for its hardware, in the next table |

So it is 129 in `camel80.bin`, 193 in `camelf.bin`, 194 in `CAMELF` under CP/M and 195 in the
RomWBW ROM. A version built for another machine has neither 64 nor 128. In the SSP monitor it is
132; of the words in the next table, that Forth has only `PERF-READ`. `PLATFORM` says how the
kernel was built. It does not test the hardware.

```forth
: WHERE  PLATFORM 63 AND  DUP 1 = IF ." standalone" THEN
  DUP 2 = IF ." CP/M" THEN  3 = IF ." RomWBW" THEN ;
```

### The MrZ80's hardware

Every version for the MrZ80 has these.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `MS@` | `-- ud` | Milliseconds since the machine was started |
| `US@` | `-- ud` | Microseconds since then; starts again from 0 every 71.6 minutes |
| `PHYS>MEM` | `ud addr u --` | Copy u bytes from physical address ud to addr |
| `MEM>PHYS` | `ud addr u --` | Copy u bytes from addr to physical address ud; the parameters have the same order |
| `>PHYS` | `n -- ud` | The physical address of block n of the RAM disk |
| `RDSEC@` `RDSEC!` | `ud addr -- ior` | Read or write a 512-byte sector of the RAM disk (ior 0 = done, -1 = failed) |
| `RDSIZE` | `-- ud` | Sectors in the RAM disk |
| `PERF-READ` | `addr --` | Read all performance counters: 96 bytes, as the port gives them ([below](#performance-counters-perf)) |

`MEM>PHYS` writes anywhere in the 128 MB, the memory of the operating system included.

### RomWBW's HBIOS

The CP/M and RomWBW versions have these. They work on any machine with RomWBW.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `SVC` | `hl de bc n -- hl de bc af` | Call HBIOS with these registers: the function in B, usually a unit in C. The status returns in A, the high byte of af: 0 = done. n is not used (8 by custom) |
| `API` | `hl de bc n -- hl de bc af` | Another name for `SVC` |
| `HBIOS?` | `-- f` | True if HBIOS is there. Under a CP/M without RomWBW it is not, and `SVC` stops with `No RomWBW HBIOS here` |

For example, `HEX 0 0 F100 8 SVC 2DROP . DROP DECIMAL` prints RomWBW's version number, `37xx`
for 3.7. RomWBW's *System Guide* lists the functions.

Under CP/M, HBIOS calls go behind CP/M's back. Writing to a disk that CP/M is using can damage
its files.

### More words in the RomWBW version

Its library is compiled when the kernel starts, so the words of "Basics", "`CASE` and stack words"
and "The block system" below are there at once.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `LIB` | `n --` | Compile the text at block n of `FORTH.LIB`, whatever the current volume |
| `see` `disasm` `editor` `screen` `timing` `perf` `mmu` | `--` | Load that package from `FORTH.LIB` |
| `help` | `--` | List the packages and the storage words |

# Words Loaded from Blocks

The kernel is small; the rest comes from the block library when you ask for it.
CamelFORTH is case-sensitive, and the loaders are lowercase: `disasm` *loads* the
disassembler, `DISASM` *runs* it.

| Type | What you get | Blocks |
|------|--------------|--------|
| `INIT` | `DUMP` and other basics, the block system, the line editor and `CASE`; do this first | 0, 1, 64–98, 2, 5–8 |
| `screen` | the full-screen editor, `EDIT` | 9–20 |
| `see` | the decompiler, `SEE` | 21–24 |
| `disasm` | the disassembler, `DISASM` | 30–49 |
| `25 LOAD` | MMU utilities | 25 |
| `27 LOAD` | benchmarks | 27 |
| `50 55 THRU` | Conway's Life on the Dazzler | 50–55 |
| `50 63 THRU` | Life with its benchmark | 50–63 |
| `144 151 THRU` | Conway's Life in color on the bitmap graphics page | 144–151 |
| `152 156 THRU` | after that: the same without machine code, to compare | 152–156 |
| `128 LOAD` | CPU speed | 128 |
| `perf` | the performance counters | 132–142 |
| `50 63 THRU 128 131 THRU` | the Life benchmark at every CPU speed | 50–63, 128–131 |

## Basics (`INIT`)

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `DUMP` | `addr u --` | Show memory as hex bytes and characters |
| `DUMPW` | `addr u --` | The same, as 16-bit words |
| `\` | `--` | Comment to the end of the line |
| `.(` | `--` | Print text up to `)` while loading |
| `ERASE` `BLANK` | `addr u --` | Fill memory with zeros, or spaces |
| `ON` `OFF` | `a-addr --` | Store true or false in a variable |
| `.R` `U.R` | `n1 n2 --` | Print n1 right-aligned in n2 columns, signed or unsigned |
| `UD.R` | `ud n --` | The same for an unsigned double |
| `-TRAILING` | `addr u1 -- addr u2` | Drop trailing spaces |
| `.BASE` | `--` | Show the number base, in decimal |

## `CASE` and stack words (`INIT`)

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `CASE` `OF` `ENDOF` `ENDCASE` | | The usual multi-way branch |
| `?OF` | `flag --` | As `OF`, but takes any flag instead of comparing |
| `PICK` | `xu ... x0 u -- xu ... x0 xu` | Copy the u-th item |
| `ROLL` | `xu ... x0 u -- ... x0 xu` | Move the u-th item to the top |

## Looking at code (`see`, `disasm`)

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `SEE` | `"name" --` | Show a word's definition as source |
| `SEEA` | `"name" --` | The same, with addresses |
| `DISASM` | `addr n --` | Disassemble n Z-80 instructions from addr |

## Editors

The line editor (`blocks`) works on the block last shown:

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `LIST` | `n --` | Show block n |
| `L` `>>` `<<` | `--` | Show the current, next or previous block |
| `P` | `row "text" --` | Replace a row with the rest of the line |
| `DL` | `row --` | Blank a row |
| `CP` `MV` | `row1 row2 --` | Copy or move a row |
| `EB` | `n --` | Blank block n |
| `COPY` | `n1 n2 --` | Copy block n1 to n2 |
| `INDEX` | `n1 n2 --` | List the first row of each block |
| `UNDO` | `--` | Forget changes not yet written |

The full-screen editor (`screen`) has one word, `EDIT` (`n --`).

## Timing (`27 LOAD`, or `timing` on RomWBW)

[`MS@` and `US@`](#the-mrz80s-hardware) are in the kernel. The benchmark block adds:

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `timed` `utimed` | `xt -- ud` | Run a word; return the milliseconds or microseconds it took |
| `times` | `xt n --` | Run a word n times, printing each time and the total |
| `bench` | `--` | Run a standard benchmark 50 times (not on RomWBW) |

For example, `' WORDS utimed UD.`

## CPU speed (`128 LOAD`)

`n` is 0 for 10 MHz, 1 for 16.7 and 2 for 25.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `CPU!` | `n --` | Select the speed |
| `CPU@` | `-- n` | The speed that is set |
| `CPU-OSD` | `--` | Go back to the speed set in the OSD |
| `.CPU` | `--` | Print the speed and who chose it |
| `CPU?` | `-- f` | True if the core can do this |
| `.MHZ` | `n --` | Print the speed `n` stands for |

`50 63 THRU 128 131 THRU` adds `LIFE3` (`n --`): the four cases of the Life benchmark,
`n` generations each, at each speed. It prints a table of times and tells whether
the boards came out the same. `L3.` prints the table again.

## Life in color (`144 151 THRU`)

Conway's Life with 160×100 cells of 2×2 pixels, on the bitmap graphics page
([`GRAPHICS.md`](GRAPHICS.md)). The board wraps around at the edges. Green: just born. Gray:
lives on. Red: has just died.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `GLIFE!` | `n seed --` | Put `n` cells at random places (at most 8000) and run until a key is pressed; then the terminal comes back, and the number of generations and the milliseconds for each are printed. The same `seed` gives the same start |
| `GCLEAR` | `--` | An empty board and display |
| `GPLANT` | `x y --` | A live cell in column `x`, 0–159, and row `y`, 0–99. It is drawn with the next generation |
| `GLIFE` | `--` | Run the board as it is until a key is pressed |
| `GRUN` | `n --` | Run `n` generations and leave the display on the screen |
| `GON` `GOFF` | `--` | Show the graphics, or the terminal |
| `GCOLORS` | `dead born died alive --` | Set the colors, 0–255 each: red × 32 + green × 4 + blue, with red and green 0–7 and blue 0–3. Then use `GCLEAR` |

For example, a glider: `GCLEAR 1 0 GPLANT 2 1 GPLANT 0 2 GPLANT 1 2 GPLANT 2 2 GPLANT GLIFE`.
The inner loops are machine code. `152 156 THRU` adds the same in Forth: the same cells,
colors and display, at a tenth to an eighth of the speed.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `FLIFE!` | `n seed --` | As `GLIFE!`, all in Forth |
| `GCOMPARE` | `n --` | Run `n` generations of the same start in Forth and in machine code. Prints the milliseconds a generation for both, and `BOARDS DIFFER` if the results are not the same |
| `GFORTH` `GCODE` | `--` | Choose which one `GLIFE!`, `GLIFE` and `GRUN` use |

After `GRUN` the prompt is behind the display if the video terminal is the console: type
`GOFF` without seeing it.

## Floating point (`fp`)

Single precision numbers, calculated by the machine's floating point unit. One takes two cells on the data
stack, so `2DUP`, `2SWAP`, `2OVER`, `2DROP`, `2@` and `2!` work with it; `r` stands for one below.
[`forth/fpp/README.md`](../forth/fpp/README.md) has more.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `F#` | `"number" -- r` | The number that follows, such as `F# -1.622`; in a definition, compile it. Decimal, up to 9 digits, no exponent |
| `F+` `F-` `F*` `F/` | `r1 r2 -- r` | Calculate |
| `FNEGATE` `FABS` | `r -- r` | Change or remove the sign |
| `FMIN` `FMAX` | `r1 r2 -- r` | The smaller, the larger |
| `FSQRT` | `r -- r` | Square root of 0 or more |
| `FSIN` `FCOS` | `r -- r` | Sine and cosine of an angle in radians |
| `F<` `F>` | `r1 r2 -- f` | Compare; false if one is not a number |
| `F0<` `F0=` | `r -- f` | Negative? Zero? |
| `S>F` `D>F` | `n -- r`, `d -- r` | From an integer |
| `F>S` `F>D` | `r -- n`, `r -- d` | To the nearest integer |
| `FTRUNC>S` | `r -- n` | Toward zero |
| `F.` | `r --` | Print it, with 6 digits |
| `FVARIABLE` | `"name" --` | Two cells of memory for a number, not set |
| `FCONSTANT` | `r "name" --` | A constant |
| `F+!` | `r addr --` | Add to the number at `addr` |
| `FPI` `FPI/2` `F2PI` `F1/2` | `-- r` | π, π/2, 2π, 0.5 |
| `?FPP` | `--` | Stop with a message if the core has no floating point unit |

## LUNAR LANDER (`lander`)

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `LANDER` | `--` | Play. How: [user guide](../USER.md), §14.5 |

## Performance counters (`perf`)

They count what the Z-80 does: cache hits and misses, T-states, instructions, I/O
and more (port `D9h`; [`HARDWARE.md`](../HARDWARE.md), "Performance counters"). The SSP
monitor has the same words, always loaded, at its `F` prompt.

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `PERF-START` | `--` | Begin a measurement |
| `PERF-DELTA` | `--` | End it: read the counters and subtract those of `PERF-START`. The result is kept for the words below |
| `.PERF` | `--` | Print the last result, with the cache's hit rates |
| `PERF-STOP` | `--` | `PERF-DELTA .PERF` |
| `PERF@` | `n -- ud` | Counter `n` (0–11) of the last result, for your own arithmetic; all ones if it needs more than 32 bits |
| `PERF-CLEAR` | `--` | Begin a series of measurements |
| `PERF-LAP` | `--` | End a measurement as `PERF-DELTA` does and add it to the series; prints nothing |
| `.PERF-LAPS` | `--` | Print the number of runs and each counter's average, least and most |
| `PERF-RESET` | `--` | Set the counters to zero. Measuring does not need it |
| `PERF?` | `-- f` | True if the core has the counters |

```forth
: TEST  PERF-START  1000 0 DO I DROP LOOP  PERF-STOP ;
TEST
: RUNS  PERF-CLEAR  20 0 DO  PERF-START WORDS PERF-LAP  LOOP  .PERF-LAPS ;
RUNS
```

- Use them inside a definition. Typed at the prompt, they also measure the interpreter.
- The cost of measuring is subtracted: nothing between start and stop gives 0
  instructions. The cache counts can still differ by a few from one run to the next.
- Interrupt handlers that run meanwhile are counted.

In the SSP monitor there are also words for breakpoint hooks: `BP-PERF-START`,
`BP-PERF-STOP`, `BP-PERF-LAP` and `BP-PERF-BREAK` ([`USER.md`](../USER.md), §12.3).

## The block system

`INIT` loads the block system (blocks 64-98). Its source loader is shared with the SSP
monitor. [`FORTH-STORAGE.md`](FORTH-STORAGE.md) explains units, volumes and disks, and
[`forth/storage/README.md`](../forth/storage/README.md) the disk layout.

### Blocks and volumes

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `BLOCK` | `n -- addr` | Block n of the current volume, read if need be |
| `BUFFER` | `n -- addr` | A buffer for block n, not read |
| `UPDATE` | `--` | Mark the last block as changed |
| `SAVE-BUFFERS` `FLUSH` | `--` | Write changed blocks (`FLUSH` also empties the buffers) |
| `EMPTY-BUFFERS` | `--` | Forget all buffers, changed or not |
| `VOLUME` | `s u --` | Use slice s of unit u (`META`, -1: the metadata area; 0 on a fixed unit) |
| `VOL.` | `--` | Show the current volume |
| `.UNITS` | `--` | Show each unit: its name, and its blocks or slices |
| `MOUNT` | `u --` | Write changed blocks, then read unit u's partition table and header. The current volume stays the same; if it is no longer there, `BLOCK`, `LOAD` and the rest say `NO SUCH VOLUME` |
| `UNIT!` | `rd wr sz kind u --` | Register a unit (kind 1 fixed, 2 MBR disk) |
| `BLK-INIT` | `--` | Register the platform's units, use unit 0 |

### Loading source

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `LOAD` | `i*x n -- j*x` | Interpret block n: 16 rows of 64 characters |
| `THRU` | `i*x n1 n2 -- j*x` | `LOAD` blocks n1 to n2 |
| `LIST` | `n --` | Show block n |
| `LOADT` | `i*x n -- j*x` | Interpret text from block n on: lines end with LF (or CR LF), the text with a NUL or a Ctrl-Z |
| `LISTT` | `n --` | Show such text |
| `LIB-THRU` | `n1 n2 --` | `THRU` on the block library, whatever the current volume (not on RomWBW, which has `LIB`) |

### The Forth partition

| Word | Stack Effect | Description |
|------|--------------|-------------|
| `NEWMBR` | `u --` | Give a disk with no partition table an empty one |
| `MKPART` | `n u --` | Add an n-slice Forth partition in free space; the unit is then unmounted until `FORMAT` |
| `FORMAT` | `u --` | Write the header and an empty slice table |
| `REFORMAT` | `u --` | `FORMAT` over an existing header |
| `SLICES` | `-- n` | Slices on the current volume's unit |
| `.SLICES` | `--` | List them: label, generation (says so if the current volume is not on a disk) |
| `.PARTS` | `u --` | Show unit u's MBR partition table: slot, type (hex), start sector, sectors |
| `LABEL@` `LABEL!` | `s -- addr u` `addr u s --` | Slice s's label (16 characters) |
| `GEN@` `GEN!` | `s -- ud` `ud s --` | Slice s's generation number |
| `SFLAGS@` `SFLAGS!` | `s -- u` `u s --` | Slice s's flags |
