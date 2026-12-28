.PHONY: help test test-top test-units test-crc-unit test-host-regs formal clean

CRC_UNIT_BUILD = test/sim_build/crc_unit
HOST_REGS_BUILD = test/sim_build/host_regs

# Modules under src/ that have a unit testbench at test/<module>_tb.py
UNITS = pio_sm_ctrl pio_sm_clkdiv pio_sm_pc pio_sm_decode pio_sm_delay pio_sm_scratch \
        pio_sm_osr pio_sm_isr pio_sm_pins pio_sm_pins_in pio_sm fifo

# Modules under src/ that have a formal harness at test/formal/<module>.sby
FORMAL = pio_sm_ctrl pio_sm_delay pio_sm_osr fifo pio_sm

PYTHON ?= python3

help:
	@echo "make test          - run the cocotb test suites and the module testbenches"
	@echo "make test-top      - run the top-level cocotb test suite"
	@echo "make test-units    - run every unit test suite"
	@echo "make test-<unit>   - run one unit test suite, for example make test-pio_sm_ctrl"
	@echo "make test-crc-unit  - run the crc_unit testbench in Icarus Verilog"
	@echo "make test-host-regs - run the host_regs testbench in Icarus Verilog"
	@echo "make formal        - run every SymbiYosys formal job"
	@echo "make formal-<unit> - run one formal job, for example make formal-pio_sm_ctrl"
	@echo "make clean         - remove cocotb and SymbiYosys build products"

test: test-top test-units test-crc-unit test-host-regs

test-units: $(addprefix test-,$(UNITS))

# cocotb exits successfully even when tests fail, so each suite's results file is checked
test-top:
	$(MAKE) -C test -B
	cd test && $(PYTHON) -m cocotb_tools.check_results results.xml

test-%:
	$(MAKE) -C test -B -f unit.mk UNIT=$*
	cd test && $(PYTHON) -m cocotb_tools.check_results results_$*.xml

formal: $(addprefix formal-,$(FORMAL))

# sby exits with a non-zero code when an assertion fails or a cover is not reached
formal-%:
	cd test/formal && sby -f $*.sby

# The testbench always exits with status 0, so the last line fails the target unless the
# testbench printed its PASS summary
test-crc-unit:
	mkdir -p $(CRC_UNIT_BUILD)
	iverilog -g2012 -Wall -o $(CRC_UNIT_BUILD)/crc_unit_tb.vvp \
	  src/crc_unit.sv test/crc_unit/crc_unit_tb.sv
	vvp -n $(CRC_UNIT_BUILD)/crc_unit_tb.vvp | tee $(CRC_UNIT_BUILD)/crc_unit_tb.log
	grep -q '^PASS: crc_unit_tb' $(CRC_UNIT_BUILD)/crc_unit_tb.log

test-host-regs:
	mkdir -p $(HOST_REGS_BUILD)
	iverilog -g2012 -Wall -o $(HOST_REGS_BUILD)/host_regs_tb.vvp \
	  src/fifo.sv src/host_regs.sv test/host_regs/host_regs_tb.sv
	vvp -n $(HOST_REGS_BUILD)/host_regs_tb.vvp | tee $(HOST_REGS_BUILD)/host_regs_tb.log
	grep -q '^PASS: host_regs_tb' $(HOST_REGS_BUILD)/host_regs_tb.log

clean:
	$(MAKE) -C test clean
	rm -rf $(CRC_UNIT_BUILD) $(HOST_REGS_BUILD)
	$(foreach unit,$(UNITS),$(MAKE) -C test -f unit.mk UNIT=$(unit) clean;)
	rm -f test/results_*.xml
	$(foreach unit,$(FORMAL),rm -rf test/formal/$(unit) test/formal/$(unit)_*/;)
