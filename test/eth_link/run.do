# Questa/ModelSim script for eth_link_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/eth_link.sv \
  eth_link_tb.sv

vsim -voptargs=+acc work.eth_link_tb
add wave -r /eth_link_tb/*
run -all
