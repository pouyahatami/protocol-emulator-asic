.PHONY: help test test-cocotb test-crc-unit test-host-regs test-fifo test-protocol-decode \
  measure-protocols clean

CRC_UNIT_BUILD = test/sim_build/crc_unit
HOST_REGS_BUILD = test/sim_build/host_regs

help:
	@echo "make test           - run the cocotb RTL test suite and the module testbenches"
	@echo "make test-cocotb    - run the cocotb RTL test suite"
	@echo "make test-crc-unit  - run the crc_unit testbench in Icarus Verilog"
	@echo "make test-host-regs - run the host_regs testbench in Icarus Verilog"
	@echo "make test-fifo      - run the cocotb fifo testbench"
	@echo "make test-protocol-decode - run UART and SPI on the full design and decode them with sigrok"
	@echo "make measure-protocols    - measure bit timing errors and the highest working rates"
	@echo "make clean          - remove build products"

test: test-cocotb test-crc-unit test-host-regs test-fifo test-protocol-decode

test-cocotb:
	$(MAKE) -C test -B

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

# cocotb returns success when a test fails, so the results file is checked for a failure
test-fifo:
	$(MAKE) -C test -B -f unit.mk UNIT=fifo
	! grep -q '<failure' test/results_fifo.xml

# Needs sigrok-cli, see docs/protocol_decode.md. The script exits with status 1 on any mismatch
test-protocol-decode:
	python3 test/protocol_decode/run_protocol_checks.py check

measure-protocols:
	python3 test/protocol_decode/run_protocol_checks.py measure

clean:
	$(MAKE) -C test clean
	rm -rf $(CRC_UNIT_BUILD) $(HOST_REGS_BUILD) test/sim_build/fifo test/results_fifo.xml \
	  test/sim_build/protocol test/sim_build/protocol_gl
