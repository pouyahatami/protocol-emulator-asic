.PHONY: help test test-cocotb test-crc-unit clean

CRC_UNIT_BUILD = test/sim_build/crc_unit

help:
	@echo "make test          - run the cocotb RTL test suite and the module testbenches"
	@echo "make test-cocotb   - run the cocotb RTL test suite"
	@echo "make test-crc-unit - run the crc_unit testbench in Icarus Verilog"
	@echo "make clean         - remove build products"

test: test-cocotb test-crc-unit

test-cocotb:
	$(MAKE) -C test -B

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

clean:
	$(MAKE) -C test clean
	rm -rf $(CRC_UNIT_BUILD)
