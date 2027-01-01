# North Star BASIC for CP/M: eight programs, all assembled from nsbasic.azm (README.md).
#
#     make            build/NSBASIC.COM and the others
#     make originals  the commands at the top of nsbasic.azm: 8 and 14 digits, software and floating
#                     point board, have to give North Star's programs
#     make verify     the same for all eight programs, at both addresses on North Star's disk
#     make check      verify, and test the programs in the emulator
#
# They do not depend on each other: make -j4 is faster.

PROGRAMS = NSBASIC NSBAS10 NSBAS12 NSBAS14 FPBASIC FPBAS10 FPBAS12 FPBAS14
ASM = ../tools/z80asm.sh

# the switches for program $(1): the last two characters of its name are the digits, if they are a number
digits = $(or $(filter 10 12 14,$(patsubst FPBAS%,%,$(patsubst NSBAS%,%,$(1)))),8)
fpu = $(if $(filter FP%,$(1)),1,0)
version = -D DIGITS=$(call digits,$(1)) -D FPU=$(call fpu,$(1))

ORIGINALS = NSBASIC NSBAS14 FPBASIC FPBAS14
original = $(ASM) $(call version,$(1)) -o build/originals/$(1).1000 nsbasic.azm

.PHONY: all originals verify check clean $(ORIGINALS:%=original-%)
.SECONDARY:
all: $(PROGRAMS:%=build/%.COM)

build/%.COM: build/%.bin build/nsdos.bin mkcom.py
	./mkcom.py $< $(if $(filter FP%,$*),--fpu) -o $@

build/%.bin: nsbasic.azm | build
	$(ASM) $(call version,$*) -D PORTS=$(call fpu,$*) -D CPMDOS=1 -o build/$* $<

build/nsdos.bin: nsdos.azm | build
	$(ASM) -o build/nsdos $<

# Always assembled again, so that a change in the assembler is noticed, too.  The commands have to be the
# ones that the top of nsbasic.azm tells people to use.
originals: $(ORIGINALS:%=original-%)
	cd build/originals && grep $(ORIGINALS:%=-e ' %[.]1000[.]bin$$') ../../nsbasic.sha256 | sha256sum -c

$(ORIGINALS:%=original-%): original-%:
	@grep -qxF ';     $(call original,$*)' nsbasic.azm || \
	  { echo 'not at the top of nsbasic.azm: $(call original,$*)' >&2; exit 1; }
	@mkdir -p build/originals
	$(call original,$*)

# North Star's disk has every program twice, for 1000h and for 0000h.  nsbasic.sha256 has the checksums of all 16.
verify: $(foreach p,$(PROGRAMS),build/$(p).1000.bin build/$(p).0000.bin)
	cd build && sha256sum -c ../nsbasic.sha256

build/%.1000.bin: nsbasic.azm | build
	$(ASM) $(call version,$*) -o build/$*.1000 $<

build/%.0000.bin: build/at0000.azm
	$(ASM) $(call version,$*) -o build/$*.0000 $<

build/at0000.azm: nsbasic.azm | build
	sed -e 's/^\(ORIGIN  equ     \)1000h/\10000h/' -e 's/^\(DOS     equ     \)0100h/\10000h/' $< > $@

check: all verify
	python3 check.py

build:
	mkdir -p $@

clean:
	rm -rf build
