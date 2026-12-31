# FPB-A SystemVerilog core: requirements and specification

Dec 30, 2026 · @Louis Mamakos

## Scope

The core, `fpb_core`, is a synthesizable SystemVerilog module that adds, subtracts, multiplies and divides decimal floating point values of 2 to 14 digits. It exchanges the same bytes, in the same order, as the North Star FPB-A.

**In scope**

- The FPB-A command, operand, status and result byte sequence
- The FPB-A number format, rounding and error behavior
- A synchronous byte interface that an 8-bit Z80 I/O port wrapper can drive

**Out of scope**

- The microcode, the 4-bit data path and the original cycle timing
- S-100 signals, address decoding and capturing operands by watching memory reads
- Z80 bus synchronization and port decoding, which belong to the external wrapper

Unmodified FPBASIC will not run through I/O ports. It expects the board in memory space, watching the bus.

## Data formats

P is the number of digits. Every value, operand or result, is N = 1 + P/2 bytes.

### Command byte

| Bits | Field | Values |
| --- | --- | --- |
| 7–4 | PREC | 2, 4, 6, 8, A, C, E (hex) = P digits |
| 3–0 | OPER | 1 add, 2 subtract, 3 multiply, 4 divide |

The result is always left OP right. Example: a 6-digit divide is `64`.

### Status byte

| Bit | Name | Meaning when 1 |
| --- | --- | --- |
| 7 | RD | Operation done; the next N reads return the result |
| 6–4 | – | Always 0 |
| 3 | OF | Overflow: exponent above +63 |
| 2 | UF | Underflow: exponent below −63 |
| 1 | DZ | Divide by zero |
| 0 | – | Always 0 |

### Floating point value, in transfer order

| Byte | Contents |
| --- | --- |
| 0 | Bit 7 = sign (1 = negative); bits 6–0 = power-of-ten exponent, excess 64 |
| 1 | Least significant BCD digit pair |
| … | … |
| P/2 | Most significant BCD digit pair |

- The value is 0.d₁d₂…d\_P × 10^(EXP − 64), with d₁ the most significant digit. EXP runs from `01` (−63) to `7F` (+63).
- Zero is EXP = 0. The core returns zero as all `00` bytes.
- Non-zero operands must be normalized (d₁ ≠ 0). Non-zero results always are.

Six-digit examples: 1 is `41 00 00 10`; −.987654 × 10⁻⁹ is `B7 54 76 98`.

## Component interface

The core has one clock and three single-cycle strobes: restart, write a byte, read a byte.

| Port | Dir | Width | Function |
| --- | --- | --- | --- |
| `clk` | in | 1 | Clock; all signals are synchronous to its rising edge |
| `rst_n` | in | 1 | Synchronous reset, active low |
| `restart` | in | 1 | Start a new operation (replaces the RESTART memory read) |
| `wr_en` | in | 1 | Take `wr_data` as the next command or operand byte |
| `wr_data` | in | 8 | Byte from the CPU |
| `rd_en` | in | 1 | Fetch the next byte (replaces the DATAIN memory read) |
| `rd_data` | out | 8 | Fetched byte, registered |
| `in_ready` | out | 1 | High in COMMAND, RIGHT and LEFT |
| `done` | out | 1 | High in STATUS: the status byte is waiting. Usable as an interrupt source |

### Transaction protocol

![Diagram: One operation is 2N+1 writes, then N+1 reads (transaction states · N = 1 + P/2)](images/chart-234bcfacb45bf39d.png)

+ IDLE · reads give 00
+ COMMAND · takes 1 byte
+ RIGHT · right operand
+ LEFT · left operand
+ COMPUTE (highlighted) · reads give 00
+ STATUS · gives 1 byte
+ RESULT · gives N bytes
+ A restart in any state abandons the current operation and goes to COMMAND.
+ IDLE → COMMAND: restart
+ COMMAND → RIGHT: 1 write
+ RIGHT → LEFT: N writes
+ LEFT → COMPUTE: N writes
+ COMPUTE → STATUS: finished
+ STATUS → RESULT: 1 read
+ RESULT → IDLE: N reads

