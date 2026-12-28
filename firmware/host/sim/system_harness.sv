/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Test-only top level that connects the host interface to four state machines; see ../README.md
module system_harness (
    input  logic       clk,
    input  logic       rst_n,
    input  logic [7:0] ui_in,
    input  logic [7:0] uio_in,
    output logic [7:0] uo_out
);

  logic        miso;
  logic        cs_asserted;
  logic [15:0] rx_word;
  logic        word_ready;
  logic [15:0] tx_word;
  logic        tx_load;

  logic        sram_men;
  logic        sram_wen;
  logic        sram_ren;
  logic [7:0]  sram_addr;
  logic [15:0] sram_din;
  logic [15:0] sram_dout;

  logic [7:0]  reg_addr;
  logic        reg_wen;
  logic [15:0] reg_wdata;
  logic        reg_load;
  logic        reg_sent;
  logic [15:0] reg_rdata;
  logic        reg_addr_hold;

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

  logic [3:0]       mem_men;
  logic             mem_wen;
  logic             mem_ren;
  logic [5:0]       mem_addr;
  logic [15:0]      mem_din;
  logic [3:0][15:0] mem_dout;
  logic [3:0][23:0] sm_pins_out;
  logic [23:0]      pins_out;
  logic [23:0]      pins_meta_q;
  logic [23:0]      pins_in_q;

  spi_slave i_spi_slave (.*, .sclk(ui_in[0]), .cs_n(ui_in[1]), .mosi(ui_in[2]));

  bootloader #(.ADDR_WIDTH(8)) i_bootloader (.*);

  host_regs i_host_regs (.*);

  imem_port i_imem_port (
      .*,
      .men      (sram_men),
      .wen      (sram_wen),
      .ren      (sram_ren),
      .addr     (sram_addr),
      .din      (sram_din),
      .dout     (sram_dout),
      .mem0_men (mem_men[0]),
      .mem1_men (mem_men[1]),
      .mem2_men (mem_men[2]),
      .mem3_men (mem_men[3]),
      .mem0_dout(mem_dout[0]),
      .mem1_dout(mem_dout[1]),
      .mem2_dout(mem_dout[2]),
      .mem3_dout(mem_dout[3])
  );

  // Pins 0 to 7 are ui_in, 8 to 15 uo_out and 16 to 23 uio
  always_ff @(posedge clk) begin
    pins_meta_q <= {uio_in, uo_out, ui_in};
    pins_in_q   <= pins_meta_q;
  end

  // A state machine leaves the pins it does not drive at their reset value of 1, so an AND
  // merges the four without a pin ownership register
  assign pins_out = sm_pins_out[0] & sm_pins_out[1] & sm_pins_out[2] & sm_pins_out[3];
  assign uo_out   = {pins_out[15:9], miso};

  for (genvar n = 0; n < 4; n++) begin : gen_sm
    logic [4:0] imem_addr;

    // An enabled state machine owns its SRAM port and reads every clock
    RM_IHPSG13_1P_64x16_c2 i_imem (
        .A_CLK (clk),
        .A_MEN (sm_enable[n] || mem_men[n]),
        .A_WEN (!sm_enable[n] && mem_wen),
        .A_REN (sm_enable[n] || mem_ren),
        .A_ADDR(sm_enable[n] ? {1'b0, imem_addr} : mem_addr),
        .A_DIN (mem_din),
        .A_DLY (1'b1),
        .A_DOUT(mem_dout[n])
    );

    pio_sm i_sm (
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
        .imem_addr     (imem_addr),
        .imem_data     (mem_dout[n]),
        .txf_data      (txf_data[n]),
        .txf_empty     (txf_empty[n]),
        .txf_pop       (txf_pop[n]),
        .rxf_data      (rxf_data[n]),
        .rxf_push      (rxf_push[n]),
        .rxf_full      (rxf_full[n]),
        .pins_in       (pins_in_q),
        .pins_out      (sm_pins_out[n]),
        .pins_oe       (),
        .stalled       (sm_stalled[n]),
        .pc            (sm_pc[n]),
        .unsupported   (sm_unsupported[n])
    );
  end

endmodule

`default_nettype wire
