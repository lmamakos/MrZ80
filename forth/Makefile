all:	camel80.bin camelf.bin camel80cpm.com camelf.com camel80wbw.bin blocks lib

# The block file blocks/forth.blk: its own Makefile tracks the sources.
blocks:
	$(MAKE) -C blocks

# FORTH.LIB: the same words as text, for the RomWBW version.
lib: blocks
	romwbw/mklib.py

.PHONY: all blocks lib portable clean install wbw-install

# Assembly: all variants share the camel80.azm kernel and differ in -D
# defines.  -D CPM selects the platform file plat-cpm.azm (a CP/M .COM
# at 100h), -D HBIOS plat-hbios.azm (a RomWBW ROM application at 200h);
# without either the kernel INCLUDEs plat-boot.azm (bare metal at 0000h).
# The words for the MrZ80's hardware (mrz80.azm) and for RomWBW's HBIOS
# (romwbw.azm) are in by default; -D MRZ80=0 and -D ROMWBW=0 leave them out.
KERNEL = camel80.azm camel80d.azm camel80h.azm cameltst.azm mrz80.azm romwbw.azm

camel80.rel:	$(KERNEL) plat-boot.azm
	um80 camel80.azm -g -o camel80.rel -l camel80.prn

# CUSTOM: for the custom instructions of the MrZ80's CPU (HARDWARE.md, "Custom CPU
# instructions").  The kernel checks at the start that the CPU has them.
CUSTOM = -D CUSTOM=1

camelf.rel:	$(KERNEL) plat-boot.azm
	um80 camel80.azm $(CUSTOM) -g -o camelf.rel -l camelf.prn

# CP/M variant: a flat binary with ORG 100h baked in by plat-cpm.azm, to
# be copied onto a CP/M disk.  camel80cpm.com runs on any Z-80; camelf.com needs
# the custom instructions, and is the one for the MrZ80.
camel80cpm.rel:	$(KERNEL) plat-cpm.azm
	um80 camel80.azm -D CPM=1 -g -o camel80cpm.rel -l camel80cpm.prn

camelfcpm.rel:	$(KERNEL) plat-cpm.azm
	um80 camel80.azm -D CPM=1 $(CUSTOM) -g -o camelfcpm.rel -l camelfcpm.prn

camelf.com:	camelfcpm.rel	# not from camelf.rel, the bare metal version
	ul80 -p 0 --sym -x -o camelfcpm.hex $<
	objcopy -I ihex -O binary camelfcpm.hex $@ && rm camelfcpm.hex

# RomWBW variant: a ROM application, in the MrZ80's ROM only, so with the custom
# instructions.  objcopy starts the binary at 200h, where the boot loader puts it.
camel80wbw.rel:	$(KERNEL) plat-hbios.azm
	um80 camel80.azm -D HBIOS=1 $(CUSTOM) -g -o camel80wbw.rel -l camel80wbw.prn

# For other machines, without the words for the MrZ80's hardware and without its
# custom instructions: a RomWBW ROM application with its library, and a CP/M
# program.  Not part of `all`; romwbw/portable_check.py tests them.
portable:	camelgen.com camelgenwbw.bin blocks
	romwbw/mklib.py --portable -o romwbw/FORTHGEN.LIB

camelgen.rel:	$(KERNEL) plat-cpm.azm
	um80 camel80.azm -D CPM=1 -D MRZ80=0 -g -o camelgen.rel -l camelgen.prn

camelgenwbw.rel:	$(KERNEL) plat-hbios.azm
	um80 camel80.azm -D HBIOS=1 -D MRZ80=0 -g -o camelgenwbw.rel -l camelgenwbw.prn

# Link + flatten to flat binary, shared by all variants.
%.bin: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex

# objcopy starts the binary at the lowest address: 100h for a .COM.
%.com: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex


clean:
	rm -f  *.prn *.lst *.rel *.sym camel80.bin camelf.bin camel80cpm.com camelf.com camel80wbw.bin camelgen.com camelgenwbw.bin romwbw/FORTH.LIB romwbw/FORTHGEN.LIB
	rm -f  *~

# The RomWBW version goes into the ROM that is built in the RomWBW tree.
ROMWBW ?= $(HOME)/RomWBW

wbw-install:	camel80wbw.bin lib
	mkdir -p $(ROMWBW)/Source/Forth/MrZ80
	cp camel80wbw.bin romwbw/FORTH.LIB $(ROMWBW)/Source/Forth/MrZ80/

install:	camel80.bin camelf.bin blocks
	scp camel80.bin       mister:/media/fat/games/MrZ80/camel80.bin
	scp camelf.bin        mister:/media/fat/games/MrZ80/camelf.bin
	scp blocks/forth.blk  mister:/media/fat/games/MrZ80/forth.ram
