# PetitBateau FPU — behaviour and known errors

Applies to both `femtorv32_petitbateau.v` (vendored) and
`femtorv32_petitbateau_mrz80.v` (local derivative); both use the unmodified
FPU in `petitbateau.v` (RV32F, single precision). The production SSP core is
Gracilis, which has **no** FPU.

**The FPU is not IEEE 754 compliant, and will not be fixed** (owner decision,
2026-12-07). Use it only where the limits below are acceptable.

## In short

- **Ordinary finite values** (magnitudes well inside ~1e-37 … 1e37): add,
  subtract, multiply, FMA and divide are truncated (rounded toward zero), so
  the last bit may be 1 ULP below IEEE's round-to-nearest. Square root is
  approximate: up to 18 ULP low observed (about 1e-6 relative).
- **Infinity, NaN, overflow, division by zero, square root of zero or a negative
  number, and subnormals** give wrong results, usually a plausible-looking
  finite number. Nothing traps and no exception flag is set.
- **No rounding modes, no exception flags, no FP status register.**

Safe use: keep values in range, guard divisors and square-root arguments
yourself, test for NaN/Infinity with `FCLASS` (never with a compare), and do
not rely on the last bit.

## Rounding

- **Rounding mode ignored.** The instruction's rounding-mode field and the `frm`
  register are both ignored; every arithmetic result is rounded toward zero.
  `1/10` gives 0x3DCCCCCC (IEEE: 0x3DCCCCCD).
- **Float → int always truncates**, whatever mode is requested: `fcvt.w.s` of
  -1.5 gives -1, and of 2.7 with `rne` gives 2. So C's `lrintf`, `lroundf` and
  friends are wrong.
- **Int → float truncates:** 2147483647 gives 0x4EFFFFFF (IEEE: 0x4F000000).
- **Square root is an approximation:** sqrt(2) = 0x3FB504F1 (IEEE 0x3FB504F3);
  sqrt(3) = 0x3FDDB3C5 (IEEE 0x3FDDB3D7).
- **Divide** uses Newton–Raphson. It matched round-toward-zero in every case
  measured, but upstream does not guarantee it.
- **`x − x` gives −0** (IEEE: +0).

## Special values (measured)

| Operation | IEEE | This FPU |
|---|---|---|
| 2¹²⁷ × 4 (overflow) | +Inf | 0 |
| max-float + max-float (overflow) | +Inf | 0x7FFFFFFF (a NaN bit pattern) |
| Inf × 2 | +Inf | 0 |
| Inf + (−Inf) | NaN | −0 |
| 0 × Inf | NaN | 0 |
| 1 / 0 | +Inf | 0x0134B4B5 (≈3.3e-38) |
| 0 / 0 | NaN | 0 |
| sqrt(0) | 0 | 0x204E451A (≈1.7e-19) |
| sqrt(−4) | NaN | 0xBFFFFFB7 (≈ −2.0) |
| sqrt(Inf) | +Inf | 0x600B228D (≈4e19) |

NaN and Infinity are not recognised as such. They are treated as ordinary
numbers with the largest exponent, so a NaN input may or may not come out as
NaN. (`NaN + 1` happened to return NaN.)

## Comparisons, min and max

| Operation | IEEE | This FPU |
|---|---|---|
| `+0 == −0` (`feq`) | 1 | 0 |
| `−0 < +0` (`flt`) | 0 | 1 |
| `NaN == NaN` | 0 | 1 |
| `NaN <= NaN` | 0 | 1 |
| `max(NaN, 1)`, `max(1, NaN)` | 1 | NaN |
| `min(NaN, 1)` | 1 | 1 (by accident) |

C's `isnan(x)` compiles to `feq.s x,x` and therefore **always returns false**.

## Integer conversion

No saturation. Out-of-range values wrap or become garbage:

| Operation | RISC-V | This FPU |
|---|---|---|
| `fcvt.w.s` 1e10 | 0x7FFFFFFF | 0x540BE400 (low 32 bits) |
| `fcvt.w.s` 2³¹ | 0x7FFFFFFF | 0x80000000 |
| `fcvt.w.s` NaN | 0x7FFFFFFF | 0x80000000 |
| `fcvt.w.s` −Inf | 0x80000000 | 0 |
| `fcvt.wu.s` −1.5 | 0 | 1 |
| `fcvt.wu.s` 2³² | 0xFFFFFFFF | 0 |

## Subnormals

Subnormal inputs are treated as zero, and results that would be subnormal
become zero: 2⁻¹²⁶ × 0.5 gives 0, and subnormal + subnormal gives 0. RISC-V
does not allow this flush-to-zero behaviour.

## Status registers and traps

- **No FP CSRs.** `fflags`, `frm` and `fcsr` are not implemented: reads return 0
  and writes are ignored. Software reading `frm` therefore sees
  round-to-nearest, which is not what the hardware does.
- **No exception flags** (invalid, divide-by-zero, overflow, underflow,
  inexact) are ever raised.
- **No illegal-instruction trap:** reserved rounding modes and undefined FP
  encodings execute silently.
- **No enable bit:** the FPU is always on; there is no `mstatus.FS`.

## Exact operations

These copy or inspect bits and are correct, including for NaN, Infinity and
subnormals:

- `FLW`/`FSW` and the compressed `C.FLW`/`C.FSW`/`C.FLWSP`/`C.FSWSP`
- `FMV.X.W`/`FMV.W.X`
- `FSGNJ`/`FSGNJN`/`FSGNJX`
- `FCLASS`

`FLW`/`FSW` must be word-aligned: misaligned addresses are not supported and do
not trap (from reading the code; not measured).

## Software notes

- **C:** GCC's `rv32imf/ilp32f` libraries link. `printf("%f")` widens the
  float to double in software, so printing is exact for the float value.
  `libm` and any code that relies on rounding, Infinity/NaN or `fenv.h`
  inherits the errors above.
- **Forth:** Mecrisp has no floating-point words. The kernel's `f*`, `f/` and
  `f.` are s31.32 **fixed-point** words, unrelated to this FPU.
  `~/mecrisp-quintus/common/fixpt-math-lib.fs` offers fixed-point sqrt, trig,
  log and exp without an FPU.

## Latency

Measured in a call loop, each figure including the two register moves:

| Instruction | Clocks |
|---|---|
| `fmul.s` | 19 |
| `fadd.s` | 23 |
| `fsqrt.s` | 47 |
| `fdiv.s` | 80 |

## How this was measured

2026-12-07: 44 edge cases run on `femtorv32_petitbateau_mrz80.v` in the p1a
Verilator lane (real `ssp_top`, Mecrisp driving inline opcodes). Expected
values: IEEE round-to-nearest-even and RISC-V conversion rules, computed in
Python. Spot checks (`fmul`, `fadd`, `fdiv`, `fsqrt`, FMA, `C.FSW`)
gave bit-identical results on the vendored core. Not covered: an exhaustive
TestFloat run, `FNMADD`/`FNMSUB` rounding, and misaligned access.
