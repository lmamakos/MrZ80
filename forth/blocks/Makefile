all: forth.blk

%.blk : %.fth
	@awk 'length > 64 { \
	        printf "%s:%d: line is %d bytes (max 64)\n", FILENAME, FNR, length > "/dev/stderr"; \
	        bad=1 } \
	      END { \
	        if (FNR > 16) { \
	          printf "%s: has %d lines (max 16)\n", FILENAME, FNR > "/dev/stderr"; \
	          bad=1 } \
	        if (bad) exit 1 }' $^ \
	  || (echo "$^ does not fit a 16 line x 64 column FORTH block" >&2; exit 1)
	../mkblk.sh $^  > $@ 
	@sz=$$(wc -c < $@); [ $$sz -eq 1024 ] || (echo "Output size $$sz is not exactly 1K" >&2; exit 1)

LINEEDIT = 05-lineedit.blk 06-lineedit.blk 07-lineedit.blk
EDITOR   = 09-editor.blk 10-editor.blk 11-editor.blk 12-editor.blk 13-editor.blk \
           14-editor.blk 15-editor.blk 16-editor.blk 17-editor.blk \
           18-editor.blk 19-editor.blk 20-editor.blk
SEE      = 21-see.blk 22-see.blk 23-see.blk 24-see.blk 
# The disassembler blocks are GENERATED (and git-ignored) from the single shared
# source in ../disasm (z80dis.fth + camel-port.fth, also used by the SSP
# Mecrisp monitor).  Regenerated at every make; files are rewritten only when
# their content changes.  Edit ../disasm/*, never 3x-/4x-disasm.fth.
DISASMGEN := $(shell python3 ../disasm/mkblocks.py ../disasm/camel-port.fth \
                 ../disasm/z80dis.fth . 30 2>&1 >/dev/null || echo FAIL)
$(if $(DISASMGEN),$(error ../disasm/mkblocks.py: $(DISASMGEN)))
DISASM   = $(patsubst %.fth,%.blk,$(sort $(wildcard 3?-disasm.fth 4?-disasm.fth)))
# The block system (units, volumes, BLOCK, the source loader, the Forth
# partition) is GENERATED the same way from ../storage, into blocks 64-98.
STORAGEGEN := $(shell python3 ../disasm/mkblocks.py ../storage/camel-port.fth - \
                 . 64 storage 127 2>&1 >/dev/null || echo FAIL)
$(if $(STORAGEGEN),$(error ../disasm/mkblocks.py: $(STORAGEGEN)))
STORAGE  = $(patsubst %.fth,%.blk,$(sort $(wildcard [6-9]?-storage.fth 1??-storage.fth)))
# The performance counter words, from ../perf, into blocks 132-142.
PERFGEN := $(shell python3 ../disasm/mkblocks.py ../perf/camel-port.fth \
                 ../perf/perf.fth . 132 perf 142 2>&1 >/dev/null || echo FAIL)
$(if $(PERFGEN),$(error ../disasm/mkblocks.py: $(PERFGEN)))
PERF     = $(patsubst %.fth,%.blk,$(sort $(wildcard 1??-perf.fth)))

# The machine code of GLIFE, from ../life/glife.azm, into blocks 145-146.
LIFEGEN := $(shell python3 ../life/mkcode.py ../life/glife.azm . 145 146 2>&1 >/dev/null || echo FAIL)
$(if $(LIFEGEN),$(error ../life/mkcode.py: $(LIFEGEN)))
GLIFE    = 144-glife.blk 145-lifecode.blk 146-lifecode.blk 147-glife.blk 148-glife.blk \
           149-glife.blk 150-glife.blk 151-glife.blk \
           152-flife.blk 153-flife.blk 154-flife.blk 155-flife.blk 156-flife.blk

# Floating point, from ../fpp, into blocks 160-167; its machine code is fpcode.azm.
FPGEN := $(shell { python3 ../life/mkcode.py --sections ../fpp/fpcode.azm ../fpp/fpcode.fth \
                 "fp: machine code, from forth/fpp/fpcode.azm" F2 F1 FCMP && \
                 python3 ../disasm/mkblocks.py ../fpp/fp.fth - . 160 fp 167; } 2>&1 >/dev/null || echo FAIL)
$(if $(FPGEN),$(error ../fpp: $(FPGEN)))
FP       = $(patsubst %.fth,%.blk,$(sort $(wildcard 16?-fp.fth)))

# LANDER, from ../lander, into blocks 168-215; its machine code is lcode.azm.
LANDGEN := $(shell { python3 ../life/mkcode.py --sections ../lander/lcode.azm ../lander/lcode.fth \
                 "lander: machine code, from forth/lander/lcode.azm" VMOVE VFILL SCANOR && \
                 python3 ../disasm/mkblocks.py ../lander/lander.fth - . 168 lander 215; } 2>&1 >/dev/null || echo FAIL)
$(if $(LANDGEN),$(error ../lander: $(LANDGEN)))
LANDER   = $(patsubst %.fth,%.blk,$(sort $(wildcard ???-lander.fth)))

blks=      00-start.blk 01-utils.blk 02-loaders.blk 03-free.blk 04-free.blk \
           ${LINEEDIT} 08-case.blk  ${EDITOR} ${SEE} 25-mmu.blk 26-fpledtest.blk 27-bench.blk \
           28-defertest.blk 29-triangle.blk ${DISASM} \
           50-life.blk 51-life.blk 52-life.blk 53-life.blk 54-life.blk 55-life.blk \
           56-life.blk 57-life.blk 58-life.blk 59-life.blk 60-life.blk 61-life.blk \
           62-life.blk 63-life.blk ${STORAGE}
# from block 128 on; the blocks between are empty, for STORAGE to grow
HIBLKS=    128-speed.blk 129-life3.blk 130-life3.blk 131-life3.blk ${PERF} @144 ${GLIFE} @160 ${FP} @168 ${LANDER}

forth.blk: blank.blk $(blks) $(filter-out @%,$(HIBLKS)) Makefile fill.py
	python3 fill.py $@ $(blks) @128 $(HIBLKS) @256
