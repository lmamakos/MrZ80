# MrZ80 CP/M utilities.  Assembled with um80/ul80 (never pasmo), origin 100h.
PROGS = mzinfo.com rtttl.com

all: $(PROGS)

# mzlib.inc is shared by both programs, rtttl.inc by both as well
mzinfo.rel rtttl.rel: mzlib.inc rtttl.inc

%.rel: %.asm
	um80 $< -g -o $*.rel -l $*.prn

%.com: %.rel
	ul80 -p 100 --sym -o $@ $<

clean:
	rm -f *.com *.rel *.prn *.sym *.lst

# Copy the programs where the RomWBW slice build (Source/Images/hd_mrz80.txt)
# picks them up, then build the slice and the combined all-slices image
# (all.def, whose last slice is mrz80) and hd1k_combo.img:  make -C utils slice
# hd1k_all.img lists hd1k_mrz80.img as a prerequisite in RomWBW's Makefile,
# so it is re-concatenated whenever the slice is newer.
ROMWBW ?= $(HOME)/RomWBW

install: $(PROGS)
	cp $(PROGS) $(ROMWBW)/Binary/Apps/

slice: install
	rm -f $(ROMWBW)/Source/Images/hd1k_mrz80.img   # the %.img rule does not see hd_mrz80.txt or the files
	$(MAKE) -C $(ROMWBW)/Source/Images hd1k_mrz80.img hd1k_all.img hd1k_combo.img
	cd $(ROMWBW)/Source/Images && cp hd1k_prefix.dat hd1k_mrz80.img hd1k_all.img hd1k_combo.img ../../Binary/

.PHONY: all clean install slice
