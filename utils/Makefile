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
# picks them up, then build the slice:  make -C utils slice
ROMWBW ?= $(HOME)/RomWBW

install: $(PROGS)
	cp $(PROGS) $(ROMWBW)/Binary/Apps/

slice: install
	rm -f $(ROMWBW)/Source/Images/hd1k_mrz80.img   # the %.img rule does not see hd_mrz80.txt or the files
	$(MAKE) -C $(ROMWBW)/Source/Images hd1k_mrz80.img
	cp $(ROMWBW)/Source/Images/hd1k_mrz80.img $(ROMWBW)/Binary/

.PHONY: all clean install slice
