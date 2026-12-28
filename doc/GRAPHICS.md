# Bitmap graphics

A full-color picture of 320×200 or 320×180 pixels, in memory that the Z-80 reads and
writes directly. This guide is for writing programs that draw. To see what it can do
first:

- `MZSHOW` shows a PNG picture ([user guide](../USER.md), §9.2).
- `GFXDEMO` shows test pictures and scrolling. It comes as a CP/M program,
  `diags/gfxdemo.com`, and as a boot image, `diags/gfxdemo.bin`.
- `GLIFE!` in CamelFORTH is the Game of Life in color ([user guide](../USER.md), §14.1).

## 1. The page

The picture takes the place of the terminal on the screen, and gives it back when it is
turned off. The screen shows the first of these that is on:

1. the SSP monitor's screen
2. the bitmap
3. the [Dazzler](DAZZLER.md)
4. the terminal

- The terminal goes on working underneath, scrollback included, and keeps the keyboard.
- **Getting the screen back** from a program that left its picture up: `MZINFO DZOFF`
  from CP/M, or the OSD's **Reset**. **Enter SSP Monitor** also takes the screen.

| Size | Pixels | On the screen |
|---|---|---|
| 0 | 320×200 | twice the size, 640×400 in the middle, below the title line |
| 1 | 320×180 | three times the size: the whole picture. The title line is hidden meanwhile |

Pixels are square in both sizes. The screen itself is 960×540.

## 2. Color

One byte is one pixel:

| Bits | |
|---|---|
| 7:5 | red, 0–7 |
| 4:2 | green, 0–7 |
| 1:0 | blue, 0–3 |

`$00` is black, `$FF` white, `$E0` red, `$1C` green and `$03` blue. The colors are fixed.

## 3. Memory

The picture is in the 64 KB of on-chip RAM, physical address `$8000000`: MMU pages 8192 to
8195 (`$2000`–`$2003`). There are 204 rows of 320 bytes, **51 rows in each 16 KB page**,
so that no row is split between two pages:

| Page | Rows |
|---|---|
| `$2000` | 0–50 |
| `$2001` | 51–101 |
| `$2002` | 102–152 |
| `$2003` | 153–203 |

```
page   = $2000 + row / 51
offset = (row mod 51) * 320 + x
```

The last 64 bytes of each page are not shown. The memory has no wait states at any CPU
speed. Neither a reset nor turning the picture off changes it.

It is also where a boot image goes with **Boot Load Target = Block RAM**, so a program
loaded that way must not draw over itself.

## 4. Ports

| Port | R/W | Function |
|---|---|---|
| `$DC` | R/W | Control. Bit 7: show the picture. Bit 0: size. Write 0 to the others; they read 0 |
| `$DD` | R | Status. Bit 7: 1 while no line of the picture is being drawn. The others read 0 |
| `$DE` | R/W | First row, 0–203: the row of the memory at the top of the screen. Larger values are ignored |
| `$DF` | | Reserved, reads 0 |

A machine reset sets all of them to 0.

**Is it there?** Write 0 to `$DC` and read it back: 0 means yes. A core without the bitmap
page gives `$FF`.

## 5. Drawing

A program needs one free 16 KB frame of its address space. **Under RomWBW use frame 2,
`$8000`–`$BFFF`:**

- HBIOS changes frames 0 and 1 itself, also in interrupts, and the system is in frame 3.
- Keep the program's code, stack and disk buffers below `$8000`.
- Read the frame's page from `$B2` and `$B6` first. Put it back before every BDOS or HBIOS
  call, and before the program ends.

This program for CP/M draws 200 rows of colored stripes and waits for a key:

```asm
        .z80
        aseg
        org     100h
        xor     a
        out     (0DCh),a        ; picture off, size 0
        in      a,(0DCh)
        or      a
        ret     nz              ; there is no bitmap page
        out     (0DEh),a        ; row 0 at the top
        in      a,(0B2h)        ; the page that belongs in frame 2
        ld      (own),a
        in      a,(0B6h)
        ld      (own+1),a

        ld      b,200
row:    push    bc
        ld      a,b
        dec     a
        call    ROWADR
        ld      bc,320
pixel:  ld      (hl),c
        inc     hl
        dec     bc
        ld      a,b
        or      c
        jr      nz,pixel
        pop     bc
        djnz    row

        ld      a,(own)
        out     (0B2h),a
        ld      a,(own+1)
        out     (0B6h),a
        ld      a,80h
        out     (0DCh),a        ; show it
        ld      c,1
        call    5               ; wait for a key
        xor     a
        out     (0DCh),a        ; the terminal again
        ret
own:    ds      2

; A = row in memory, 0-203.  Maps its page at 8000h; HL = address of its first pixel.
; Uses AF, C, DE.
ROWADR: ld      c,0
RA1:    sub     51
        jr      c,RA2
        inc     c               ; C = page, 0-3
        jr      RA1
RA2:    add     a,51            ; A = row within the page, 0-50
        ld      h,a
        ld      l,0             ; HL = row * 256
        ld      d,h
        ld      e,l
        srl     d
        rr      e
        srl     d
        rr      e               ; DE = row * 64
        add     hl,de
        set     7,h             ; the page is at 8000h
        ld      a,c
        out     (0B2h),a        ; low byte first: it clears the high one
        ld      a,20h
        out     (0B6h),a
        ret
        end
```

**Without a free frame:** set the MMU's direct-access pointer, `$B8`–`$BB`, to the physical
address and send bytes to `$BC` with `OTIR` ([hardware reference](../HARDWARE.md), "MMU I/O
register window detail"). HBIOS uses the same pointer, so set it again after every system
call.

## 6. Smooth changes and scrolling

A new value in `$DC` or `$DE` takes effect between two frames, never in the middle of one.
For one change a frame, wait until bit 7 of `$DD` goes from 0 to 1, then write:

```asm
frame:  in      a,(0DDh)
        rla
        jr      c,frame         ; still between two pictures
fr1:    in      a,(0DDh)
        rla
        jr      nc,fr1          ; the picture is being drawn
        ret
```

There are 60 frames a second. Bit 7 then stays 1 for 6.7 ms with 320×200 and 3.2 ms with
320×180.

**Scrolling** needs no copying. Row 203 is followed by row 0, so there are always rows that
are not on the screen: 4 with 320×200, 24 with 320×180. To scroll up a line, draw the new
one in the row after the last shown, then add 1 to the first row, going from 203 to 0. The
last picture of `GFXDEMO` works like this.

**Speed.** `LDIR` moves a byte in 21 T-states, so filling 320×200 takes at least 54 ms at
25 MHz, 81 ms at 16.7 MHz and 134 ms at 10 MHz. That is several frames, and one can watch it
happen. Turn the picture on after drawing it, and then change only parts of it. There is
no room for a second picture of the same size.

## See also

- [`GRAPHICS_DESIGN.md`](GRAPHICS_DESIGN.md): how the page is built, for people working on
  the core
- `testing/gfxdemo.azm`, `utils/mzshow.asm`: complete programs
- `forth/life/glife.azm` and `forth/blocks/144-glife.fth` to `151-glife.fth`: Forth with
  short machine-code words, which draw through the direct-access port
