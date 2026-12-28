all:	camel80.bin camelf.bin camel80cpm.com camelf.com camel80wbw.bin blocks lib

# The block file blocks/forth.blk: its own Makefile tracks the sources.
blocks:
	$(MAKE) -C blocks

# FORTH.LIB: the same words as text, for the RomWBW version.
lib: blocks
	romwbw/mklib.py

.PHONY: all blocks lib clean install wbw-install

# Assembly: all variants share the camel80.azm kernel and differ in -D
# defines.  -D CPM selects the platform file plat-cpm.azm (a CP/M .COM
# at 100h), -D HBIOS plat-hbios.azm (a RomWBW ROM application at 200h);
# without either the kernel INCLUDEs plat-boot.azm (bare metal at 0000h).
KERNEL = camel80.azm camel80d.azm camel80h.azm cameltst.azm

camel80.rel:	$(KERNEL) plat-boot.azm ramdisk.azm
	um80 camel80.azm -g -o camel80.rel -l camel80.prn

# this version enabled for custom instructions in FPGA T80 CPU:
#   CUSTNEXT = NEXT (ED 92), CUSTRSP = PUSHIX/POPIX return stack ops
#   (ED C5/D5/E5, ED C1/D1/E1), CUSTCF = ENTER/DOVAR code fields
#   (ED 90, ED 91).  Requires a core with all of them.
CUSTOM = -D CUSTNEXT=1 -D CUSTRSP=1 -D CUSTCF=1

camelf.rel:	$(KERNEL) plat-boot.azm ramdisk.azm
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
camel80wbw.rel:	$(KERNEL) plat-hbios.azm ramdisk.azm
	um80 camel80.azm -D HBIOS=1 $(CUSTOM) -g -o camel80wbw.rel -l camel80wbw.prn

# Link + flatten to flat binary, shared by all variants.
%.bin: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex

# objcopy starts the binary at the lowest address: 100h for a .COM.
%.com: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex


clean:
	rm -f  *.prn *.lst *.rel *.sym camel80.bin camelf.bin camel80cpm.com camelf.com camel80wbw.bin romwbw/FORTH.LIB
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
