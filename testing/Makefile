PROGS=	backtoback.bin	sdramexec.bin  sdramtest.bin  sdramsum.bin  sdramret.bin  timertest.bin  sdramstress.bin  blockdevtest.bin  sdcardtest.bin  fptest.bin  psgtest.bin  dazzldemo.bin  gfxdemo.bin  tmsdemo.bin  wastenot.bin  termlink.bin
# CP/M programs: for user area 5 of the utilities disk (../utils/Makefile), not for the MiSTer's folders
CPMPROGS=	gfxdemo.com  tmsdemo.com  wastenot.com  bnktest.com
MISTER=	mister:/media/fat/games/MrZ80/diags/

all:	${PROGS} ${CPMPROGS}

install:
	scp  ${PROGS}  ${MISTER}

%.rel:	%.asm
	um80 $< -g -o $*.rel -l $*.prn

# MACRO-80 sources with the .azm suffix (same dialect; e.g. dazzldemo)
%.rel:	%.azm
	um80 $< -g -o $*.rel -l $*.prn

# CP/M programs (origin 100h), e.g. bnktest; gfxdemo.rel, tmsdemo.rel and wastenot.rel make both a .com and a .bin
%.com:	%.rel
	ul80 -p 100 --sym -o $@ $<

%.bin:	%.rel
	ul80 -p 0 --sym -x -o $*.hex $<
	objcopy -I ihex -O binary $*.hex $@ && rm $*.hex

clean:
	rm ${PROGS}
	rm  *.prn  *.lst  *.rel  *.sym  *.hex  *.com
	rm *~