| ID | Requirement |
| --- | --- |
| IF-1 | After reset the core shall be in IDLE with `rd_data` = `00`. No dummy operation is needed. |
| IF-2 | `restart` shall work in any state, with no minimum gap after the previous operation, and shall take priority over `wr_en` and `rd_en` in the same clock. |
| IF-3 | The core shall accept a byte on every clock with `wr_en` high in COMMAND, RIGHT or LEFT, and ignore `wr_en` in other states. |
| IF-4 | `rd_data` shall update on the clock edge that samples `rd_en` high, then hold until the next `rd_en`, restart or reset. |
| IF-5 | In STATUS, a read shall return the status byte and move to RESULT. The next N reads shall return the result bytes in transfer order. |
| IF-6 | In any other state, a read shall return `00` and change nothing. A read on the clock where COMPUTE finishes shall not consume the status byte. |
| IF-7 | COMPUTE shall last at most 40 clocks for any input (0.8 µs at 50 MHz). |

### Notes for the Z80 wrapper

- Synchronize the I/O strobes to `clk` and issue exactly one core strobe per Z80 bus cycle.
- Pulse `rd_en` at the **start** of an I/O read, then drive `rd_data` for the rest of it. Pulsing at the end could consume a status byte the CPU never saw.
- Suggested map, two ports: base+0 write = data, base+0 read = status and result, base+1 write = restart.
- With values stored as in the North Star example (exponent at the highest address), `OTDR` sends operands and `INDR` receives results in the right order.

## Arithmetic behavior

Results follow the manual’s digit algorithms, including the limits of its single extra rounding digit.

| ID | Operation | Requirement |
| --- | --- | --- |
| AR-1 | Add | If one operand is zero, return the other. If the exponents differ by more than P, return the operand with the larger exponent. |
| AR-2 | Add | Otherwise shift the smaller-exponent fraction right by the difference, keeping P+1 digits and discarding the rest. Then add or subtract magnitudes according to the signs. |
| AR-3 | Add | Normalize right one digit on carry, or left past leading zeros. An all-zero fraction returns zero. |
| AR-4 | Subtract | Invert the sign of the right operand, then add. |
| AR-5 | Multiply | If either operand is zero, return zero. Otherwise multiply the fractions and add the exponents. |
| AR-6 | Divide | If the right operand is zero, return zero with DZ, including for 0 ÷ 0. If only the left is zero, return zero. |
| AR-7 | Divide | Otherwise divide left by right and subtract the exponents. |
| AR-8 | Multiply, divide | The result is negative when the operand signs differ. |
| AR-9 | All | After normalizing, round half up in magnitude on the first digit beyond P. If rounding carries out, normalize right one digit. |
| AR-10 | All | Test the exponent after rounding. Above `7F`, return zero with OF; below `01`, return zero with UF. |

AR-2 means a subtraction can differ from the exact rounded answer in the last digit. In 2-digit precision, 10 − 0.59 returns 9.5, not 9.4.

### Inputs the manual leaves undefined

| ID | Input | Behavior chosen here |
| --- | --- | --- |
| UN-1 | OPER 0 or 5–F | Take both operands, return zero with no error flag |
| UN-2 | Odd PREC | Use PREC − 1 digits |
| UN-3 | PREC 0 or 1 | N = 1; return zero with no error flag |
| UN-4 | EXP = 0 with other bits set | Treat as zero |
| UN-5 | Unnormalized fraction or digits A–F | Result unspecified, but IF-7 and the byte sequence still hold. Divide must limit each quotient digit to 9 so it cannot loop forever. |

## Single precision extension

`fpu_port` puts IEEE 754 single precision (fp32) and format conversion behind the same pins and protocol. It contains `fpb_core` unchanged. The new commands use codes the FPB-A leaves undefined, so they replace UN-1 and UN-3 for those codes.

| Command | Operation | Bytes in | Bytes out |
| --- | --- | --- | --- |
| `01`–`04` | fp32 add, subtract, multiply, divide | right 4, left 4 | 4 |
| `05` | fp32 compare left with right | right 4, left 4 | 1 |
| `06` | int32 to fp32 | 4 | 4 |
| `07` | fp32 to int32, nearest | 4 | 4 |
| `08` | fp32 to int32, toward zero | 4 | 4 |
| `P5` | P-digit BCD to fp32 | 1 + P/2 | 4 |
| `P6` | fp32 to P-digit BCD | 4 | 1 + P/2 |

