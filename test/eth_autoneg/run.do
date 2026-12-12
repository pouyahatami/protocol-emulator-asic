# Questa/ModelSim script for eth_autoneg_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/eth_timebase.sv \
  ../../src/eth_link.sv \
  ../../src/eth_autoneg.sv \
  eth_autoneg_tb.sv

vsim -voptargs=+acc work.eth_autoneg_tb
add wave -r /eth_autoneg_tb/*
run -all
