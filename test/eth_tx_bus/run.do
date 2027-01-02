# Questa/ModelSim script for eth_tx_bus_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/sync_2ff.sv \
  ../../src/eth_tx_bus.sv \
  eth_tx_bus_tb.sv

vsim -voptargs=+acc work.eth_tx_bus_tb
add wave -r /eth_tx_bus_tb/*
run -all
