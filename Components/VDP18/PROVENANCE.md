# Components/VDP18: where the files come from

`vdp18` is Arnim Läuger's synthesizable model of the TMS9918A (2006).

| | |
|---|---|
| Upstream | https://github.com/MiSTer-devel/ColecoVision_MiSTer, `rtl/vdp18/` |
| Revision | `a135b11270c899c535e784971fd7b11e72c6f3e0` (2026-12-28) |
| License | in the header of each file: redistribution with the copyright notice, the conditions and the disclaimer |
| Used | `vdp18_pack-p`, `vdp18_ctrl`, `vdp18_addr_mux`, `vdp18_pattern`, `vdp18_sprite` |
| Not used | `vdp18_core`, `_cpuio`, `_clk_gen`, `_hor_vert`, `_col_mux`, `_col_pack-p`: `tms9918.vhd`, written for the MrZ80, takes their place |

Changes:

- `vdp18_ctrl.vhd`: one carriage return removed; otherwise as upstream.
- `vdp18_sprite.vhd`, marked `MrZ80:` in the file:
  - The search for sprites went on for one table entry after the fourth sprite of a line, so
    that the fifth was only noticed when it came next in the table. It now goes on until a
    fifth one is found, or the table ends.
  - A magnified 16×16 sprite with Y = 224 has its last line on the first line of the
    screen. It was not shown.

SHA-256 of the files as upstream:

```
8358e039221ec1ad39bbdf90957ad939f738c556957d796abc656594b0e68eb8  vdp18_addr_mux.vhd
6285e4c61ed023a7fad026d7376ab4ec82a2125c081200a47f4e0fc207fc84e0  vdp18_ctrl.vhd
e4c844f9d5b871a8384e4e96ff14022dc84a9333a5dedfed4692d76c919f5cb8  vdp18_pack-p.vhd
a17f8ec8ea93c2ced5a70a3b9793268792f879ac2505d3e25454c5cecd5a0b48  vdp18_pattern.vhd
b57454a1ce20d3e36b01b87e369becfc2ec856fbb320400fdfc93356b4bb091a  vdp18_sprite.vhd
```
