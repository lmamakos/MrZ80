# MrZ80 top-level Makefile.
#
# Building
#   make            (= make all) bring every artifact up to date: the software
#                   below, then the FPGA core if any of its inputs changed
#   make software   the software only, no FPGA build:
#     make forth      CamelFORTH kernels (camel80.bin, camelf.bin,
#                     camelf.com, ...) and forth/blocks/forth.blk  [um80/ul80]
#     make testing    the test and diagnostic programs            [um80/ul80]
#     make utils      MZINFO.COM, RTTTL.COM and MZSHOW.COM         [um80/ul80]
#     make ssp        the SSP monitor, ssp/fw/build/mrz80-ssp.mrz
#                                                    [riscv64-elf, MECRISP, cc]
#     make profile    the front-panel profile files (.fpp)     [python3, PyYAML]
#   make rbf        the FPGA core output_files/MrZ80.rbf, only if its inputs
#                   (HDL, constraints, ROM init files) changed since it was built
#   make fpga       the FPGA core, unconditionally (`build` is an alias)
#   make rbf-mark   record the existing MrZ80.rbf as built from the current
#                   inputs (after running tools/build.sh by hand)
#   make romwbw     rebuild MRZ80_std.rom, MRZ80_debug.rom and the hd1k disk
#                   images in the separate RomWBW tree $(ROMWBW); not part of
#                   `all`
#
# Distribution
#   make dist       `make software`, then assemble dist/: every file the
#                   MiSTer needs, laid out exactly as it goes under /media/fat.
#                   It takes the FPGA core as it is and never starts Quartus;
#                   it warns if the core is older than its inputs (make rbf)
#   make deploy     `make dist`, then rsync dist/ to $(MISTER):$(MISTER_ROOT).
#                   Unchanged files, the core included, are not transferred.
#                   Disk images (.img) are copied only if absent on the MiSTer,
#                   so a disk you have written to is never overwritten
#   make deploy-images   copy the .img disk images too, replacing the MiSTer's
#   make install    copy just the core image, as _Computer/MrZ80_YYYYMMDD.rbf
#
# Variables: MISTER (ssh host, default `mister`), MISTER_ROOT (default
# /media/fat), ROMWBW (default ~/RomWBW).
#
# Each software target dispatches to the Makefile that owns the artifact
# (forth/, testing/, utils/, ssp/fw/, Components/FRONTPANEL/tools/); those stay
# the source of truth for how each piece is built.  doc/BUILDING.md has the
# prerequisites and the layout of dist/.

MRBF        := output_files/MrZ80.rbf
RBF_STAMP   := output_files/.MrZ80.inputs
MISTER      ?= mister
MISTER_ROOT ?= /media/fat
DESTDIR     ?= $(MISTER_ROOT)/_Computer
ROMWBW      ?= $(HOME)/RomWBW

DIST  := dist
GAMES := $(DIST)/games/MrZ80

# The FPGA core's inputs: every tracked HDL, constraint, IP and ROM-init file
# under the directories the .qsf draws from, plus the SSP factory ROM.
# build_id.v is deliberately absent: every Quartus run rewrites it.
RBF_INPUTS = $(sort $(shell git ls-files MrZ80.sv MrZ80.qsf MrZ80.qpf MrZ80.sdc \
                 MicrocomputerZ80CPM.vhd rtl ssp/rtl Components sys \
                 | grep -E '\.(v|sv|vh|svh|vhd|vhdl|qip|qsf|qpf|sdc|tcl|mif|hex)$$') \
                 ssp/fw/forth_rom.mif)
rbf_hash = sha1sum $(RBF_INPUTS) | sha1sum | cut -c1-40

# Diagnostic programs, as listed in testing/Makefile.
DIAGS := $(addprefix testing/,$(shell sed -n 's/^PROGS=//p' testing/Makefile))

RSYNC := rsync -rtv --modify-window=2

.PHONY: all software forth testing utils ssp profile rbf fpga build rbf-mark \
        romwbw dist deploy deploy-images install check-rsync

all: software rbf

software: forth testing utils ssp profile

forth:
	$(MAKE) -C forth

testing:
	$(MAKE) -C testing

utils:
	$(MAKE) -C utils

# The monitor file the MiSTer loads into the SSP.  The core has a monitor built
# in as well, ssp/fw/forth_rom.mif; `make -C ssp/fw rom` refreshes that one.
ssp:
	$(MAKE) -C ssp/fw

profile:
	$(MAKE) -C Components/FRONTPANEL/tools

# Built from the files as they are, the committed forth_rom.mif included.  The
# comparison is on content, not timestamps: a git checkout touches files without
# changing them.
rbf:
	@cur=$$($(rbf_hash)); \
	if [ -f $(MRBF) ] && [ "$$(cat $(RBF_STAMP) 2>/dev/null)" = "$$cur" ]; then \
	  echo "$(MRBF) is up to date."; \
	else \
	  [ -f $(RBF_STAMP) ] || [ ! -f $(MRBF) ] || \
	    echo "No record of the inputs $(MRBF) was built from (make rbf-mark records it); rebuilding."; \
	  ./tools/build.sh && echo "$$cur" > $(RBF_STAMP); \
	fi

fpga build:
	./tools/build.sh
	@$(rbf_hash) > $(RBF_STAMP)

rbf-mark:
	@test -f $(MRBF) || { echo "No $(MRBF) to mark." >&2; exit 1; }
	@$(rbf_hash) > $(RBF_STAMP)
	@echo "Recorded $(MRBF) as current."

