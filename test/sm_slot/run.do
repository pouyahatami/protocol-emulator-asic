# Questa/ModelSim script for sm_slot_tb. Run from this folder: vsim -do run.do
vlib work
# 2892: Questa rejects `input logic` ports under `default_nettype none`
vlog -sv -suppress 2892 +define+FUNCTIONAL +define+SIM \
  ../ihp_sram/RM_IHPSG13_1P_64x16_c2.v \
  ../ihp_sram/RM_IHPSG13_1P_core_behavioral.v \
  ../../src/pio/pio_pkg.sv \
  {*}[glob ../../src/pio/pio_sm*.sv] \
  ../../src/sm_slot.sv \
  sm_slot_tb.sv

vsim -voptargs=+acc work.sm_slot_tb
add wave -r /sm_slot_tb/*
run -all
