# Floating point unit

The MrZ80 has a floating point unit that the Z-80 uses through two I/O ports. It calculates with two
kinds of numbers:

- **Single precision:** the 32-bit binary format of IEEE 754, called `float` in C.
- **Decimal,** with 2 to 14 digits: the format, the commands and the rounding of North Star's floating point board
  FPB-A, made for S-100 computers in the 1970s.

It also converts between the two, and between single precision and 32-bit integers.

Sections 1 to 6 are for programs that use the unit. Sections 7 to 10 describe the hardware, for changing it or for
using it in another design. CamelFORTH has ready-made words: [`forth/fpp/README.md`](../forth/fpp/README.md).

Commands, status values and bytes are hexadecimal. Bytes are listed in the order in which they are sent or received.

## 1. The ports

| Port | Write | Read |
|---|---|---|
| `$DA` | The command, then the bytes of the operands | `00` until the result is ready; then the status, once; then the bytes of the result |
| `$DB` | Any value: give up whatever is going on, and expect a command | The state. Bit 7: finished, the status is waiting. Bit 0: ready for a command or operand byte. The other bits are 0 |

Reading `$DB` changes nothing, so a debugger can look at any time.

One operation:

1. Write any value to `$DB`.
2. Write the command to `$DA`, then all operand bytes. **The right operand goes first.** There is no need to wait
   between bytes.
3. Read `$DA` until bit 7 is set. That byte is the status.
4. Read the result from `$DA`, all bytes one after the other.

Things to know:

- **Always wait for bit 7.** The unit finishes within 3 µs (section 6), often before the Z-80 can ask, but
  not always.
- **The status can be read only once.** After the last result byte, and before the first operation, `$DA` gives `00`:
  a program that waits for bit 7 then waits forever.
- **An interrupt routine must not use the unit** while the main program may be using it. There is
  only one, and its state cannot be saved.
- **To find out whether the unit is there,** write to `$DB` and read it back: `01`. A core without it gives `FF`.
- Software written for the FPB-A itself does not run unchanged. It expects the board in the memory, where it watches
  the bus. The bytes and their order are the same, so only the routines that move them have to be changed.

## 2. Commands

`P` is the number of decimal digits: `2`, `4`, `6`, `8`, `A`, `C` or `E`.

| Command | Operation | Bytes in | Bytes out |
|---|---|---|---|
| `01` | single: left + right | right, left: 4 each | 4 |
| `02` | single: left − right | right, left: 4 each | 4 |
| `03` | single: left × right | right, left: 4 each | 4 |
| `04` | single: left ÷ right | right, left: 4 each | 4 |
| `05` | compare singles | right, left: 4 each | 1 |
| `06` | integer to single | 4 | 4 |
| `07` | single to integer, to the nearest | 4 | 4 |
| `08` | single to integer, toward zero, as a cast in C | 4 | 4 |
| `P1` | decimal: left + right | right, left: 1 + P/2 each | 1 + P/2 |
| `P2` | decimal: left − right | right, left: 1 + P/2 each | 1 + P/2 |
| `P3` | decimal: left × right | right, left: 1 + P/2 each | 1 + P/2 |
| `P4` | decimal: left ÷ right | right, left: 1 + P/2 each | 1 + P/2 |
| `P5` | decimal to single | 1 + P/2 | 4 |
| `P6` | single to decimal | 4 | 1 + P/2 |

Command `05` answers `00` for equal, `01` for left greater, `FF` for left less, and `02` if one of the two is not a
number.

There is no square root. Three steps of Newton's method are enough for a single; `FSQRT` in
[`forth/fpp/fp.fth`](../forth/fpp/fp.fth) is an example.

## 3. Numbers

### Single precision and integers

Four bytes, the lowest first, as in the memory of a Z-80. 1.0 is `00 00 80 3F`. Integers are signed: −1 is
`FF FF FF FF`.

### Decimal

| Byte | Contents |
|---|---|
| 0 | Bit 7: the sign, 1 = negative. Bits 6-0: the exponent, a power of ten, plus 64 |
| 1 | The last two digits |
| … | … |
| P/2 | The first two digits |

- The value is 0.d₁d₂d₃… × 10^(exponent − 64). The exponent runs from `01` (−63) to `7F` (+63).
- An exponent of 0 means that the number is zero, whatever the other bits are. The unit itself gives all bytes `00`.
- The first digit of any other number must not be 0. In results it never is.

With 6 digits, 1 is `41 00 00 10` and −0.987654 × 10⁻⁹ is `B7 54 76 98`.

North Star stores a number the other way round, with the exponent at the highest address. For numbers in that form,
`OTDR` sends an operand and `INDR` takes a result in the right order.

## 4. Status