romwbw: utils
	$(MAKE) -C forth wbw-install ROMWBW=$(ROMWBW)
	@# -B: RomWBW's makefile does not know which files hbios.asm includes
	$(MAKE) -B -C $(ROMWBW)/Source/HBIOS ROM="MRZ80_std MRZ80_debug"
	$(MAKE) -C utils slice ROMWBW=$(ROMWBW)

# dist/ mirrors the MiSTer's /media/fat.  It is rebuilt from scratch each
# time, so nothing stale lingers; large RomWBW images are hard-linked when the
# file system allows.
dist: software
	@test -f $(MRBF) || { echo "No $(MRBF): build the core first (make rbf)." >&2; exit 1; }
	@[ "$$(cat $(RBF_STAMP) 2>/dev/null)" = "$$($(rbf_hash))" ] || \
	  echo "warning: $(MRBF) is not built from the current FPGA inputs (or has no record of them); dist/ gets it anyway. Run make rbf to rebuild." >&2
	rm -rf $(DIST)
	mkdir -p $(DIST)/_Computer $(GAMES)/diags $(GAMES)/ssp
	cp -p MrZ80.mgl MrZ80-CamelFORTH.mgl $(DIST)/
	cp -p $(MRBF) $(DIST)/_Computer/MrZ80_$$(date -r $(MRBF) +%Y%m%d).rbf
	cp -p testing/CPMBOOT.BIN forth/camel80.bin forth/camelf.bin \
	      ssp/fw/build/mrz80-ssp.mrz \
	      Components/FRONTPANEL/tools/profile.fpp \
	      Components/FRONTPANEL/tools/example_profiles.fpp $(GAMES)/
	cp -p forth/blocks/forth.blk $(GAMES)/forth.ram
	python3 tools/forthdisk.py create $(GAMES)/forth.img --slices 1 >/dev/null
	cp -p tools/forthdisk.py tools/mkforthlib.py $(GAMES)/
	cp -p $(DIAGS) $(GAMES)/diags/
	cp -p bench/life/ssp/lifebench.fs ssp/fw/build/profile.fs $(GAMES)/ssp/
	@for f in MRZ80_std.rom MRZ80_debug.rom hd1k_combo.img hd1k_all.img; do \
	  src=$(ROMWBW)/Binary/$$f; \
	  if [ -f $$src ]; then ln -f $$src $(GAMES)/$$f 2>/dev/null || cp -p $$src $(GAMES)/$$f; \
	  else echo "warning: $$src not found; $$f is not in $(DIST)/ (make romwbw)" >&2; fi; \
	done
	@# the utilities slice alone, given the partition-table prefix RomWBW needs
	@b=$(ROMWBW)/Binary; \
	if [ -f $$b/hd1k_prefix.dat ] && [ -f $$b/hd1k_mrz80.img ]; then \
	  cat $$b/hd1k_prefix.dat $$b/hd1k_mrz80.img > $(GAMES)/hd_mrz80.img; \
	  touch -r $$b/hd1k_mrz80.img $(GAMES)/hd_mrz80.img; \
	else echo "warning: $$b/hd1k_mrz80.img not found; hd_mrz80.img is not in $(DIST)/" >&2; fi
	@for c in utils/mzinfo.com utils/rtttl.com utils/mzshow.com \
	         testing/gfxdemo.com testing/tmsdemo.com testing/wastenot.com testing/tekdemo.com testing/tekfiles/.made testing/bnktest.com \
	         forth/camelf.com forth/blocks/forth.blk nsbasic/build/FPBASIC.COM nsbasic/build/NSBASIC.COM nsbasic/build/CNSBASIC.COM nsbasic/build/NSCOPY.COM; do \
	  if [ -f $(ROMWBW)/Binary/hd1k_mrz80.img ] && [ $$c -nt $(ROMWBW)/Binary/hd1k_mrz80.img ]; then \
	    echo "warning: $$c is newer than the RomWBW disk images; run make romwbw" >&2; fi; \
	done
	@# CP/M programs are of no use in the MiSTer's folders: they belong on the utilities disk
	@! find $(DIST) -iname '*.com' | grep . || \
	  { echo "CP/M programs go in user area 5 of the utilities disk (utils/Makefile), not in $(DIST)/." >&2; exit 1; }
	@echo; echo "$(DIST)/ is ready:"; cd $(DIST) && find . -type f | sort | sed 's|^\./|  |'

check-rsync:
	@command -v rsync >/dev/null || { echo "rsync is not installed on this machine." >&2; exit 1; }

deploy: check-rsync dist
	$(RSYNC) --exclude='*.img' $(DIST)/ $(MISTER):$(MISTER_ROOT)/
	$(RSYNC) --ignore-existing --include='*/' --include='*.img' --exclude='*' \
	      $(DIST)/ $(MISTER):$(MISTER_ROOT)/

deploy-images: check-rsync dist
	$(RSYNC) --include='*/' --include='*.img' --exclude='*' $(DIST)/ $(MISTER):$(MISTER_ROOT)/

install:
	@test -f "$(MRBF)" || { echo "No built image at $(MRBF) - build it first (make rbf)." >&2; exit 1; }
	scp "$(MRBF)" "$(MISTER):$(DESTDIR)/MrZ80_$$(date -r $(MRBF) +%Y%m%d).rbf"
