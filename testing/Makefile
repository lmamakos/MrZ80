PROGS=	backtoback.bin	sdramexec.bin  sdramtest.bin  sdramsum.bin  sdramret.bin  timertest.bin  sdramstress.bin  blockdevtest.bin  sdcardtest.bin  fptest.bin  psgtest.bin  dazzldemo.bin  gfxdemo.bin  tmsdemo.bin  wastenot.bin  termlink.bin  textmem.bin  tektest.bin  tekgin.bin  tekthru.bin  galactica.bin
# CP/M programs: for user area 5 of the utilities disk (../utils/Makefile), not for the MiSTer's folders
CPMPROGS=	gfxdemo.com  tmsdemo.com  wastenot.com  bnktest.com  tekdemo.com
MISTER=	mister:/media/fat/games/MrZ80/diags/

all:	${PROGS} ${CPMPROGS} tekfiles

install:
	scp  ${PROGS}  ${MISTER}

%.rel:	%.asm
	um80 $< -g -o $*.rel -l $*.prn

# MACRO-80 sources with the .azm suffix (same dialect; e.g. dazzldemo)
%.rel:	%.azm
	um80 $< -g -o $*.rel -l $*.prn

# Pictures for the Tektronix 4014.  The ship drawings in galactica/ are Monty McGraw's, CC BY-NC 4.0: see ../README.md
tekdemo.rel:	tekdemo.inc
tektest.rel:	tektest.inc
tekthru.rel:	tekthru.inc
galactica.rel:	galactica.inc
tektest.inc tekthru.inc:	tekpics.py
	python3 tekpics.py $(basename $@) > $@.new && mv $@.new $@
tekdemo.inc:	coastline.txt
tekdemo.inc:	tekpics.py
	python3 tekpics.py $(basename $@) > $@.new && mv $@.new $@
galactica.inc:	tekpics.py  $(wildcard galactica galactica/*)
	python3 tekpics.py $(basename $@) > $@.new && mv $@.new $@

# Pictures that TEKDEMO plays: for user area 5 of the utilities disk, too
tekfiles:	tekfiles/.made
tekfiles/.made:	tekpics.py coastline.txt $(wildcard galactica galactica/*)
	rm -rf tekfiles && mkdir tekfiles
	python3 tekpics.py files tekfiles && touch $@

# CP/M programs (origin 100h), e.g. bnktest; gfxdemo.rel, tmsdemo.rel and wastenot.rel make both a .com and a .bin
%.com:	%.rel
	ul80 -p 100 --sym -o $@ $<

%.bin:	%.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex

clean:
	rm ${PROGS}
	rm  *.prn  *.lst  *.rel  *.sym  *.hex  *.com
	rm  -f tekdemo.inc  tektest.inc  tekthru.inc  galactica.inc
	rm  -rf tekfiles
	rm *~

.PHONY:	all install clean tekfiles
