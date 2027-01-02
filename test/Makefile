# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
# Relative so that make prerequisites survive a checkout path that contains spaces
SRC_DIR = ../src
PROJECT_SOURCES = project.v sync_2ff.sv spi_slave.sv bootloader.sv imem_port.sv fifo.sv \
  host_regs.sv sram_64x16_bb.sv \
  pio/pio_pkg.sv pio/pio_sm_clkdiv.sv pio/pio_sm_ctrl.sv pio/pio_sm_pc.sv pio/pio_sm_decode.sv \
  pio/pio_sm_delay.sv pio/pio_sm_scratch.sv pio/pio_sm_osr.sv pio/pio_sm_isr.sv \
  pio/pio_sm_pins.sv pio/pio_sm_pins_in.sv pio/pio_sm.sv sm_slot.sv pin_mux.sv

# Behavioural model of the IHP SRAM macro, for RTL and gate-level simulation. FUNCTIONAL selects
# the model's zero-delay variant. SIM also skips the macro's black box in src/sram_64x16_bb.sv.
SRAM_MODEL = ihp_sram/RM_IHPSG13_1P_64x16_c2.v ihp_sram/RM_IHPSG13_1P_core_behavioral.v
VERILOG_SOURCES += $(SRAM_MODEL)
COMPILE_ARGS += -DFUNCTIONAL -DSIM

ifneq ($(GATES),yes)

# RTL simulation:
SIM_BUILD				= sim_build/rtl
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation:
SIM_BUILD				= sim_build/gl
COMPILE_ARGS    += -DGL_TEST
VERILOG_SOURCES += $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_io/verilog/sg13cmos5l_io.v
VERILOG_SOURCES += $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v
VERILOG_SOURCES += $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += gate_level_netlist.v

endif

# Allow sharing configuration between design and testbench via `include`:
COMPILE_ARGS 		+= -I$(SRC_DIR)

# Include the testbench sources:
VERILOG_SOURCES += tb.v
TOPLEVEL = tb

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES ?= test,test_state_machines

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim
