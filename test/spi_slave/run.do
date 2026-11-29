# Questa/ModelSim script for spi_slave_tb. Run from this folder: vsim -do run.do
# Add +seed=<n> to the vsim line to change the random seed
# The SRAM models are copied from the IHP PDK, ihp-sg13g2/libs.ref/sg13g2_sram/verilog
set SRAM_MODELS ../ihp_sram

vlib work
# FUNCTIONAL selects the PDK model's zero-delay variant, without timing checks.
# 2892: Questa rejects `input logic` ports under `default_nettype none`, as in
# test/bootloader/run.do
vlog -sv +define+FUNCTIONAL -suppress 2892 \
  ../../src/sync_2ff.sv \
  ../../src/spi_slave.sv \
  ../../src/bootloader.sv \
  ../../src/imem_port.sv \
  $SRAM_MODELS/RM_IHPSG13_1P_64x16_c2.v \
  $SRAM_MODELS/RM_IHPSG13_1P_core_behavioral.v \
  spi_slave_tb.sv

vsim -voptargs=+acc work.spi_slave_tb
add wave -r /spi_slave_tb/*
run -all
