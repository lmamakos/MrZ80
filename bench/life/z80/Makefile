# Build the standalone image (lifebench.bin) and the CP/M program (lifebench.com).
T := ../../../tools/z80tool.sh

all: lifebench.bin lifebench.com

lifebench.bin: lifebench.azm
	$(T) um80 $< -g -o lifebench.rel -l lifebench.prn
	$(T) ul80 -p 0 -x -o lifebench.hex lifebench.rel
	objcopy -I ihex -O binary lifebench.hex $@
	rm -f lifebench.rel lifebench.hex lifebench.prn lifebench.sym

lifebench.com: lifebench.azm
	$(T) um80 $< -D CPM -g -o lifebenchc.rel -l lifebenchc.prn
	$(T) ul80 -p 0 -x -o lifebenchc.hex lifebenchc.rel
	objcopy -I ihex -O binary lifebenchc.hex lifebenchc.img
	tail -c +257 lifebenchc.img > $@
	rm -f lifebenchc.rel lifebenchc.hex lifebenchc.prn lifebenchc.sym lifebenchc.img
