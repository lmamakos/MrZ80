# The MrZ80 web page

`python3 web/build.py` puts `src/` and `media/` together as `web/index.html`: one
file with its pictures, video, fonts and scripts inside, ready to copy to any web
server. It needs `um80`, which assembles the programs the lamps run.

## Changing the pictures

Replace the file in `media/` under the same name, then run `build.py`.

| File | Where it appears |
|------|------------------|
| `bench.mp4` | The opening, after the mist: a silent H.264 loop, 1280 x 720 |
| `bench.webp` | The same scene as a still, shown until the video plays. Use its first frame |
| `lamps.webp` | "How the real panel does it" |

The two pictures in "More color, from the wrong decade" are the ones `MZSHOW` shows, from
`utils/splash/cpm/`.

The mist clears on the front of the machine, so the page has to know where that is
in the opening picture: set `CASE` near the top of `src/page.js` (left, top, width and
height, in pixels of the 1280 x 720 picture). Update the captions and `alt` texts in
`src/page.html` too.

## The rest

- `src/page.html` has all the text, except the CP/M and Forth screens, which are in
  `src/page.js`.
- `src/z80.js` is the Z-80 that drives the lamps. After changing it run
  `python3 web/check_z80.py`, which compares it with the Python `z80` emulator.
- `src/busy.asm`, `count.asm` and `copy.asm` are the programs it runs.
- `src/forth.js` is the miniature Forth.
- The drawings on the Tektronix 4014 are the functions in `ART`, in `src/page.js`.
- Life in color makes the same random start as `4000 1234 GLIFE!`. After changing it in
  `src/page.js`, or the one in `forth/blocks/149-glife.fth`, run `python3 web/check_life.py`.
  It needs a Chromium: set `CHROME` if it is not the one Playwright installs.

The fonts are subsets of Alfa Slab One, Archivo and IBM Plex Mono, all under the
[SIL Open Font License](https://openfontlicense.org/).
