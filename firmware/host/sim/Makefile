# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

# cocotb tests of the host loader against the RTL. See ../README.md. TOP_SRC=/path/to/src runs
# them on another copy of the top level. By default uart, spi, control and top use system_harness.sv
#   make memory          loader against the top level on this branch
#   make -j system       assembler and example programs against RTL from fixed commits
#   make top TOP_SM=0    each example on one state machine, for a top level that connects only some
TESTS_SYSTEM = decoder uart spi control top

.PHONY: all memory system $(TESTS_SYSTEM) clean

all: memory system
system: $(TESTS_SYSTEM)

ifndef TEST

# cocotb's own make returns success when a test fails, so the results file is checked as well
memory $(TESTS_SYSTEM):
	$(MAKE) TEST=$@ sim
	python3 -m cocotb_tools.check_results sim_build/$@/results.xml

$(TESTS_SYSTEM): sim_build/rtl/fetched

sim_build/rtl/fetched: fetch_rtl.sh
	sh fetch_rtl.sh

clean:
	rm -rf sim_build __pycache__

else

SIM = icarus
TOPLEVEL_LANG = verilog
REPO_DIR = $(abspath $(CURDIR)/../../..)
SIM_BUILD = sim_build/$(TEST)
COCOTB_RESULTS_FILE = $(SIM_BUILD)/results.xml
COCOTB_TEST_MODULES = test_$(TEST)
export PYTHONPATH := $(CURDIR)/..:$(PYTHONPATH)

# SIM hides the synthesis black box, and FUNCTIONAL selects the zero-delay SRAM model
COMPILE_ARGS += -DSIM -DFUNCTIONAL
SRAM_MODEL = $(addprefix $(REPO_DIR)/test/ihp_sram/, \
  RM_IHPSG13_1P_64x16_c2.v RM_IHPSG13_1P_core_behavioral.v)

RTL = $(CURDIR)/sim_build/rtl
ifeq ($(TEST),decoder)
TOPLEVEL = pio_sm_decode
VERILOG_SOURCES = $(RTL)/pio_pkg.sv $(RTL)/pio_sm_decode.sv
else ifneq ($(filter memory,$(TEST))$(TOP_SRC),)
# A complete top level. Packages must compile before the modules that import them
TOP_SRC ?= $(REPO_DIR)/src
TOP_FILES = $(wildcard $(TOP_SRC)/*.sv $(TOP_SRC)/pio/*.sv)
TOPLEVEL = tt_um_pouyahatami_protocol_emulator
VERILOG_SOURCES = $(SRAM_MODEL) $(filter %_pkg.sv,$(TOP_FILES)) \
  $(filter-out %_pkg.sv,$(TOP_FILES)) $(TOP_SRC)/project.v
else
TOPLEVEL = system_harness
VERILOG_SOURCES = $(SRAM_MODEL) $(RTL)/pio_pkg.sv \
  $(filter-out $(RTL)/pio_pkg.sv,$(wildcard $(RTL)/*.sv)) $(CURDIR)/system_harness.sv
endif

include $(shell cocotb-config --makefiles)/Makefile.sim

endif
