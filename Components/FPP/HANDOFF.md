# fpu_port: IEEE single precision and North Star decimal arithmetic

`fpu_port` is a floating point unit with a byte interface. In the MrZ80 the Z-80 reaches it at ports `$DA` and `$DB`
([`HARDWARE.md`](../../HARDWARE.md), "Floating point unit"), through `fpp_io.vhd`. This document is about the RTL.

## Files

| File | Purpose |
|---|---|
| `fpu_port.sv` | **Top level.** Byte interface, command decode; instantiates the three units below |
| `fpb_core.sv` | North Star FPB-A decimal arithmetic. Also works alone, with the same pins |
| `fp32_core.sv` | IEEE 754 single precision, plain 32-bit interface |
| `fp32_bcd_conv.sv` | fp32 to and from FPB-A decimal |
| `fpu_port_tb.sv`, `fpu_model.py` | Testbench and reference model for `fpu_port` |
| `fpb_core_tb.sv`, `fpb_model.py` | Same for `fpb_core` alone. `fpu_model.py` imports `fpb_model.py` |
| `fpp_io.vhd` | The Z-80's side: makes one pulse of each I/O strobe, and `DB`'s state byte |

The first four and `fpp_io.vhd` go into the Quartus project.

## Interface

Everything is synchronous to `clk`, designed for 50 MHz. `rst_n` is a synchronous, active-low reset.

1. Pulse `restart`.
2. Write the command byte, then the operand bytes, one `wr_en` pulse each.
3. Pulse `rd_en` until the byte returned has bit 7 set. That byte is the status.
4. Pulse `rd_en` once per result byte.

`rd_data` changes on the clock edge that samples `rd_en`, then holds. `done` is high while a status byte is waiting and can drive an interrupt.

### Commands

`P` is the number of decimal digits: 2, 4, 6, 8, A, C or E.

| Command | Operation | Bytes in | Bytes out |
|---|---|---|---|
| `P1` `P2` `P3` `P4` | FPB-A add, subtract, multiply, divide | right, left: 1+P/2 each | 1+P/2 |
| `01` `02` `03` `04` | fp32 add, subtract, multiply, divide | right, left: 4 each | 4 |
| `05` | fp32 compare left with right | right, left: 4 each | 1 |
| `06` | int32 to fp32 | 4 | 4 |
| `07` | fp32 to int32, nearest | 4 | 4 |
| `08` | fp32 to int32, toward zero (C cast) | 4 | 4 |
| `P5` | BCD to fp32 | 1+P/2 | 4 |
| `P6` | fp32 to BCD | 4 | 1+P/2 |

- The result is always left OP right, and the right operand is sent first.
- fp32 and int32 go least significant byte first. BCD goes sign and exponent byte first, then digit pairs, least significant pair first.
- Compare returns `00` equal, `01` left greater, `FF` left less, `02` unordered (a NaN).

### Status byte

| 7 | 6 | 5 | 4 | 3 | 2 | 1 | 0 |
|---|---|---|---|---|---|---|---|
| RD | 0 | 0 | NV invalid | OF | UF | DZ | NX inexact |

NV and NX are used only by the new commands. FPB-A commands return those bits as 0, as the original did. NX is set by most fp32 arithmetic, so mask with `1E` to test for errors.

### Behavior to know about

- fp32 rounds to nearest, ties to even. Subnormal operands are read as zero, and subnormal results become signed zero with UF and NX.
- fp32 to int32 saturates and sets NV when out of range. NaN gives `7FFFFFFF`.
- fp32 to BCD rounds half up, like the FPB-A. Infinity gives zero with OF; NaN gives zero with NV.

## What simulation covered

| Check | Result |
|---|---|
| `fpu_port`, 400,019 vectors from each of two random seeds (Verilator) | all match |
| `fpu_port`, 15,000 vectors (Icarus Verilog) | all match |
| `fpb_core` alone, 300,013 vectors | all match |
| Reference model against numpy and Python's `decimal` | agrees on about 1.4 million results |
| Restart and reset during every kind of operation, reads while busy, stray writes, invalid BCD digits | pass |
| Planted bugs in the new units | 14 of 15 caught; the other cannot affect the outputs |

