# Questa/ModelSim script for host_regs_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/fifo.sv \
  ../../src/host_regs.sv \
  host_regs_tb.sv

vsim -voptargs=+acc work.host_regs_tb
add wave -r /host_regs_tb/*
run -all
