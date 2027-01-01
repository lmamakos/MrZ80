# North Star BASIC for CP/M.  FPBASIC is assembled from fpbasic.azm.  The seven other programs are made
# from IMAGE, a copy of the North Star disk "DOS/BASIC 2.1.1" (README.md says where to find it).  Put it
# here as D01B02.NSI, or name it:
#
#     make                        build/FPBASIC.COM, and the seven others if the copy is there
#     make IMAGE=~/D01B02.NSI     all eight
#     make verify                 fpbasic.azm without its switches has to be North Star's program
#     make check                  verify, and test the programs in the emulator
#     make source                 make fpbasic.azm again, from IMAGE and fpbasic.ann

IMAGE ?= D01B02.NSI
HAVE = test -f "$(IMAGE)" || { echo 'no $(IMAGE): make IMAGE=file.NSI (see README.md)'; exit 1; }
ASM = ../tools/z80asm.sh

# Assemble $(1) as North Star had it, for 1000h and for 0000h: build/orig1.bin and build/orig0.bin
define original
	$(ASM) -o build/orig1 $(1)
	sed -e 's/^\(ORIGIN  equ     \)1000h/\10000h/' -e 's/^\(DOS     equ     \)0100h/\10000h/' $(1) > build/orig0.azm
	$(ASM) -o build/orig0 build/orig0.azm
endef

.PHONY: all verify check source clean
# an IMAGE that was named has to exist
all: build/FPBASIC.COM $(if $(wildcard $(IMAGE))$(filter-out file,$(origin IMAGE)),build/NSBASIC.COM)

build/FPBASIC.COM: fpbasic.azm build/nsdos.bin mknsbasic.py
	$(ASM) -D PORTS=1 -D CPMDOS=1 -o build/fpbasic fpbasic.azm
	./mknsbasic.py --join build/fpbasic.bin -o $@

# one run makes all seven, and FPDISK for the tests
build/NSBASIC.COM: build/nsdos.bin mknsbasic.py $(wildcard $(IMAGE))
	@$(HAVE)
	./mknsbasic.py "$(IMAGE)" -o build

build/nsdos.bin: nsdos.azm
	mkdir -p build
	$(ASM) -o build/nsdos nsdos.azm

# The disk has FPBASIC twice, for two addresses.  fpbasic.sha256 has the checksums of both.
verify:
	mkdir -p build
	$(call original,fpbasic.azm)
	cd build && sha256sum -c ../fpbasic.sha256

check: all verify
	python3 check.py

# Compared with the disk itself before it takes the place of the old one
source:
	@$(HAVE)
	mkdir -p build
	./disasm.py "$(IMAGE)" -o build/new.azm
	$(call original,build/new.azm)
	./disasm.py "$(IMAGE)" --compare build/orig1.bin build/orig0.bin
	cp build/new.azm fpbasic.azm

clean:
	rm -rf build