| Bit | 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0 |
|---|---|---|---|---|---|---|---|---|
| | 1 | 0 | 0 | invalid (NV) | overflow (OF) | underflow (UF) | division by zero (DZ) | inexact (NX) |

`AND 1E` leaves the errors. Inexact is not an error: it says that the result was rounded, as most are. The decimal
commands `P1` to `P4` never set bits 4 and 0.

There is always a result to read, also after an error:

| What happened | Single precision | Decimal |
|---|---|---|
| Too large | infinity, OF and NX | zero, OF |
| Too small | zero with the sign, UF and NX | zero, UF |
| A number ÷ 0 | infinity, DZ | zero, DZ |
| 0 ÷ 0 | not a number, NV | zero, DZ |
| ∞ − ∞, ∞ × 0, ∞ ÷ ∞ | not a number, NV | – |

## 5. Examples

A routine for any operation with single precision numbers. It sends 9 bytes and takes 4:

```asm
FPD     equ     0DAh            ; bytes to and from the unit
FPS     equ     0DBh            ; start

DIVIDE: out     (FPS),a         ; a new operation
        ld      hl,PACKET
        ld      bc,9*256+FPD
        otir                    ; the command and both operands
WAIT:   in      a,(FPD)
        or      a
        jp      p,WAIT          ; until bit 7 is set
        ld      hl,RESULT
        ld      bc,4*256+FPD
        inir
        and     1Eh             ; NZ = error
        ret

PACKET: db      04h             ; left / right
        db      00h,00h,40h,40h ; right: 3.0
        db      00h,00h,80h,3Fh ; left:  1.0
RESULT: ds      4               ; AB AA AA 3E = 0.33333334
```

The following operations show the order of the bytes, and are good for a first test of a program:

| Operation | Command | Right operand | Left operand | Status | Result |
|---|---|---|---|---|---|
| 1.0 + 2.0 | `01` | `00 00 00 40` | `00 00 80 3F` | `80` | `00 00 40 40` |
| 1.0 ÷ 3.0 | `04` | `00 00 40 40` | `00 00 80 3F` | `81` | `AB AA AA 3E` |
| 1.0 ÷ 0 | `04` | `00 00 00 00` | `00 00 80 3F` | `82` | `00 00 80 7F` |
| compare 1.0 with 2.0 | `05` | `00 00 00 40` | `00 00 80 3F` | `80` | `FF` |
| integer −1 to single | `06` | | `FF FF FF FF` | `80` | `00 00 80 BF` |
| 2.5 to an integer, nearest | `07` | | `00 00 20 40` | `81` | `02 00 00 00` |
| decimal 0.1 to single, 8 digits | `85` | | `40 00 00 00 10` | `81` | `CD CC CC 3D` |
| single 0.1 to decimal, 8 digits | `86` | | `CD CC CC 3D` | `81` | `40 00 00 00 10` |
| 2 ÷ 3, 8 digits | `84` | `41 00 00 00 30` | `41 00 00 00 20` | `80` | `40 67 66 66 66` |
| −2 × 3 | `63` | `41 00 00 30` | `C1 00 00 20` | `80` | `C1 00 00 60` |
| 0 − 1 | `62` | `41 00 00 10` | `00 00 00 00` | `80` | `C1 00 00 10` |
| 1 − 1 | `62` | `41 00 00 10` | `41 00 00 10` | `80` | `00 00 00 00` |
| 0.1234 × 10³ + 0.5678 × 10⁶ | `41` | `46 78 56` | `43 34 12` | `80` | `46 79 56` |
| 0.5567 × 10⁶ − 0.5511 × 10⁶ | `42` | `46 11 55` | `46 67 55` | `80` | `44 00 56` |
| 0.11 × 0.123457 | `63` | `40 57 34 12` | `40 00 00 11` | `80` | `3F 03 58 13` |
| 0.999999 + 0.0000005, rounded up to 1 | `61` | `3A 00 00 50` | `40 99 99 99` | `80` | `41 00 00 10` |
| 10 − 0.59, 2 digits (rule AR-2) | `22` | `40 59` | `42 10` | `80` | `41 95` |
| too large | `63` | `7F 00 00 50` | `7F 00 00 50` | `88` | `00 00 00 00` |
| too small | `63` | `01 00 00 10` | `01 00 00 10` | `84` | `00 00 00 00` |
| 1 ÷ 0, 6 digits | `64` | `00 00 00 00` | `41 00 00 10` | `82` | `00 00 00 00` |

## 6. Speed

The longest time from the last operand byte until the status is ready:

| Operation | Clocks | At 50 MHz |
|---|---|---|
| Compare | 3 | 0.06 µs |
| Integer to or from single | 5 | 0.1 µs |
| Single × | 6 | 0.12 µs |
| Single + − | 7 | 0.14 µs |
| Single ÷ | 19 | 0.38 µs |
| Decimal, the slowest: 14-digit ÷ | 36 | 0.72 µs |
| Decimal to single | 123 | 2.5 µs |
| Single to decimal | 135 | 2.7 µs |

