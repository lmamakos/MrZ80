# LUNAR LANDER

How to play: [user guide](../../USER.md), §14.5. This is about how it works.

`lander.fth` is the game. It becomes blocks 168-215 of the block library with every `make -C forth/blocks`, and
needs the floating point words of [`../fpp`](../fpp/README.md) before it. `lcode.azm` has the three routines
that are not Forth: copy to and fill the video memory, and an OR along a row of bytes. Do not
edit `lcode.fth` or `../blocks/*-lander.fth`: they are generated.

## The flight

Position, speed, angle, throttle and fuel are single precision numbers, in meters, seconds and kilograms. For
every picture, `CLOCK` takes the time since the last one from the millisecond counter, and
`PHYSICS` moves everything on by that much:

    a = thrust / mass along the lander's axis, less 1.622 m/s² downward
    x = x + v·t + a·t²/2        v = v + a·t

That is exact while the acceleration is constant, so the time between two pictures does not matter:
without the engine, a fall is right to a few centimeters after 20 seconds, whether it was calculated
in 40 steps or in 1200. With the engine on, only the fuel burned during one picture is neglected, 0.002% of
the mass. If a picture takes longer than half a second, the flight slows down instead of jumping. While
the ground is drawn anew, the clock stands still.

| | |
|---|---|
| Thrust | 45,040 N |
| Fuel flow at full thrust | 14.7 kg/s, for an exhaust speed of 3,060 m/s |
| Mass without fuel | 7,000 kg |
| Fuel at the start | 800 kg on level 1, 40 kg less on each later one, at least 440 kg |

The dots show where the lander will be in 1 to 6 seconds (4 to 24 in the far view) if the engine is off.

The autopilot flies the same controls as a player. It looks for the highest ground on its way, stays 70 m above
it, slows down so that it stops over the pad, and sinks at a speed that depends on the height. It waits until it
is right above the pad and steady before it goes below 20 m.

## The picture

The TMS9918A is in Graphics II mode. Rows 3 to 23 are a bitmap: each place has its own character. The
ground is drawn a column of 8 pixels at a time: a line of the surface, an OR downward to fill it,
then the rock's pattern. There are two views, 8 m and 1 m to a pixel; the near one begins at 120 m and ends at
190 m.

Rows 0 to 2 are text. Letters can be used only in rows 0 to 7, since each third of the screen has its own
character set, and the digits exist in green and in red.

The lander is two sprites of 16×16, for its two colors. `LANDER` draws them at 25 angles and in two sizes when it is
first started, from lists of lines that the floating point unit turns. The flame is a third
sprite, drawn anew every fourth picture. The dots and the Earth are sprites, too. The chip shows only four
of them on a line, so a part of the Earth disappears when the lander passes in front of it.

A picture must be ready in 16.7 ms. The flame, the dots, the autopilot and the instruments take
turns, so that no picture has to do everything.

## Test

`lander_check.py` runs the game in the emulators, in about a minute: the arithmetic, the flight against
the formulas, the autopilot's landings, a crash, the joystick, the time for a picture, and the
versions for CP/M and RomWBW. With `-p DIR` it writes pictures. `tools/gamedev.py` has the models of the
devices, for other programs as well.
