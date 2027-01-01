# Documentation index

New here? Start with the [user guide](../USER.md). It takes you from an empty SD card
to a running machine.

## Using the machine

| Document | What you will find |
|----------|--------------------|
| [`USER.md`](../USER.md) | The user guide: installing, the menus, consoles, disks, software, sound, the front panel, the debug monitor, troubleshooting |
| [`OVERVIEW.md`](OVERVIEW.md) | A tour of the whole machine, for the curious |
| [`ARCHITECTURE.md`](ARCHITECTURE.md) | The machine in one block diagram, with its port map |
| [`HARDWARE.md`](../HARDWARE.md) | The reference: every port and register, the memory map, resets, SD card board options |
| [`FORTH-STORAGE.md`](FORTH-STORAGE.md) | Loading and keeping Forth code: blocks, text files, slices, volumes and partitions, for both Forths |
| [`FORTH-GLOSSARY.md`](FORTH-GLOSSARY.md) | Every CamelFORTH word |
| [`custom-forth-instructions.md`](custom-forth-instructions.md) | The extra Z-80 instructions, and what they do for Forth |
| [`GRAPHICS.md`](GRAPHICS.md) | Programming the bitmap graphics: 320×200 with 256 colors |
| [`DAZZLER.md`](DAZZLER.md) | Programming the Cromemco Dazzler color graphics |
| [`FLOATING_POINT.md`](FLOATING_POINT.md) | The floating point unit: programming it, its exact rules, its source files and tests |
| [`BASIC.md`](BASIC.md) | BASIC keywords and example programs |
| [`nsbasic/README.md`](../nsbasic/README.md) | North Star BASIC for CP/M: making it from your own copy of the disk, and using it |
| [Front panel](../Components/FRONTPANEL/README.md) | The LED panel: registers, lamp models, profiles |
| [`fpprofile.md`](../Components/FRONTPANEL/tools/fpprofile.md) | Writing your own LED profiles |
| [`SIGNAL-CAPTURES.md`](SIGNAL-CAPTURES.md) | Which LED can show which signal |

Reference material from elsewhere: *The Undocumented Z80 Documented*
([`z80-documented.pdf`](z80-documented.pdf)), the Cromemco Dazzler manual
([`cromemco_dazzler_manual_text.pdf`](cromemco_dazzler_manual_text.pdf)), and
<http://www.z80.info/>, which has good Z-80 material of every kind.

## Working on the machine

| Document | What you will find |
|----------|--------------------|
| [`BUILDING.md`](BUILDING.md) | Building everything, deploying to a MiSTer, building your own monitor |
| [`AGENTS.md`](../AGENTS.md) | Contributor guide: layout, tools, repository rules |
| [`ROMWBW_PORT.md`](ROMWBW_PORT.md) | How RomWBW is fitted to this machine |
| [`forth/README.md`](../forth/README.md) | The CamelFORTH port; see also its [storage](../forth/storage/README.md) and [disassembler](../forth/disasm/README.md) notes |
| [`t80_reg_debug_vector.md`](t80_reg_debug_vector.md) | How the CPU's registers are brought out for the panel and monitor |
| [`SSP_STATUS.md`](SSP_STATUS.md) | The debug monitor's current state and plans. Start here for monitor work |
| [`SSP_DESIGN.md`](SSP_DESIGN.md) | The debug monitor's design and decisions |
| [`SSP_REGS.md`](SSP_REGS.md) | The monitor's register map, generated from `ssp/regs/ssp_regs.csv`: do not edit |
| [`SSP_PANEL_UX.md`](SSP_PANEL_UX.md) | How the switch panel is meant to behave |
| [`DAZZLER_DESIGN.md`](DAZZLER_DESIGN.md) | How the Dazzler is built and verified |
| [`GRAPHICS_DESIGN.md`](GRAPHICS_DESIGN.md) | How the bitmap graphics page is built and verified |
| [`TMS9918_DESIGN.md`](TMS9918_DESIGN.md) | How the TMS9918A is built and verified, and how it shares memory with the bitmap page |
| [`TERMINAL_DESIGN.md`](TERMINAL_DESIGN.md) | How the video terminal is built and verified: sequences, keys, fonts, title line, scrollback |
| [`TERMINAL_DDR3_DESIGN.md`](TERMINAL_DDR3_DESIGN.md) | How the terminal keeps its text in the board's DDR3 memory |
| [`TEK4014_DESIGN.md`](TEK4014_DESIGN.md) | How the video terminal's Tektronix 4014 is built and verified, and the DDR3 port |
| [`MUXLINK_DESIGN.md`](MUXLINK_DESIGN.md) | A proposed serial expansion using an ESP32 |
| [`SDRAM_REWORK_PLAN.md`](SDRAM_REWORK_PLAN.md), [`SDRAM-review-handoff.md`](SDRAM-review-handoff.md) | The memory system's design work |
| [`SSP_RISCV_REVIEW.md`](SSP_RISCV_REVIEW.md), [`archive/`](archive/README.md) | Older documents, kept for reference |
| [`HISTORY.md`](../HISTORY.md), [`REQUIREMENTS.md`](../REQUIREMENTS.md) | Development history and requirements |