In practice the time goes into moving the bytes: a multiplication in CamelFORTH takes about 13 µs at 25 MHz, and the unit
works for only 0.12 µs of it.

## 7. The source files

All are in [`Components/FPP/`](../Components/FPP).

| File | Contents |
|---|---|
| `fpp_io.vhd` | The two I/O ports: turns each strobe of the Z-80 into one pulse, and makes the state byte |
| `fpu_port.sv` | The unit: takes the bytes, decodes the command and passes it to one of the next three |
| `fpb_core.sv` | Decimal arithmetic. It has the same interface as `fpu_port` and works alone, too |
| `fp32_core.sv` | Single precision arithmetic, comparison and integers, with a 32-bit interface |
| `fp32_bcd_conv.sv` | Conversion between decimal and single |
| `fpu_model.py`, `fpu_port_tb.sv` | Reference model and testbench for the whole unit |
| `fpb_model.py`, `fpb_core_tb.sv` | The same for `fpb_core` alone |

The unit is plain synthesizable SystemVerilog with one clock: no vendor primitives, block RAM or latches. In
the MrZ80's Cyclone V it takes about 4,100 ALMs and two DSP blocks, and meets 50 MHz with more than 3 ns to spare.

**How the parts calculate:**

- `fpb_core` keeps the digits left-justified, so that every precision uses the same logic. It adds all
  digits at once, multiplies one digit per clock, and divides in two clocks per digit, from a table with 1 to 9 times
  the right operand.
- `fp32_core` multiplies with the DSP blocks and divides two bits per clock.
- `fp32_bcd_conv` holds the number as a fraction of two integers of up to 124 bits and a power of two. Nothing
  is lost before the one rounding at the end.

## 8. Interface of the unit

`fpu_port` and `fpb_core` have the same signals. All of them belong to the rising edge of `clk`.

| Signal | Direction | Width | Function |
|---|---|---|---|
| `clk` | in | 1 | Clock |
| `rst_n` | in | 1 | Synchronous reset, active low |
| `restart` | in | 1 | Start a new operation |
| `wr_en` | in | 1 | Take `wr_data` as the next command or operand byte |
| `wr_data` | in | 8 | The byte |
| `rd_en` | in | 1 | Fetch the next status or result byte |
| `rd_data` | out | 8 | The byte fetched; a register |
| `in_ready` | out | 1 | Command and operand bytes are accepted |
| `done` | out | 1 | The status is waiting. It could request an interrupt; the MrZ80 does not use it so |

An operation goes through these states. For the decimal commands N is 1 + P/2; the other commands take and give as
many bytes as section 2 says, and those with one operand have no LEFT.

| State | A read gives | Leaves it | Next |
|---|---|---|---|
| IDLE | `00` | `restart` | COMMAND |
| COMMAND | `00` | 1 write | RIGHT |
| RIGHT | `00` | N writes | LEFT |
| LEFT | `00` | N writes | COMPUTE |
| COMPUTE | `00` | the calculation ends | STATUS |
| STATUS | the status | 1 read | RESULT |
| RESULT | the next byte | N reads | IDLE |

In every state, `restart` leads to COMMAND.

**Connecting it to a Z-80.** The unit wants exactly one pulse for each byte, but an I/O strobe lasts several clocks.
`fpp_io.vhd` makes the pulse at the beginning of the strobe, also for a read, and `rd_data` then holds until
the next one. With reads done at the end of the strobe, the unit could finish during a read of `00`, and its status would be
lost.

## 9. Rules

The source files and testbenches refer to these rules by their numbers.

### Interface

| Rule | |
|---|---|
| IF-1 | After a reset the unit is in IDLE and `rd_data` is `00`. |
| IF-2 | `restart` works in every state, at any time after the previous operation, and wins over `wr_en` and `rd_en` in the same clock. |
| IF-3 | In COMMAND, RIGHT and LEFT it takes a byte in every clock with `wr_en`. In other states it ignores `wr_en`. |
| IF-4 | `rd_data` changes at the clock edge that sees `rd_en`, and then holds until the next `rd_en`, restart or reset. |
| IF-5 | A read in STATUS gives the status and leads to RESULT. The next reads give the bytes of the result. |
| IF-6 | In any other state a read gives `00` and changes nothing. A read in the clock in which COMPUTE ends does not take the status. |
| IF-7 | COMPUTE lasts at most 40 clocks, whatever the operands are, and at most 160 for a conversion between decimal and single. |

### Decimal arithmetic

The results follow the arithmetic that North Star's manual describes, with its one extra digit for rounding. A board
with the original microcode could give another last digit.

