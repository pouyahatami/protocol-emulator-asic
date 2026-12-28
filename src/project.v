/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Top level: the SPI host interface, the instruction SRAMs, the state machines and their pins
module tt_um_pouyahatami_protocol_emulator (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

  // Loader pins, as assigned by ADR-004
  logic sclk;
  logic cs_n;
  logic mosi;
  logic miso;

  assign sclk = ui_in[0];
  assign cs_n = ui_in[1];
  assign mosi = ui_in[2];

  // spi_slave to bootloader
  logic        cs_asserted;
  logic [15:0] rx_word;
  logic        word_ready;
  logic [15:0] tx_word;
  logic        tx_load;

  // bootloader to the imem_port access port
  logic        sram_men;
  logic        sram_wen;
  logic        sram_ren;
  logic [7:0]  sram_addr;
  logic [15:0] sram_din;
  logic [15:0] sram_dout;

  // bootloader to host_regs
  logic [7:0]  reg_addr;
  logic        reg_wen;
  logic [15:0] reg_wdata;
  logic        reg_load;
  logic        reg_sent;
  logic [15:0] reg_rdata;
  logic        reg_addr_hold;

  // imem_port to the state machine slots. Index n belongs to state machine n
  logic [3:0]       host_men;
  logic             host_wen;
  logic             host_ren;
  logic [5:0]       host_addr;
  logic [15:0]      mem_din;
  logic [3:0][15:0] host_dout;

  // State machine slots to the macros
  logic [3:0]       mem_men;
  logic [3:0]       mem_wen;
  logic [3:0]       mem_ren;
  logic [3:0][5:0]  mem_addr;
  logic [3:0][15:0] mem_dout;

  // host_regs to the state machine slots
  logic [3:0]       sm_enable;
  logic [3:0]       sm_rst_n;
  logic [3:0][15:0] sm_clkdiv;
  logic [3:0][4:0]  sm_wrap_bottom;
  logic [3:0][4:0]  sm_wrap_top;
  logic [3:0][4:0]  sm_sideset_base;
  logic [3:0][2:0]  sm_sideset_count;
  logic [3:0]       sm_sideset_opt;
  logic [3:0][4:0]  sm_out_base;
  logic [3:0][3:0]  sm_out_count;
  logic [3:0]       sm_out_shift_right;
  logic [3:0][4:0]  sm_in_base;
  logic [3:0]       sm_in_shift_right;
  logic [3:0][4:0]  sm_pc;
  logic [3:0]       sm_stalled;
  logic [3:0]       sm_unsupported;
  logic [3:0][7:0]  txf_data;
  logic [3:0]       txf_empty;
  logic [3:0]       txf_pop;
  logic [3:0][7:0]  rxf_data;
  logic [3:0]       rxf_push;
  logic [3:0]       rxf_full;

  // State machine slots to pin_mux
  logic [3:0][23:0] sm_pins_out;
  logic [3:0][23:0] sm_pins_oe;
  logic [23:0]      pins_in;

  spi_slave i_spi_slave (.*);

  bootloader #(
      .ADDR_WIDTH(8)
  ) i_bootloader (.*);

  host_regs i_host_regs (.*);

  imem_port i_imem_port (
      .*,
      .men      (sram_men),
      .wen      (sram_wen),
      .ren      (sram_ren),
      .addr     (sram_addr),
      .din      (sram_din),
      .dout     (sram_dout),
      .mem0_men (host_men[0]),
      .mem1_men (host_men[1]),
      .mem2_men (host_men[2]),
      .mem3_men (host_men[3]),
      .mem_wen  (host_wen),
      .mem_ren  (host_ren),
      .mem_addr (host_addr),
      .mem0_dout(host_dout[0]),
      .mem1_dout(host_dout[1]),
      .mem2_dout(host_dout[2]),
      .mem3_dout(host_dout[3])
  );

  pin_mux i_pin_mux (.*);

  for (genvar n = 0; n < 4; n++) begin : gen_sm
    sm_slot i_sm_slot (
        .clk           (clk),
        .rst_n         (sm_rst_n[n]),
        .enable        (sm_enable[n]),
        .clkdiv        (sm_clkdiv[n]),
        .wrap_top      (sm_wrap_top[n]),
        .wrap_bottom   (sm_wrap_bottom[n]),
        .sideset_count (sm_sideset_count[n]),
        .sideset_opt   (sm_sideset_opt[n]),
        .sideset_base  (sm_sideset_base[n]),
        .out_base      (sm_out_base[n]),
        .out_count     (sm_out_count[n]),
        .shift_right   (sm_out_shift_right[n]),
        .in_base       (sm_in_base[n]),
        .in_shift_right(sm_in_shift_right[n]),
        .host_men      (host_men[n]),
        .host_wen      (host_wen),
        .host_ren      (host_ren),
        .host_addr     (host_addr),
        .host_dout     (host_dout[n]),
        .sram_men      (mem_men[n]),
        .sram_wen      (mem_wen[n]),
        .sram_ren      (mem_ren[n]),
        .sram_addr     (mem_addr[n]),
        .sram_dout     (mem_dout[n]),
        .txf_data      (txf_data[n]),
        .txf_empty     (txf_empty[n]),
        .txf_pop       (txf_pop[n]),
        .rxf_data      (rxf_data[n]),
        .rxf_push      (rxf_push[n]),
        .rxf_full      (rxf_full[n]),
        .pins_in       (pins_in),
        .pins_out      (sm_pins_out[n]),
        .pins_oe       (sm_pins_oe[n]),
        .stalled       (sm_stalled[n]),
        .pc            (sm_pc[n]),
        .unsupported   (sm_unsupported[n])
    );
  end

  // IHP single-port 64x16 SRAM, one per state machine. The read is synchronous: A_DOUT changes
  // after the rising edge of A_CLK that samples A_MEN and A_REN high, and holds its value
  // otherwise. A_DLY must be tied high per the datasheet
  RM_IHPSG13_1P_64x16_c2 i_imem0 (
      .A_CLK (clk),
      .A_MEN (mem_men[0]),
      .A_WEN (mem_wen[0]),
      .A_REN (mem_ren[0]),
      .A_ADDR(mem_addr[0]),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem_dout[0])
  );

  RM_IHPSG13_1P_64x16_c2 i_imem1 (
      .A_CLK (clk),
      .A_MEN (mem_men[1]),
      .A_WEN (mem_wen[1]),
      .A_REN (mem_ren[1]),
      .A_ADDR(mem_addr[1]),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem_dout[1])
  );

  RM_IHPSG13_1P_64x16_c2 i_imem2 (
      .A_CLK (clk),
      .A_MEN (mem_men[2]),
      .A_WEN (mem_wen[2]),
      .A_REN (mem_ren[2]),
      .A_ADDR(mem_addr[2]),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem_dout[2])
  );

  RM_IHPSG13_1P_64x16_c2 i_imem3 (
      .A_CLK (clk),
      .A_MEN (mem_men[3]),
      .A_WEN (mem_wen[3]),
      .A_REN (mem_ren[3]),
      .A_ADDR(mem_addr[3]),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem_dout[3])
  );

  // Tiny Tapeout holds ena high whenever the design is selected
  logic unused;
  assign unused = &{ena, 1'b0};

endmodule

`default_nettype wire
