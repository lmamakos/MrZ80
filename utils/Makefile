# MrZ80 CP/M utilities.  Assembled with um80/ul80 (never pasmo), origin 100h.
PROGS = mzinfo.com rtttl.com mzshow.com

all: $(PROGS)

# mzlib.inc is shared by all programs, rtttl.inc by the first two
mzinfo.rel rtttl.rel: mzlib.inc rtttl.inc
mzshow.rel: mzlib.inc mzpic.inc

# The picture built into MZSHOW.  Another one (320x200 or 320x180, 8-bit palette):
#   make -B mzshow.com PICTURE=splash/cpm/die.png
PICTURE ?= splash/cpm/panel.png

mzpic.inc: $(PICTURE)
	od -An -v -tu1 -w16 $< | sed 's/^ */\tdb\t/; s/  */,/g' > $@

%.rel: %.asm
	um80 $< -g -o $*.rel -l $*.prn

%.com: %.rel
	ul80 -p 100 --sym -o $@ $<

clean:
	rm -f *.com *.rel *.prn *.sym *.lst mzpic.inc

# Copy the programs where the RomWBW slice build (Source/Images/hd_mrz80.txt)
# picks them up, then build the slice and the combined all-slices image
# (all.def, whose last slice is mrz80) and hd1k_combo.img:  make -C utils slice
# hd1k_all.img lists hd1k_mrz80.img as a prerequisite in RomWBW's Makefile,
# so it is re-concatenated whenever the slice is newer.
ROMWBW ?= $(HOME)/RomWBW

# The CP/M programs among the demos and tests are on the disk, too
TESTPROGS = gfxdemo.com tmsdemo.com wastenot.com tekdemo.com bnktest.com

testing:
	$(MAKE) -C ../testing $(TESTPROGS)

# CamelFORTH for CP/M, with the core's custom instructions, and its block library
forth:
	$(MAKE) -C ../forth camelf.com blocks

# North Star BASIC (nsbasic/README.md).  FPBASIC is made from its source; the seven others only if a copy
# of the North Star disk is there.  So they are not in hd_mrz80.txt, where every file must exist:
# whatever is in d_mrz80/u5 goes on the disk.
NSPROGS = fpbasic fpbas10 fpbas12 fpbas14 nsbasic nsbas10 nsbas12 nsbas14
NSDEST  = $(ROMWBW)/Source/Images/d_mrz80/u5

nsbasic:
	$(MAKE) -C ../nsbasic
	@for f in $(NSPROGS); do \
	  com=../nsbasic/build/$$(echo $$f | tr a-z A-Z).COM; \
	  if [ -f $$com ]; then cp $$com $(NSDEST)/$$f.com || exit 1; \
	  elif [ -f $(NSDEST)/$$f.com ]; then echo "warning: $$f.com goes on the disk from an earlier build" >&2; \
	  else echo "no $$f.com on the disk: it needs a copy of the North Star disk (nsbasic/README.md)"; fi; \
	done

install: $(PROGS) testing forth nsbasic
	cp $(PROGS) $(addprefix ../testing/,$(TESTPROGS)) ../forth/camelf.com ../forth/blocks/forth.blk $(ROMWBW)/Binary/Apps/
	cp splash/cpm/*.png $(ROMWBW)/Source/Images/d_mrz80/u5/

slice: install
	rm -f $(ROMWBW)/Source/Images/hd1k_mrz80.img   # the %.img rule does not see hd_mrz80.txt or the files
	$(MAKE) -C $(ROMWBW)/Source/Images hd1k_mrz80.img hd1k_all.img hd1k_combo.img
	cd $(ROMWBW)/Source/Images && cp hd1k_prefix.dat hd1k_mrz80.img hd1k_all.img hd1k_combo.img ../../Binary/

.PHONY: all clean install slice forth testing nsbasic
