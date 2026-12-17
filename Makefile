# Builds the programs with ACME 0.97 into build/. `make help` lists the targets.

ACME   ?= acme
PYTHON ?= python3
BUILD  := build

LIB     := lib/vdcstash.inc
RLELIB  := $(LIB) lib/vdcstash_rle.inc

DEMO     := $(BUILD)/VDCStashDemo.prg
SLOWDEMO := $(BUILD)/VDCStashSlowDemo.prg
RLEDEMO  := $(BUILD)/VDCStashRLEDemo.prg
BENCH    := $(BUILD)/VDCBench.prg
LIBTEST  := $(BUILD)/LibTest.prg
RLETEST  := $(BUILD)/RLETest.prg
RLELBL   := $(BUILD)/RLETest.lbl
SWAP     := $(BUILD)/BasicSwap.prg
PRGS     := $(DEMO) $(SLOWDEMO) $(RLEDEMO) $(BENCH) $(LIBTEST) $(RLETEST) $(SWAP)

.PHONY: all demo slowdemo rledemo bench basicswap libtest rletest test fuzz clean help

all: $(PRGS)

demo: $(DEMO)
slowdemo: $(SLOWDEMO)
rledemo: $(RLEDEMO)
bench: $(BENCH)
basicswap: $(SWAP)
libtest: $(LIBTEST)
rletest: $(RLETEST)

$(BUILD):
	mkdir -p $@

$(DEMO): source/VDCStashDemo.asm $(LIB) | $(BUILD)
	$(ACME) -f cbm -o $@ $<

# The demo at 1 MHz with the screen on
$(SLOWDEMO): source/VDCStashDemo.asm $(LIB) | $(BUILD)
	$(ACME) -f cbm -DVDCSTASH_DEMO_SLOW=1 -o $@ $<

$(RLEDEMO): source/VDCStashRLEDemo.asm source/VDCStashDemo.asm $(RLELIB) | $(BUILD)
	$(ACME) -f cbm -o $@ $<

$(BENCH): source/VDCBench.asm $(LIB) | $(BUILD)
	$(ACME) -f cbm -o $@ $<

$(SWAP): source/BasicSwap.asm $(LIB) | $(BUILD)
	$(ACME) -f cbm -o $@ $<

$(LIBTEST): test/LibTest.asm $(LIB) | $(BUILD)
	$(ACME) -f cbm -o $@ $<

# The label file is for test/rle_fuzz.py.
$(RLETEST): test/RLETest.asm $(RLELIB) | $(BUILD)
	$(ACME) -f cbm -l $(RLELBL) -o $@ $<

# LibTest and RLETest in the simulator (pip install py65), with 16 and 64 KB of VDC RAM, then
# BasicSwap. Stops at the first one that does not pass.
test: $(LIBTEST) $(RLETEST) $(SWAP)
	@for kb in 16 64; do for prg in $(LIBTEST) $(RLETEST); do \
	  out=$$($(PYTHON) tools/vdcsim.py --kb $$kb $$prg | sed -n 1p); \
	  echo "$$kb KB $$prg: $$out"; \
	  case "$$out" in *pass*) ;; *) exit 1;; esac; \
	done; done
	$(PYTHON) test/basicswap_test.py

fuzz: $(RLETEST)
	$(PYTHON) test/rle_fuzz.py

clean:
	rm -f $(PRGS) $(RLELBL)

help:
	@echo "make            all programs, in $(BUILD)/"
	@echo "make demo       VDCStashDemo.prg (copies at 2 MHz, screen blanked)"
	@echo "make slowdemo   VDCStashSlowDemo.prg (copies at 1 MHz, screen on)"
	@echo "make rledemo    VDCStashRLEDemo.prg (packed copies)"
	@echo "make bench      VDCBench.prg"
	@echo "make basicswap  BasicSwap.prg (a second BASIC program in VDC RAM)"
	@echo "make libtest    LibTest.prg"
	@echo "make rletest    RLETest.prg"
	@echo "make test       LibTest, RLETest and BasicSwap in the simulator (pip install py65)"
	@echo "make fuzz       packed round trips against a Python reference, in the simulator"
	@echo "make clean      remove what make built"