| Rule | Operation | |
|---|---|---|
| AR-1 | + | If one operand is zero, the result is the other. If the exponents differ by more than P, it is the operand with the larger one. |
| AR-2 | + | Otherwise the fraction with the smaller exponent is shifted right by the difference. P + 1 digits of it are kept, and the others are dropped. Then the fractions are added or subtracted, according to the signs. |
| AR-3 | + | The sum is shifted right by one digit after a carry, or left until its first digit is not 0. If all digits are 0, the result is zero. |
| AR-4 | − | The sign of the right operand is changed, and then the two are added. |
| AR-5 | × | If one operand is zero, the result is zero. Otherwise the fractions are multiplied and the exponents added. |
| AR-6 | ÷ | If the right operand is zero, the result is zero with DZ, also for 0 ÷ 0. If only the left one is zero, the result is zero. |
| AR-7 | ÷ | Otherwise the left fraction is divided by the right one, and the exponents are subtracted. |
| AR-8 | × ÷ | The result is negative if the signs differ. |
| AR-9 | all | The result is rounded at the first digit beyond P: 5 or more rounds up, away from zero. If that carries out of the first digit, the result is shifted right by one. |
| AR-10 | all | The exponent is tested after rounding. Above `7F` the result is zero with OF, below `01` zero with UF. |

Because of AR-2 the last digit of a subtraction can differ from the exact result, rounded. With 2 digits, 10 − 0.59
is 9.5 and not 9.4.

### What the manual leaves open

| Rule | Input | What happens |
|---|---|---|
| UN-1 | An operation that section 2 does not have: `P0`, `P7` to `PF`, and `00`, `09` to `0F` | Both operands are taken, and the result is zero without an error. |
| UN-2 | An odd number of digits | One digit less. |
| UN-3 | 0 or 1 digits, except for the commands `01` to `08` | Each operand is one byte, and so is the result: zero without an error. |
| UN-4 | Exponent 0, but other bits set | The number is zero. |
| UN-5 | First digit 0, or digits `A` to `F` | The result is not defined, but the number of bytes and the time limit are kept. |

### Single precision and conversion

| Rule | |
|---|---|
| SP-1 | Singles and integers are transferred with the lowest byte first. |
| SP-2 | A single is rounded to the nearest, and a tie to the even one. A decimal result is rounded as in AR-9. |
| SP-3 | Subnormal operands count as zero. A result too small for a normal number is zero with its sign, with UF and NX. |
| SP-4 | A result that is too large is infinity, with OF and NX. A number other than zero, divided by zero, is infinity with DZ. |
| SP-5 | An invalid operation gives the quiet NaN `7FC00000` and NV. An operand that is a quiet NaN gives the same NaN without NV. |
| SP-6 | Compare gives `00` equal, `01` left greater, `FF` left less, `02` not comparable. |
| SP-7 | An integer that does not fit becomes the largest or smallest one, with NV. A NaN gives `7FFFFFFF` with NV. |
| SP-8 | Infinity becomes the decimal zero with OF, and a NaN the decimal zero with NV. |

`fp32_core` has only this one way of rounding, no subnormal numbers and no square root. A RISC-V processor's floating
point instructions would need all of these.

## 10. Testing

Run this after changing any of the files. It takes about a minute, and needs Verilator, GHDL and the um80
assembler:

```sh
make -C sim fpp
```

- **`fpu_port_tb`** compares the unit with the reference model for 100,000 random operations. It also tests
  restarts and resets in the middle of an operation, reads while it is busy, bytes that nobody asked for, and
  invalid digits.
- **`sim/fpp_check.cpp`** compares it with the floating point hardware and the C library of the computer it runs on, and
  shares nothing with the model.
- **`sim/tb_fpp_z80.asm`** is a Z-80 program that uses the unit through its ports at 10, 16.7 and 25 MHz.

`make -C sim joystick` tests the ports in the complete machine, with a simple stand-in for the unit.

To use the model and the testbench by themselves:

```sh
cd Components/FPP
python3 fpu_model.py 400000 > fpu_vectors.txt
verilator --binary --timing -Wno-fatal --top fpu_port_tb \
    fpu_port_tb.sv fpu_port.sv fpb_core.sv fp32_core.sv fp32_bcd_conv.sv
./obj_dir/Vfpu_port_tb
```

`python3 fpu_model.py --selftest` checks the model itself against numpy and Python's `decimal`.

## 11. Sources

- North Star, *Hardware Floating Point Board FPB-A Manual*,
  [revision 5, 1978](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/northstar/boards/North_Star_Floating_Point_Board_FPB-A_Rev_5_1978.pdf)
- [altairsim](https://github.com/deltecent/altairsim), a simulator with a model of the FPB-A, consulted for what the
  manual leaves open
- IEEE 754, *Standard for Floating-Point Arithmetic*
