# Questa/ModelSim script for eth_rx_cdr_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/sync_2ff.sv \
  ../../src/eth_rx_cdr.sv \
  eth_rx_cdr_tb.sv

vsim -voptargs=+acc work.eth_rx_cdr_tb
add wave -r /eth_rx_cdr_tb/*
run -all