Longest time seen from the last operand byte to status ready:

| Operation | Clocks | At 50 MHz |
|---|---|---|
| fp32 compare | 3 | 0.06 µs |
| int32 to or from fp32 | 5 | 0.1 µs |
| fp32 multiply | 6 | 0.12 µs |
| fp32 add, subtract | 7 | 0.14 µs |
| fp32 divide | 19 | 0.38 µs |
| FPB-A, 14-digit divide (its slowest) | 36 | 0.72 µs |
| BCD to fp32 | 123 | 2.5 µs |
| fp32 to BCD | 135 | 2.7 µs |

To rerun:

```
python3 fpu_model.py 400000 > fpu_vectors.txt
verilator --binary --timing -Wno-fatal --top fpu_port_tb \
    fpu_port_tb.sv fpu_port.sv fpb_core.sv fp32_core.sv fp32_bcd_conv.sv
./obj_dir/Vfpu_port_tb
```

`make -C sim fpp` runs this with other seeds, compares the single precision operations with the host's
floating point hardware (`sim/fpp_check.cpp`, which shares nothing with the model), and runs a Z-80 program that uses
the unit through `fpp_io.vhd` at 10, 16.7 and 25 MHz.

## Quartus 17.0, Cyclone V

`fpu_port` on its own, with virtual pins, at 50 MHz and speed grade 7:

| | |
|---|---|
| Logic | 4,064 ALMs, 2,167 registers, 2 DSP blocks, no block RAM |
| Latches | none |
| Setup slack | 3.35 ns at worst |
| Hold slack | 0.15 ns at worst |

The netlist Quartus made of it, without the DSP blocks, was simulated with 540,896 operations: all
match the model. So Quartus understands the size casts, `unique case` and functions the way the simulators do.

## The Z-80's side

- `rd_en` is pulsed at the start of an I/O read, and `rd_data` stays for the rest of it.
- `$DA` moves data; writing to `$DB` pulses `restart`; reading it shows the state without changing it.
- The status must be polled. A conversion takes 2.7 µs, which a fast Z-80 can outrun.
- `done` is not used as an interrupt.

## Values for a test on the board

Bytes are hex, in the order they are sent and received.

| Test | Command | Operands | Status | Result |
|---|---|---|---|---|
| 2 ÷ 3, 8-digit BCD | `84` | `41 00 00 00 30` `41 00 00 00 20` | `80` | `40 67 66 66 66` |
| 1 ÷ 0, 6-digit BCD | `64` | `00 00 00 00` `41 00 00 10` | `82` | `00 00 00 00` |
| 1.0 + 2.0 | `01` | `00 00 00 40` `00 00 80 3F` | `80` | `00 00 40 40` |
| 1.0 ÷ 3.0 | `04` | `00 00 40 40` `00 00 80 3F` | `81` | `AB AA AA 3E` |
| Compare 1.0 with 2.0 | `05` | `00 00 00 40` `00 00 80 3F` | `80` | `FF` |
| int32 −1 to fp32 | `06` | `FF FF FF FF` | `80` | `00 00 80 BF` |
| 2.5 to int32, nearest | `07` | `00 00 20 40` | `81` | `02 00 00 00` |
| BCD 0.1 to fp32, 8 digits | `85` | `40 00 00 00 10` | `81` | `CD CC CC 3D` |
| fp32 0.1 to BCD, 8 digits | `86` | `CD CC CC 3D` | `81` | `40 00 00 00 10` |

## Known limits

- The FPB-A arithmetic follows the manual's description, not the original PROM microcode, so a last digit could differ from a real board.
- `fp32_core` rounds to nearest only. Using it for RISC-V would need the other rounding modes, subnormals and more operations.
- No square root.
