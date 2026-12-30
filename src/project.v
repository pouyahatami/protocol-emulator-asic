/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Top level: the SPI host interface and the four instruction SRAMs; see docs/info.md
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

  // rst_n can be released at any point in the clk period, so no register uses the pin directly
  logic rst_n_sync;

  sync_2ff i_sync_rst_n (
      .clk    (clk),
      .rst_n  (1'b1),
      .async_i(rst_n),
      .sync_o (rst_n_sync)
  );

  // spi_slave to bootloader
  logic        cs_n_sync;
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

  // imem_port to the macros
  logic        mem0_men;
  logic        mem1_men;
  logic        mem2_men;
  logic        mem3_men;
  logic        mem_wen;
  logic        mem_ren;
  logic [5:0]  mem_addr;
  logic [15:0] mem_din;
  logic [15:0] mem0_dout;
  logic [15:0] mem1_dout;
  logic [15:0] mem2_dout;
  logic [15:0] mem3_dout;

  // .* would connect the rst_n pin, so every instance names rst_n_sync
  spi_slave i_spi_slave (
      .*,
      .rst_n(rst_n_sync)
  );

  bootloader #(
      .ADDR_WIDTH(8)
  ) i_bootloader (
      .*,
      .rst_n(rst_n_sync)
  );

  // The state machines do not exist yet, so their side of the registers and FIFOs is idle
  host_regs i_host_regs (
      .*,
      .rst_n             (rst_n_sync),
      .sm_enable         (),
      .sm_rst_n          (),
      .sm_clkdiv         (),
      .sm_wrap_bottom    (),
      .sm_wrap_top       (),
      .sm_sideset_base   (),
      .sm_sideset_count  (),
      .sm_sideset_opt    (),
      .sm_out_base       (),
      .sm_out_count      (),
      .sm_out_shift_right(),
      .sm_in_base        (),
      .sm_in_shift_right (),
      .sm_pc             (20'b0),
      .sm_stalled        (4'b0),
      .sm_unsupported    (4'b0),
      .txf_data          (),
      .txf_empty         (),
      .txf_pop           (4'b0),
      .rxf_data          (32'b0),
      .rxf_push          (4'b0),
      .rxf_full          ()
  );

  imem_port i_imem_port (
      .*,
      .rst_n(rst_n_sync),
      .men  (sram_men),
      .wen  (sram_wen),
      .ren  (sram_ren),
      .addr (sram_addr),
      .din  (sram_din),
      .dout (sram_dout)
  );

  // IHP single-port 64x16 SRAM, one per state machine. The read is synchronous: A_DOUT changes
  // after the rising edge of A_CLK that samples A_MEN and A_REN high, and holds its value
  // otherwise. A_DLY must be tied high per the datasheet
  RM_IHPSG13_1P_64x16_c2 i_imem0 (
      .A_CLK (clk),
      .A_MEN (mem0_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem0_dout)
  );

  RM_IHPSG13_1P_64x16_c2 i_imem1 (
      .A_CLK (clk),
      .A_MEN (mem1_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem1_dout)
  );

  RM_IHPSG13_1P_64x16_c2 i_imem2 (
      .A_CLK (clk),
      .A_MEN (mem2_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem2_dout)
  );

  RM_IHPSG13_1P_64x16_c2 i_imem3 (
      .A_CLK (clk),
      .A_MEN (mem3_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem3_dout)
  );

  // Placeholder until the state machines own the other pins. LibreLane aborts the GDS build when
  // an input pin reaches no logic, so the unused inputs are folded into uo_out[7:1]. Updates
  // only while ena is high, so ena is connected too
  logic [6:0] unused_pin_digest_q;

  always_ff @(posedge clk) begin
    if (!rst_n_sync) unused_pin_digest_q <= 7'd0;
    else if (ena)    unused_pin_digest_q <= {ui_in[7:3], uio_in[7:6]} ^ {1'b0, uio_in[5:0]};
  end

  assign uo_out  = {unused_pin_digest_q, miso};

  // No protocol owns the bidirectional pins yet, so they stay inputs
  assign uio_out = 8'b0;
  assign uio_oe  = 8'b0;

endmodule

`default_nettype wire
