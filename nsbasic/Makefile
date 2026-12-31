# North Star BASIC for CP/M.  IMAGE is your copy of the North Star disk "DOS/BASIC 2.1.1"
# (README.md says where to find it).  Put it here as D01B02.NSI, or name it:
#
#     make [IMAGE=~/D01B02.NSI]   build/NSBASIC.COM, FPBASIC.COM and six others
#     make source                 build/fpbasic.azm, the disassembled source of FPBASIC
#     make ports                  build/FPPORT.COM, FPBASIC assembled from that source for the ports
#     make check                  test them in the emulator

IMAGE ?= D01B02.NSI
HAVE = test -f "$(IMAGE)" || { echo 'no $(IMAGE): make IMAGE=file.NSI (see README.md)'; exit 1; }

.PHONY: all check source ports clean
all: build/FPBASIC.COM

# one run makes all eight
build/FPBASIC.COM: build/nsdos.bin mknsbasic.py $(wildcard $(IMAGE))
	@$(HAVE)
	./mknsbasic.py "$(IMAGE)" -o build

build/nsdos.bin: nsdos.azm
	mkdir -p build
	../tools/z80asm.sh -o build/nsdos nsdos.azm

# build/fpbasic.azm: the commented source of FPBASIC.  Assembled for 1000h it must give the FPBASIC on
# the disk, and for 0000h the other copy that is there.
source:
	@$(HAVE)
	mkdir -p build
	rm -f build/fpbasic.bin build/fpbas0.bin
	./disasm.py "$(IMAGE)" -o build/fpbasic.azm
	../tools/z80asm.sh -o build/fpbasic build/fpbasic.azm
	sed -e 's/^\(ORIGIN  equ     \)1000h/\10000h/' -e 's/^\(DOS     equ     \)0100h/\10000h/' build/fpbasic.azm > build/fpbas0.azm
	../tools/z80asm.sh -o build/fpbas0 build/fpbas0.azm
	./disasm.py "$(IMAGE)" --compare build/fpbasic.bin build/fpbas0.bin

# build/FPPORT.COM: FPBASIC assembled from that source, for the floating point unit's ports and CP/M
ports: build/nsdos.bin source
	../tools/z80asm.sh -D PORTS=1 -D CPMDOS=1 -o build/fpport build/fpbasic.azm
	./mknsbasic.py --join build/fpport.bin -o build/FPPORT.COM

check:
	python3 check.py

clean:
	rm -rf build
