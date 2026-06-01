# Copyright 2022 ETH Zurich and University of Bologna.
# Solderpad Hardware License, Version 0.51, see LICENSE for details.
# SPDX-License-Identifier: SHL-0.51

# Author: Michael Rogenmoser <michaero@iis.ee.ethz.ch>
# Author: Tim Fischer <fischeti@iis.ee.ethz.ch>

##########
# Common #
##########

FLOO_ROOT ?= $(shell pwd)

############
# Programs #
############

QUESTA_SEPP ?=
VCS_SEPP    ?=

BENDER     	?= bender
VSIM       	?= $(QUESTA_SEPP) vsim
SPYGLASS   	?= sg_shell
VERIBLE_FMT	?= verible-verilog-format
VCS		      ?= $(VCS_SEPP) vcs
VLOGAN  	  ?= $(VCS_SEPP) vlogan

#####################
# Compilation Flags #
#####################

BENDER_FLAGS += -t rtl
BENDER_FLAGS += -t test
BENDER_FLAGS += -t floo_test
BENDER_FLAGS += -t snitch_cluster
BENDER_FLAGS += -t idma_test
BENDER_FLAGS := $(BENDER_FLAGS) $(EXTRA_BENDER_FLAGS)

WORK 	 		?= work
TB_DUT 		?= floo_noc_router_test

######################
# Traffic Generation #
######################

TRAFFIC_GEN ?= util/gen_jobs.py
TRAFFIC_TB ?= dma_mesh
TRAFFIC_TYPE ?= random
TRAFFIC_RW ?= read
TRAFFIC_OUTDIR ?= hw/test/jobs

.PHONY: jobs clean-jobs
jobs: $(TRAFFIC_GEN)
	mkdir -p $(TRAFFIC_OUTDIR)
	$(TRAFFIC_GEN) --out_dir $(TRAFFIC_OUTDIR) --tb $(TRAFFIC_TB) --traffic_type $(TRAFFIC_TYPE) --rw $(TRAFFIC_RW)

clean-jobs:
	rm -rf $(TRAFFIC_OUTDIR)

MRS_LOG ?=
MRS_CSV ?= mrs_summary.csv
MRS_JSON ?= mrs_summary.json

.PHONY: mrs-summary
mrs-summary: util/parse_mrs.py
	test -n "$(MRS_LOG)"
	$< $(MRS_LOG) --csv $(MRS_CSV) --json $(MRS_JSON)

SIM_PLUSARGS :=

# Set simulator plusargs if specified
ifdef JOB_NAME
SIM_PLUSARGS += +JOB_NAME=$(JOB_NAME)
endif
ifdef TRAFFIC_INJ_RATIO
SIM_PLUSARGS += +TRAFFIC_INJ_RATIO=$(TRAFFIC_INJ_RATIO)
endif
ifdef JOB_DIR
SIM_PLUSARGS += +JOB_DIR=$(JOB_DIR)
endif
ifdef MRS_READ_LATENCY_M
SIM_PLUSARGS += +MRS_READ_LATENCY_M=$(MRS_READ_LATENCY_M)
endif
ifdef MRS_READ_LATENCY_T
SIM_PLUSARGS += +MRS_READ_LATENCY_T=$(MRS_READ_LATENCY_T)
endif
ifdef MRS_WRITE_LATENCY_M
SIM_PLUSARGS += +MRS_WRITE_LATENCY_M=$(MRS_WRITE_LATENCY_M)
endif
ifdef MRS_WRITE_LATENCY_T
SIM_PLUSARGS += +MRS_WRITE_LATENCY_T=$(MRS_WRITE_LATENCY_T)
endif
ifdef MRS_OUTSTANDING_M
SIM_PLUSARGS += +MRS_OUTSTANDING_M=$(MRS_OUTSTANDING_M)
endif
ifdef MRS_OUTSTANDING_T
SIM_PLUSARGS += +MRS_OUTSTANDING_T=$(MRS_OUTSTANDING_T)
endif
ifdef MRS_ROB_OCCUPANCY_M
SIM_PLUSARGS += +MRS_ROB_OCCUPANCY_M=$(MRS_ROB_OCCUPANCY_M)
endif
ifdef MRS_ROB_OCCUPANCY_T
SIM_PLUSARGS += +MRS_ROB_OCCUPANCY_T=$(MRS_ROB_OCCUPANCY_T)
endif
ifdef MRS_CVAR_ALPHA_PCT
SIM_PLUSARGS += +MRS_CVAR_ALPHA_PCT=$(MRS_CVAR_ALPHA_PCT)
endif
ifdef MRS_ENABLE_MARGIN_CHECK
SIM_PLUSARGS += +MRS_ENABLE_MARGIN_CHECK=$(MRS_ENABLE_MARGIN_CHECK)
endif
ifdef FLOO_RTL_THROTTLE_ENABLE
SIM_PLUSARGS += +FLOO_RTL_THROTTLE_ENABLE=$(FLOO_RTL_THROTTLE_ENABLE)
endif
ifdef FLOO_RTL_THROTTLE_MAX_DELAY
SIM_PLUSARGS += +FLOO_RTL_THROTTLE_MAX_DELAY=$(FLOO_RTL_THROTTLE_MAX_DELAY)
endif
ifdef FLOO_RTL_THROTTLE_FIXED_DELAY
SIM_PLUSARGS += +FLOO_RTL_THROTTLE_FIXED_DELAY=$(FLOO_RTL_THROTTLE_FIXED_DELAY)
endif
ifdef FLOO_RTL_THROTTLE_SEED
SIM_PLUSARGS += +FLOO_RTL_THROTTLE_SEED=$(FLOO_RTL_THROTTLE_SEED)
endif
ifdef FLOO_RTL_THROTTLE_DOMAIN
SIM_PLUSARGS += +FLOO_RTL_THROTTLE_DOMAIN=$(FLOO_RTL_THROTTLE_DOMAIN)
endif
ifdef LOG_FILE
VSIM_FLAGS += -l $(LOG_FILE)
VSIM_FLAGS += -nostdout
endif

