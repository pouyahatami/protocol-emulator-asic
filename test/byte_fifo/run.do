# Questa/ModelSim script for byte_fifo_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/byte_fifo.sv \
  byte_fifo_tb.sv

vsim -voptargs=+acc work.byte_fifo_tb
add wave -r /byte_fifo_tb/*
run -all
