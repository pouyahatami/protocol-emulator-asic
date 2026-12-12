# Questa/ModelSim script for eth_10baset_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/sync_2ff.sv \
  ../../src/crc_unit.sv \
  ../../src/eth_timebase.sv \
  ../../src/byte_fifo.sv \
  ../../src/eth_tx_bus.sv \
  ../../src/eth_rx_bus.sv \
  ../../src/eth_tx.sv \
  ../../src/eth_rx_cdr.sv \
  ../../src/eth_rx.sv \
  ../../src/eth_link.sv \
  ../../src/eth_autoneg.sv \
  ../../src/eth_10baset.sv \
  eth_10baset_tb.sv

vsim -voptargs=+acc work.eth_10baset_tb
add wave -r /eth_10baset_tb/*
run -all
