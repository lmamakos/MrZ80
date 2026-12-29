# Bitmap graphics

A full-color picture of 320×200 or 320×180 pixels, in memory that the Z-80 reads and
writes directly. This guide is for writing programs that draw. To see what it can do
first:

- `MZSHOW` shows a PNG picture ([user guide](../USER.md), §9.2). Section 8 is about making
  pictures for it from your own photos.
- `GFXDEMO` shows test pictures and scrolling (section 7). It is on the MrZ80
  utilities disk for CP/M, and comes as a boot image, `diags/gfxdemo.bin`.
- `GLIFE!` in CamelFORTH is the Game of Life in color ([user guide](../USER.md), §14.1).

The [Dazzler](DAZZLER.md) is a bitmap display as well, with far fewer and larger squares. In this
guide "the bitmap" is always the full-color one.

## 1. The page

The picture takes the place of the terminal on the screen, and gives it back when it is
turned off. The screen shows the first of these that is on:

1. the SSP monitor's screen
2. the bitmap, or the [TMS9918A](../HARDWARE.md)'s picture, whichever was turned on last
3. the [Dazzler](DAZZLER.md)
4. the terminal

- The terminal goes on working underneath, scrollback included, and keeps the keyboard.
- **Getting the screen back** from a program that left its picture up: `MZINFO DZOFF`
  from CP/M, or the OSD's **Graphics Device → Off**, then back to **Auto**, or **Reset**. **Enter SSP Monitor** also takes the screen.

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
| `$DE` | R/W | First row, 0–203: the row of the memory at the top of the screen, for scrolling (section 7). Larger values are ignored |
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

## 6. Smooth changes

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

There are 60 frames a second. Each has this much time when bit 7 is 1:

| | 320×200 | 320×180 |
|---|---|---|
| Bit 7 of `$DD` is 1 for | 6.7 ms | 3.2 ms |
| of which a write to `$DC` or `$DE` still counts for the next frame | the first 3.0 ms | the first 1.25 ms |

A later write is not lost: it takes effect one frame later. So prepare everything first, call
`frame`, and then write the ports at once. If you change both `$DC` and `$DE`, write them one
right after the other, or a frame may show one new value with one old.

**Speed.** `LDIR` moves a byte in 21 T-states, so filling 320×200 takes at least 54 ms at
25 MHz, 81 ms at 16.7 MHz and 134 ms at 10 MHz. That is several frames, and one can watch it
happen. Turn the picture on after drawing it, and then change only parts of it. There is
no room for a second picture of the same size.

## 7. Scrolling

The whole picture moves up or down with one `OUT`, without copying any of it. Port `$DE` says
which row of the memory is at the top of the screen. The others follow, and after row 203
comes row 0:

```
row in memory = (first row + line on the screen) mod 204
```

The memory has 204 rows, so some are always off the screen: **4 with 320×200, 24 with
320×180**. They come after the last row shown. For 320×200:

| `$DE` | On the screen, top to bottom | Off the screen |
|---|---|---|
| 0 | 0–199 | 200–203 |
| 1 | 1–200 | 201–203, 0 |
| 10 | 10–203, 0–5 | 6–9 |
| 203 | 203, 0–198 | 199–202 |

**To scroll up by one row,** so that a new one appears at the bottom:

1. Draw the new row in the first one off the screen. Nobody sees this, so it may take as long
   as it needs.
2. Wait for the end of the frame.
3. Add 1 to `$DE`, with 0 after 203.

The row that was at the top is now off the screen, ready to be used again. **To scroll down,**
draw in the row before the first one, then make that the first.

These routines do both. They use `ROWADR` (section 5) and `frame` (section 6). `NEWROW` is
yours: it writes the 320 pixels of the new row at HL.

```asm
HEIGHT  equ     200             ; or 180, with bit 0 of 0DCh set

; Up by one row
UP:     ld      a,HEIGHT        ; the row after the last one shown
        call    LINE
        call    ROWADR
        call    NEWROW
        call    frame
        ld      a,1
        call    LINE            ; the second row shown becomes the first
SHOW:   ld      (top),a
        out     (0DEh),a
        ret

; Down by one row
DOWN:   ld      a,203           ; 203 rows further is one row back
        call    LINE
        push    af
        call    ROWADR
        call    NEWROW
        call    frame
        pop     af
        jr      SHOW

; A = line, counted from the top of the screen -> A = its row in memory.  Uses HL.
LINE:   ld      hl,top
        add     a,(hl)
        jr      c,LI1           ; 256 or more
        cp      204
        ret     c
LI1:    sub     204
        ret
top:    db      0               ; what is in 0DEh
```

