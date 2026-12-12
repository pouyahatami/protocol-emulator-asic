# Questa/ModelSim script for crc_unit_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/crc_unit.sv \
  crc_unit_tb.sv

vsim -voptargs=+acc work.crc_unit_tb
add wave -r /crc_unit_tb/*
run -all
