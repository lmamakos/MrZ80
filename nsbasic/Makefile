# North Star BASIC for CP/M, all assembled from nsbasic.azm (README.md): with 8 and 14 digits, in software and for the
# floating point unit.  These four keep their files on North Star disks; four more, with a C before the name, have
# files of CP/M.
#
#     make            build/NSBASIC.COM and the others
#     make originals  the commands at the top of nsbasic.azm: 8 and 14 digits, software and floating
#                     point board, have to give North Star's programs
#     make verify     the same for all eight programs of North Star's disk, also those with 10 and 12 digits, which
#                     are not built for CP/M, and at both addresses
#     make check      verify, and test the programs in the emulator
#     make check-cpm  test CNSBASIC under CP/M 2.2, ZSDOS and CP/M 3; needs RomWBW and cpmtools
#
# They do not depend on each other: make -j4 is faster.
#
# For a floating point unit at other ports:  make FPD=0x50 FPS=0x51  (0x50, not 50h).  The tests need the normal ones.

PROGRAMS = NSBASIC NSBAS14 FPBASIC FPBAS14
ORIGINALS = $(PROGRAMS) NSBAS10 NSBAS12 FPBAS10 FPBAS12
CPMPROGS = $(PROGRAMS:%=C%)
ASM = ../tools/z80asm.sh

# the ports of the floating point unit: numbers and commands, status
FPD = 0xDA
FPS = 0xDB

# the switches for program $(1): the last two characters of its name are the digits, if they are a number
# um80 wants hexadecimal numbers of -D as 0x0A00: 0A00h is no error, but another number
CPMORG = 0x0A00
digits = $(or $(filter 10 12 14,$(patsubst FPBAS%,%,$(patsubst NSBAS%,%,$(1)))),8)
fpu = $(if $(filter FP%,$(1)),1,0)
version = -D DIGITS=$(call digits,$(1)) -D FPU=$(call fpu,$(1))

original = $(ASM) $(call version,$(1)) -o build/originals/$(1).1000 nsbasic.azm

.PHONY: FORCE all originals verify check check-cpm clean $(PROGRAMS:%=original-%)
.SECONDARY:
all: $(PROGRAMS:%=build/%.COM) $(CPMPROGS:%=build/%.COM) build/NSCOPY.COM

build/%.COM: build/%.bin build/nsdos.bin mkcom.py
	./mkcom.py $< --dos build/nsdos.bin $(if $(filter FP%,$*),--fpu) -o $@

$(CPMPROGS:%=build/%.COM): build/C%.COM: build/C%.bin build/cpmfiles.bin mkcom.py
	./mkcom.py $< --dos build/cpmfiles.bin --origin $(CPMORG) $(if $(filter FP%,$*),--fpu) -o $@

$(CPMPROGS:%=build/%.bin): build/C%.bin: nsbasic.azm Makefile build/ports | build
	$(ASM) $(call version,$*) -D PORTS=$(call fpu,$*) -D FPD=$(FPD) -D FPS=$(FPS) -D CPMDOS=1 -D CPMFIL=1 -D ORIGIN=$(CPMORG) -o build/C$* $<

build/%.bin: nsbasic.azm build/ports | build
	$(ASM) $(call version,$*) -D PORTS=$(call fpu,$*) -D FPD=$(FPD) -D FPS=$(FPS) -D CPMDOS=1 -o build/$* $<

build/nsdos.bin: nsdos.azm cpmcon.azm build/ports | build
	$(ASM) -D FPS=$(FPS) -o build/nsdos $<

build/cpmfiles.bin: cpmfiles.azm cpmcon.azm Makefile build/ports | build
	$(ASM) -D BASIC=$(CPMORG) -D FPS=$(FPS) -o build/cpmfiles $<

# This file changes only with the ports, and then what has them is assembled again
build/ports: FORCE | build
	@echo '$(FPD) $(FPS)' | cmp -s - $@ || echo '$(FPD) $(FPS)' > $@

# Always assembled again, so that a change in the assembler is noticed, too.  The commands have to be the
# ones that the top of nsbasic.azm tells people to use.
originals: $(PROGRAMS:%=original-%)
	cd build/originals && grep $(PROGRAMS:%=-e ' %[.]1000[.]bin$$') ../../nsbasic.sha256 | sha256sum -c

$(PROGRAMS:%=original-%): original-%:
	@grep -qxF ';     $(call original,$*)' nsbasic.azm || \
	  { echo 'not at the top of nsbasic.azm: $(call original,$*)' >&2; exit 1; }
	@mkdir -p build/originals
	$(call original,$*)

build/NSCOPY.COM: nscopy.azm | build
	$(ASM) -o build/nscopy $<
	dd if=build/nscopy.bin of=$@ status=none

# North Star's disk has every program twice, for 1000h and for 0000h.  nsbasic.sha256 has the checksums of all 16.
verify: $(foreach p,$(ORIGINALS),build/$(p).1000.bin build/$(p).0000.bin)
	cd build && sha256sum -c ../nsbasic.sha256

build/%.1000.bin: nsbasic.azm | build
	$(ASM) $(call version,$*) -o build/$*.1000 $<

build/%.0000.bin: nsbasic.azm | build
	$(ASM) $(call version,$*) -D ORIGIN=0 -D DOS=0 -o build/$*.0000 $<

check: all verify
	python3 check.py

check-cpm: build/CNSBASIC.COM
	python3 check_cpm.py

build:
	mkdir -p $@

clean:
	rm -rf build
