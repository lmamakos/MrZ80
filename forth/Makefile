all:	camel80.bin camelf.bin camel80cpm.com blocks

# The block file blocks/forth.blk: its own Makefile tracks the sources.
blocks:
	$(MAKE) -C blocks

.PHONY: all blocks clean install

# Assembly: all variants share the camel80.azm kernel and differ in -D
# defines.  -D CPM selects the platform file plat-cpm.azm (a CP/M .COM
# at 100h); without it the kernel INCLUDEs plat-boot.azm (bare metal
# at 0000h).
KERNEL = camel80.azm camel80d.azm camel80h.azm cameltst.azm

camel80.rel:	$(KERNEL) plat-boot.azm
	um80 camel80.azm -g -o camel80.rel -l camel80.prn

# this version enabled for custom instructions in FPGA T80 CPU:
#   CUSTNEXT = NEXT (ED 92), CUSTRSP = PUSHIX/POPIX return stack ops
#   (ED C5/D5/E5, ED C1/D1/E1), CUSTCF = ENTER/DOVAR code fields
#   (ED 93 00, ED 94 00).  Requires a core with all of them.
camelf.rel:	$(KERNEL) plat-boot.azm
	um80 camel80.azm -D CUSTNEXT=1 -D CUSTRSP=1 -D CUSTCF=1 -g -o camelf.rel -l camelf.prn

# CP/M variant: a flat binary with ORG 100h baked in by plat-cpm.azm, to
# be copied onto a CP/M disk as CAMEL80.COM.
camel80cpm.rel:	$(KERNEL) plat-cpm.azm
	um80 camel80.azm -D CPM=1 -g -o camel80cpm.rel -l camel80cpm.prn

# Link + flatten to flat binary, shared by all variants.
%.bin: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex

# objcopy starts the binary at the lowest address: 100h for a .COM.
%.com: %.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex


clean:
	rm -f  *.prn *.lst *.rel *.sym camel80.bin camelf.bin camel80cpm.com
	rm -f  *~

install:	camel80.bin camelf.bin blocks
	scp camel80.bin       mister:/media/fat/games/MrZ80/camel80.bin
	scp camelf.bin        mister:/media/fat/games/MrZ80/camelf.bin
	scp blocks/forth.blk  mister:/media/fat/games/MrZ80/forth.ram
