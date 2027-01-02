# Questa/ModelSim script for eth_tx_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/crc_unit.sv \
  ../../src/eth_tx.sv \
  eth_tx_tb.sv

vsim -voptargs=+acc work.eth_tx_tb
add wave -r /eth_tx_tb/*
run -all