########################
# QuestaSim Simulation #
########################

VLOG_ARGS += -suppress vlog-2583
VLOG_ARGS += -suppress vlog-13314
VLOG_ARGS += -suppress vlog-13233
VLOG_ARGS += -timescale \"1 ns / 1 ps\"
VLOG_ARGS += -work $(WORK)

VSIM_FLAGS += -64
VSIM_FLAGS += -t 1ps
VSIM_FLAGS += -sv_seed 0
VSIM_FLAGS += -quiet
VSIM_FLAGS += -work $(WORK)
VSIM_FLAGS += $(SIM_PLUSARGS)


# Automatically open the waveform if a wave.tcl file is present
VSIM_FLAGS_GUI += -do "log -r /*"
VSIM_FLAGS_GUI += -voptargs=+acc
ifneq ("$(wildcard hw/tb/wave/$(TB_DUT).wave.tcl)","")
    VSIM_FLAGS_GUI += -do "source hw/tb/wave/$(TB_DUT).wave.tcl"
endif

.PHONY: compile-vsim run-vsim run-vsim-batch clean-vsim

scripts/compile_vsim.tcl: Bender.yml
	mkdir -p scripts
	echo 'set ROOT [file normalize [file dirname [info script]]/..]' > scripts/compile_vsim.tcl
	$(BENDER) script vsim --vlog-arg="$(VLOG_ARGS)" $(BENDER_FLAGS) | grep -v "set ROOT" >> scripts/compile_vsim.tcl
	echo >> scripts/compile_vsim.tcl

compile-vsim: scripts/compile_vsim.tcl
	$(VSIM) -64 -c -do "source scripts/compile_vsim.tcl; quit"

run-vsim:
	$(VSIM) $(VSIM_FLAGS) $(VSIM_FLAGS_GUI) $(TB_DUT)

run-vsim-batch:
	$(VSIM) -c $(VSIM_FLAGS) $(TB_DUT) -do "run -all; quit"

clean-vsim:
	rm -rf scripts/compile_vsim.tcl
	rm -rf modelsim.ini
	rm -rf transcript
	rm -rf work*

##################
# VCS Simulation #
##################

VLOGAN_ARGS := -assert svaext
VLOGAN_ARGS += -assert disable_cover
VLOGAN_ARGS += -timescale=1ns/1ps

VCS_ARGS    += -Mlib=$(WORK)
VCS_ARGS    += -Mdir=$(WORK)
VCS_ARGS    += -j 8

.PHONY: compile-vcs clean-vcs run-vcs run-vcs-batch

scripts/compile_vcs.sh: Bender.yml Bender.lock
	@mkdir -p scripts
	$(BENDER) script vcs --vlog-arg "\$(VLOGAN_ARGS)" $(BENDER_FLAGS) --vlogan-bin "$(VLOGAN)" > $@
	chmod +x $@

bin/%.vcs: scripts/compile_vcs.sh
	$< | tee scripts/compile_vcs.log
	mkdir -p bin
	$(VCS) $(VCS_ARGS) $(VCS_PARAMS) $* -o $@

compile-vcs: bin/$(TB_DUT).vcs

run-vcs run-vcs-batch:
	bin/$(TB_DUT).vcs +permissive -exitstatus +permissive-off $(SIM_PLUSARGS)

clean-vcs:
	@rm -rf AN.DB
	@rm -f  scripts/compile_vcs.sh
	@rm -rf bin
	@rm -rf work-vcs
	@rm -f  ucli.key
	@rm -f  vc_hdrs.h
	@rm -f  logs/*.vcs.log
	@rm -f  scripts/compile_vcs.log

####################
# Spyglass Linting #
####################

SP_TOP_MODULE ?= floo_mesh

.PHONY: run-spyglass clean-spyglass

spyglass/sources.f:
	$(BENDER) script flist -t spyglass | grep -v "set ROOT" >> spyglass/sources.f
	echo >> spyglass/sources.f

run-spyglass: spyglass/sources.f
	echo "set TOP_MODULE ${SP_TOP_MODULE}" > spyglass/set_top.tcl
	cd spyglass && $(SPYGLASS) -tcl set_top.tcl -tcl run_spyglass_lint.tcl
	rm spyglass/set_top.tcl

clean-spyglass:
	rm -f spyglass/sources.f
	rm -rf spyglass/reports
	rm -rf spyglass/floo_noc*
	rm -f spyglass/sg_shell_command.log
	rm -f spyglass/set_top.tcl

###################
# Physical Design #
###################

PD_REMOTE ?= git@iis-git.ee.ethz.ch:axi-noc/floo_noc_pd.git
PD_BRANCH ?= 85eaa6f8dcf8142457668b4e6aa9b7e20ee90339
PD_DIR = $(FLOO_ROOT)/pd

.PHONY: init-pd

init-pd:
	rm -rf $(PD_DIR)
	git clone $(PD_REMOTE) $(PD_DIR) 
	cd $(PD_DIR) && git checkout $(PD_BRANCH)

-include $(PD_DIR)/pd.mk

#################
# Phony targets #
#################

.PHONY: all clean build

all: compile-vsim run-sim-batch
clean: clean-vsim clean-spyglass clean-jobs clean-sources clean-vcs
build: compile-vsim
run: run-vsim