| ID | Requirement |
| --- | --- |
| SP-1 | fp32 and int32 values shall transfer least significant byte first. |
| SP-2 | fp32 results shall round to nearest, ties to even. Results in BCD shall round half up, as in AR-9. |
| SP-3 | Subnormal operands shall be read as zero. Results too small for a normal number shall return signed zero with UF and NX. |
| SP-4 | Overflow shall return infinity with OF and NX. A non-zero value divided by zero shall return infinity with DZ. |
| SP-5 | Invalid operations shall return the quiet NaN `7FC00000` with NV. |
| SP-6 | Compare shall return `00` equal, `01` left greater, `FF` left less, `02` unordered. |
| SP-7 | Out-of-range conversion to int32 shall saturate with NV. NaN shall give `7FFFFFFF`. |
| SP-8 | Converting infinity to BCD shall return zero with OF; NaN shall return zero with NV. |
| SP-9 | For these commands, status bit 4 shall be NV (invalid) and bit 0 shall be NX (inexact). |
| SP-10 | Arithmetic, compare and integer conversion shall meet IF-7. BCD conversion shall finish within 160 clocks (3.2 µs at 50 MHz). |

## Implementation constraints

- Synthesizable SystemVerilog (IEEE 1800-2017), one clock domain, no vendor primitives, no latches or tri-states.
- 50 MHz clock. Speed takes priority over area, but no block RAM. Full-width BCD add/subtract, iterating one digit at a time for multiply and divide, meets IF-7 without a hardware multiplier.
- Exponent arithmetic needs at least 9 signed bits so AR-10 can detect both limits.

## Verification

The core is accepted when it passes the vectors below, matches an independent reference model on at least 100,000 random operations across all seven precisions, and passes the protocol tests.

Bytes are hex, in transfer order. The expected values were worked out by hand from the rules above.

| Case | Cmd | Right | Left | Status | Result |
| --- | --- | --- | --- | --- | --- |
| 2 ÷ 3, manual check-out | 84 | 41 00 00 00 30 | 41 00 00 00 20 | 80 | 40 67 66 66 66 |
| .1234×10³ + .5678×10⁶ | 41 | 46 78 56 | 43 34 12 | 80 | 46 79 56 |
| .5567×10⁶ − .5511×10⁶ | 42 | 46 11 55 | 46 67 55 | 80 | 44 00 56 |
| .999999 + .0000005, rounding carry | 61 | 3A 00 00 50 | 40 99 99 99 | 80 | 41 00 00 10 |
| 10 − 0.59, truncated alignment | 22 | 40 59 | 42 10 | 80 | 41 95 |
| .11 × .123457 | 63 | 40 57 34 12 | 40 00 00 11 | 80 | 3F 03 58 13 |
| −2 × 3 | 63 | 41 00 00 30 | C1 00 00 20 | 80 | C1 00 00 60 |
| 0 − 1 | 62 | 41 00 00 10 | 00 00 00 00 | 80 | C1 00 00 10 |
| 1 − 1 | 62 | 41 00 00 10 | 41 00 00 10 | 80 | 00 00 00 00 |
| Overflow | 63 | 7F 00 00 50 | 7F 00 00 50 | 88 | 00 00 00 00 |
| Underflow | 63 | 01 00 00 10 | 01 00 00 10 | 84 | 00 00 00 00 |
| 1 ÷ 0 | 64 | 00 00 00 00 | 41 00 00 10 | 82 | 00 00 00 00 |
| Undefined OPER 0 | 20 | 41 10 | 41 10 | 80 | 00 00 |

Protocol tests: restart in every state, reads while busy, a read on the exact clock COMPUTE finishes, extra writes and reads, back-to-back bytes, reset mid-operation, and the UN-5 inputs.

## Decisions

- Results follow the manual’s described arithmetic. They need not match the original PROM microcode bit for bit.
- The core runs at 50 MHz.
- Speed is preferred over area, and block RAM is avoided.

## Sources

- North Star, *Hardware Floating Point Board FPB-A Manual*, 1977–1980 (the supplied PDF, a text extraction without its figures)
- [North Star FPB-A manual, Revision 5, 1978](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/northstar/boards/North_Star_Floating_Point_Board_FPB-A_Rev_5_1978.pdf): page image, for the status byte layout
- [altairsim](https://github.com/deltecent/altairsim), an open-source simulator with an FPB-A model: cross-check for the undefined-input choices