Before the first call, draw the picture, and write 0 to `$DE` as well as to `top`: the port
keeps its value from one program to the next. `UP` and `DOWN` leave the picture in frame 2,
so put back the frame's own page before a BDOS call (section 5).

- **Speed.** One row a frame is 60 rows a second: a whole 320×200 screen in 3.3 seconds. A row
  takes 0.27 ms to draw with `LDIR` at 25 MHz, and 0.67 ms at 10 MHz.
- **Faster:** draw several new rows, lines `HEIGHT`, `HEIGHT`+1 and so on, then move by that
  many at once. The limit is the number of rows off the screen, 4 or 24 a frame.
- **Text:** a line of characters 8 pixels high fits off the screen with 320×180. With 320×200
  draw it in two halves, or one row of pixels for each row that you scroll.
- **Drawing on a picture that has been scrolled:** pass the line on the screen through `LINE`
  before `ROWADR`.
- **Values from 204 to 255 are ignored,** so a program that forgets to go from 203 to 0 stops
  scrolling for a while. The sum of first row and line can be more than 255, which `LINE` takes
  care of.
- **Everything moves together.** A heading that should stay in place has to be drawn again
  at every step. There is no sideways scrolling: that means redrawing the rows.

The last two pictures of `GFXDEMO` work like this. One moves up and down through all 204 rows
without drawing anything, the other draws a new row in every frame.

## 8. Pictures for `MZSHOW`

`MZSHOW` reads one kind of PNG file:

| | |
|---|---|
| Size | exactly 320×200 or 320×180 pixels. It does not scale or crop |
| Color type | 3, "palette" or "indexed color", with up to 256 colors |
| Bit depth | 8 bits per pixel, also when there are only a few colors |
| Interlacing | none |

It refuses RGB, grayscale and RGBA files, and palettes with 1, 2 or 4 bits per pixel, with a
message that says what the file must be. Any compression level and any row filters will do.
Transparency, gamma and color profiles are ignored.

The palette can hold any colors, but `MZSHOW` shows each one as the nearest of the
display's 256 (section 2). In a photo that turns smooth areas into bands. The commands below
avoid it: they dither the picture, using only colors that the display has.

`file` tells whether a picture is right:

```
$ file photo.png
photo.png: PNG image data, 320 x 200, 8-bit colormap, non-interlaced
```

### From a JPEG, with ImageMagick

Make a file with the display's 256 colors. This is needed only once:

```bash
magick -size 16x16 xc: -fx 'channel(floor(j/2)/7, (j%2*4+floor(i/4))/7, (i%4)/3)' colors.png
```

Then, for each picture:

```bash
magick photo.jpg -auto-orient -resize 320x200^ -gravity center -extent 320x200 -dither FloydSteinberg -remap colors.png -interlace none -strip PNG8:photo.png
```

- This fills the screen and cuts off what is too wide or too high. To keep the whole
  picture, with black borders, use `-resize 320x200 -background black` in place of
  `-resize 320x200^`.
- For 320×180, change both sizes.
- `PNG8:` is what makes it an 8-bit palette file, so do not leave it out.
- The original can be any format that ImageMagick reads, PNG included.
- In ImageMagick 6 the command is `convert` instead of `magick`.

### From a JPEG, with Netpbm

```bash
jpegtopnm photo.jpg | pamscale -xyfill 320 200 | pamcut -width 320 -height 200 | ppmdither -red 8 -green 8 -blue 4 | pnmtopng > photo.png
```

- This cuts off what is too wide on the right, and what is too high at the bottom. To keep
  the whole picture, use `pamscale -xyfit 320 200 | pnmpad -black -width 320 -height 200` in
  place of `pamscale` and `pamcut`.
- For another format, start with its converter, such as `pngtopnm`.
- **With 16 colors or fewer, `pnmtopng` writes fewer than 8 bits per pixel**, and `MZSHOW`
  refuses the file. That happens with black-and-white photos and simple drawings. Use
  ImageMagick for those, or repair the file with it: `magick photo.png PNG8:fixed.png`.

The dither pattern of `ppmdither` is a regular grid, and the files are smaller: about 17 KB
for a photo, against 30 KB with the ImageMagick command.

### On the MrZ80

Give the file a CP/M name, up to 8 characters and `.PNG`. Copy it to a disk with `cpmtools`
([user guide](../USER.md), §8.1) or send it with ZModem (§9.1). Then `MZSHOW PHOTO` shows it.

## See also

- [`GRAPHICS_DESIGN.md`](GRAPHICS_DESIGN.md): how the page is built, for people working on
  the core
- `testing/gfxdemo.azm`, `utils/mzshow.asm`: complete programs
- `forth/life/glife.azm` and `forth/blocks/144-glife.fth` to `151-glife.fth`: Forth with
  short machine-code words, which draw through the direct-access port
