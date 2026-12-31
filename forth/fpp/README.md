# Floating point for CamelFORTH

`fp.fth` has words for IEEE single precision numbers, which the MrZ80's floating point unit calculates
(ports `$DA` and `$DB`; [`HARDWARE.md`](../../HARDWARE.md), "Floating point unit"). After `INIT`, load it with
`fp`; it takes 1.9 KB. Under RomWBW, from the RAM disk: `0 3 VOLUME 160 167 THRU`. All the words are in
[`doc/FORTH-GLOSSARY.md`](../../doc/FORTH-GLOSSARY.md).

```forth
F# 1.5 F# 3 F/ F.                           \ 0.5
F# 1.622 FCONSTANT GRAVITY
FVARIABLE HEIGHT
: FALLEN ( r-seconds -- r )  2DUP F* GRAVITY F* F1/2 F* ;
F# 10 FALLEN F.                             \ 81.1
F# 100 HEIGHT 2!  F# -2.5 HEIGHT F+!  HEIGHT 2@ F.    \ 97.5
```

- **A number takes two cells on the data stack**, the high half on top, like a double. There is no
  separate stack. `2DUP`, `2SWAP`, `2OVER`, `2DROP`, `2@`, `2!` and `2>R` move numbers, and `0 0` is zero.
- **`F#` reads a number from the source.** CamelFORTH itself does not know the notation. It takes digits, a
  minus sign and a point; no exponent. With up to 7 digits the result is the nearest single.
- **Precision:** arithmetic is right to the last bit, as in IEEE 754. `FSIN` and `FCOS` are right to about
  0.000003 for angles up to 20, and less exact further out. `F.` prints 6 digits.
- **Errors do not stop the program.** 1 ÷ 0 is `inf`, 0 ÷ 0 is `nan`, and `F.` prints them so. A comparison with
  a `nan` is false.
- `F*` takes about 13 µs at 25 MHz, without memory wait states: nearly all of it is the Z-80 moving the bytes.

## Files

`fp.fth` becomes blocks 160-167 of the block library, with every `make -C forth/blocks`. The routines that
move the bytes are in `fpcode.azm`; `../life/mkcode.py` makes `fpcode.fth` of it, which `fp.fth` includes. Do
not edit `fpcode.fth` or `../blocks/16?-fp.fth`. To test: `../lander/lander_check.py float`.
