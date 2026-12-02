GOWIN_HOME ?= $(HOME)/Gowin_V1.9.12.04_linux
GW_SH      := $(GOWIN_HOME)/IDE/bin/gw_sh
BOARD      ?= tangconsole
# Build options:  make build MHZ=100   (or 50 / 125)   LANES=1|2   DIGITS=9|10
MHZ        ?= 125
LANES      ?= 2
DIGITS     ?= 10
BRAM_MIN   ?= 1000
# Core clock = 50 MHz * PLL_MDIV / PLL_ODIV (VCO 1000 MHz). Set it with MHZ; setting
# PLL_ODIV directly also works and names the saved bitstream after the divider.
PLL_MDIV   ?= 20
ODIV_50    := 20
ODIV_100   := 10
ODIV_125   := 8
ifeq ($(origin PLL_ODIV),undefined)
  PLL_ODIV := $(ODIV_$(MHZ))
  ifeq ($(PLL_ODIV),)
    $(error MHZ=$(MHZ) is not supported: use 50, 100 or 125)
  endif
  CLK_TAG := $(MHZ)mhz
else
  CLK_TAG := odiv$(PLL_ODIV)
endif
# A successful build is also saved under this name; `make load FS=...` loads a saved one.
SAVED := build/duco_$(LANES)lane_$(CLK_TAG)_$(DIGITS)digit.fs
FS    ?= impl/pnr/duco.fs
SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c
# Prefix each build log line with wall-clock time and time since the tool started.
TIMESTAMP := gawk 'BEGIN { t0 = systime() } { e = systime() - t0; \
  printf "%s +%d:%02d:%02d  %s\n", strftime("%H:%M:%S"), e / 3600, (e / 60) % 60, e % 60, $$0; fflush() }'
GW_ENV := LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libfreetype.so.6 LD_LIBRARY_PATH=$(GOWIN_HOME)/IDE/lib
RTL := $(addprefix ../rtl/,vdelay.v sha1_stage.v bin2bcd.v sha1_front.v sha1_lane.v duco_core.v)

.PHONY: vectors test sim sim-top cfg syn build build-50 build-100 build-125 timing load
# Pass/fail check of the last place-and-route timing report.
timing:
	python3 scripts/check_timing.py impl/pnr/duco_tr_content.html
vectors:
	python3 host/gen_vectors.py sim/vectors
test:
	python3 host/sha1_ref.py && python3 host/test_miner.py
sim: vectors
	sim/run_core.sh $(LANES) $(BRAM_MIN)
	python3 sim/run_long.py
sim-top: vectors
	cd sim && iverilog -g2012 -o tb_top.vvp tb_top.v sdpb_sim.v $(RTL) ../rtl/uart.v ../rtl/duco_top.v && vvp -n tb_top.vvp | tee /dev/stderr | grep -q PASS
# Wrapper with the chosen parameters, and a matching clock constraint.
cfg:
	@mkdir -p build
	@printf 'module duco_board(input wire sys_clk, input wire key_user_n, input wire uartRx, output wire uartTx, output wire [1:0] leds_n);\n  duco_top #(.N($(LANES)), .MAXLEN($(DIGITS)), .BRAM_MIN($(BRAM_MIN)), .PLL_MDIV($(PLL_MDIV)), .PLL_ODIV($(PLL_ODIV))) t (.*);\nendmodule\n' > build/duco_cfg.v
	@python3 -c "p=$(PLL_ODIV)*20/$(PLL_MDIV); print(f'create_clock -name sys_clk -period 20 -waveform {{0 10}} [get_ports {{sys_clk}}]\ncreate_clock -name core_clk -period {p:.3f} -waveform {{0 {p/2:.3f}}} [get_nets {{t/clk}}]')" > build/duco.sdc
syn: cfg
	GW_RUN=syn $(GW_ENV) $(GW_SH) build.tcl 2>&1 | $(TIMESTAMP) | tee build/gowin_syn.log
build: cfg
	@rm -f impl/pnr/duco.fs impl/pnr/duco_tr_content.html
	$(GW_ENV) $(GW_SH) build.tcl 2>&1 | $(TIMESTAMP) | tee build/gowin.log
	@test -f impl/pnr/duco.fs || { echo "no bitstream produced: see build/gowin.log" >&2; exit 1; }
	@# never overwrite a saved bitstream: an older one with this name is renamed with its date
	@if [ -e $(SAVED) ]; then mv -n $(SAVED) $(basename $(SAVED))_$$(date -r $(SAVED) +%Y%m%d-%H%M).fs; fi
	cp -n impl/pnr/duco.fs $(SAVED)
	@echo "saved $(SAVED) - check timing in impl/pnr/duco.tr.html before loading"
build-50:
	$(MAKE) build MHZ=50
build-100:
	$(MAKE) build MHZ=100
build-125:
	$(MAKE) build MHZ=125
load:
	@test -f $(FS) || { echo "$(FS) not found: build first, or FS=build/<saved>.fs" >&2; exit 1; }
	openFPGALoader -b $(BOARD) $(LOADARGS) $(FS)
