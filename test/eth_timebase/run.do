# Questa/ModelSim script for eth_timebase_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/eth_timebase.sv \
  eth_timebase_tb.sv

vsim -voptargs=+acc work.eth_timebase_tb
add wave -r /eth_timebase_tb/*
run -all
