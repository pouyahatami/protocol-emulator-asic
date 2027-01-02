.PHONY: help test test-top test-units test-crc-unit test-host-regs test-pin-mux test-sm-slot \
  test-fifo test-host test-protocol-decode measure-protocols formal clean

CRC_UNIT_BUILD = test/sim_build/crc_unit
HOST_REGS_BUILD = test/sim_build/host_regs
PIN_MUX_BUILD = test/sim_build/pin_mux
SM_SLOT_BUILD = test/sim_build/sm_slot

# Modules under src/ that have a unit testbench at test/<module>_tb.py
UNITS = pio_sm_ctrl pio_sm_clkdiv pio_sm_pc pio_sm_decode pio_sm_delay pio_sm_scratch \
        pio_sm_osr pio_sm_isr pio_sm_pins pio_sm_pins_in pio_sm fifo

# Modules under src/ that have a formal harness at test/formal/<module>.sby
FORMAL = pio_sm_ctrl pio_sm_delay pio_sm_osr fifo pio_sm

PYTHON ?= python3

help:
	@echo "make test          - run the cocotb suites, module testbenches, and host tests"
	@echo "make test-top      - run the top-level cocotb test suite"
	@echo "make test-units    - run every unit test suite"
	@echo "make test-<unit>   - run one unit test suite, for example make test-pio_sm_ctrl"
	@echo "make test-crc-unit - run the crc_unit testbench in Icarus Verilog"
	@echo "make test-host-regs - run the host_regs testbench in Icarus Verilog"
	@echo "make test-pin-mux  - run the pin_mux testbench in Icarus Verilog"
	@echo "make test-sm-slot  - run the sm_slot testbench in Icarus Verilog"
	@echo "make test-fifo     - run the cocotb fifo testbench"
	@echo "make test-host     - run the host loader and assembler tests"
	@echo "make test-protocol-decode - run UART and SPI on the full design and decode them with sigrok"
	@echo "make measure-protocols    - measure bit timing errors and the highest working rates"
	@echo "make formal        - run every SymbiYosys formal job"
	@echo "make formal-<unit> - run one formal job, for example make formal-pio_sm_ctrl"
	@echo "make clean         - remove cocotb, host, and SymbiYosys build products"

test: test-top test-units test-crc-unit test-host-regs test-pin-mux test-sm-slot \
  test-protocol-decode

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

test-pin-mux:
	mkdir -p $(PIN_MUX_BUILD)
	iverilog -g2012 -Wall -o $(PIN_MUX_BUILD)/pin_mux_tb.vvp \
	  src/sync_2ff.sv src/pin_mux.sv test/pin_mux/pin_mux_tb.sv
	vvp -n $(PIN_MUX_BUILD)/pin_mux_tb.vvp | tee $(PIN_MUX_BUILD)/pin_mux_tb.log
	grep -q '^PASS: pin_mux_tb' $(PIN_MUX_BUILD)/pin_mux_tb.log

test-sm-slot:
	mkdir -p $(SM_SLOT_BUILD)
	iverilog -g2012 -Wall -DFUNCTIONAL -DSIM -o $(SM_SLOT_BUILD)/sm_slot_tb.vvp \
	  test/ihp_sram/RM_IHPSG13_1P_64x16_c2.v test/ihp_sram/RM_IHPSG13_1P_core_behavioral.v \
	  src/pio/pio_pkg.sv $(wildcard src/pio/pio_sm*.sv) src/sm_slot.sv test/sm_slot/sm_slot_tb.sv
	vvp -n $(SM_SLOT_BUILD)/sm_slot_tb.vvp | tee $(SM_SLOT_BUILD)/sm_slot_tb.log
	grep -q '^PASS: sm_slot_tb' $(SM_SLOT_BUILD)/sm_slot_tb.log

# Needs sigrok-cli, see docs/protocol_decode.md. The script exits with status 1 on any mismatch
test-protocol-decode:
	python3 test/protocol_decode/run_protocol_checks.py check

measure-protocols:
	python3 test/protocol_decode/run_protocol_checks.py measure

clean:
	$(MAKE) -C test clean
	rm -rf $(CRC_UNIT_BUILD) $(HOST_REGS_BUILD) $(PIN_MUX_BUILD) $(SM_SLOT_BUILD) \
	  test/sim_build/protocol test/sim_build/protocol_gl
	$(foreach unit,$(UNITS),$(MAKE) -C test -f unit.mk UNIT=$(unit) clean;)
	rm -f test/results_*.xml
	$(foreach unit,$(FORMAL),rm -rf test/formal/$(unit) test/formal/$(unit)_*/;)
