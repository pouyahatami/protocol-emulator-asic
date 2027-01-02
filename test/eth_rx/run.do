# Questa/ModelSim script for eth_rx_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/crc_unit.sv \
  ../../src/eth_rx.sv \
  eth_rx_tb.sv

vsim -voptargs=+acc work.eth_rx_tb
add wave -r /eth_rx_tb/*
run -all
