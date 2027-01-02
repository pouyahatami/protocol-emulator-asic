.PHONY: help test test-top test-units test-crc-unit test-host-regs test-fifo test-host clean

# Modules under src/ that have a unit testbench at test/<module>_tb.py
UNITS = pio_sm_ctrl pio_sm_clkdiv pio_sm_pc pio_sm_decode pio_sm_delay pio_sm_scratch \
        pio_sm_osr pio_sm_pins pio_sm fifo

PYTHON ?= python3

CRC_UNIT_BUILD = test/sim_build/crc_unit
HOST_REGS_BUILD = test/sim_build/host_regs

help:
	@echo "make test          - run the top-level suite, unit suites, crc_unit, host_regs, and host"
	@echo "make test-top      - run the top-level cocotb test suite"
	@echo "make test-units    - run every unit test suite"
	@echo "make test-<unit>   - run one unit test suite, for example make test-pio_sm_ctrl"
	@echo "make test-crc-unit - run the crc_unit testbench in Icarus Verilog"
	@echo "make test-host-regs - run the host_regs testbench in Icarus Verilog"
	@echo "make test-fifo     - run the cocotb fifo testbench"
	@echo "make test-host     - run the host loader and assembler tests"
	@echo "make clean         - remove cocotb, crc_unit, host_regs, and host build products"

test: test-top test-units test-crc-unit test-host-regs

test-units: $(addprefix test-,$(UNITS))

# cocotb exits successfully even when tests fail, so each suite's results file is checked
test-top:
	$(MAKE) -C test -B
	cd test && $(PYTHON) -m cocotb_tools.check_results results.xml

test-%:
	$(MAKE) -C test -B -f unit.mk UNIT=$*
	cd test && $(PYTHON) -m cocotb_tools.check_results results_$*.xml

# Host loader and assembler. Kept as one block so that it adds to test and clean from one place
.PHONY: test-host clean-host
test: test-host
clean: clean-host

test-host:
	python3 -m pytest -p no:cacheprovider firmware/host/tests
	$(MAKE) -C firmware/host/sim memory

clean-host:
	$(MAKE) -C firmware/host/sim clean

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
	$(foreach unit,$(UNITS),$(MAKE) -C test -f unit.mk UNIT=$(unit) clean;)
	rm -f test/results_*.xml
	rm -rf $(CRC_UNIT_BUILD) $(HOST_REGS_BUILD)
