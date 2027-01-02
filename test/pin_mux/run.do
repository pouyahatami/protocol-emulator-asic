# Questa/ModelSim script for pin_mux_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 \
  ../../src/sync_2ff.sv \
  ../../src/pin_mux.sv \
  pin_mux_tb.sv

vsim -voptargs=+acc work.pin_mux_tb
add wave -r /pin_mux_tb/*
run -all
