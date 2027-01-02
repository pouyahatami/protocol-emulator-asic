/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// One state machine and the owner multiplexer of its instruction SRAM; see docs/sm_slot.md
module sm_slot (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        enable,

    // Configuration. Must not change while enable is high
    input  logic [15:0] clkdiv,
    input  logic [4:0]  wrap_top,
    input  logic [4:0]  wrap_bottom,
    input  logic [2:0]  sideset_count,
    input  logic        sideset_opt,
    input  logic [4:0]  sideset_base,
    input  logic [4:0]  out_base,
    input  logic [3:0]  out_count,
    input  logic        shift_right,
    input  logic [4:0]  in_base,
    input  logic        in_shift_right,

    // Host access from imem_port. Has no effect while enable is high
    input  logic        host_men,
    input  logic        host_wen,
    input  logic        host_ren,
    input  logic [5:0]  host_addr,
    output logic [15:0] host_dout,

    // SRAM macro pins. The write data goes from imem_port to the macro directly
    output logic        sram_men,
    output logic        sram_wen,
    output logic        sram_ren,
    output logic [5:0]  sram_addr,
    input  logic [15:0] sram_dout,

    input  logic [7:0]  txf_data,
    input  logic        txf_empty,
    output logic        txf_pop,
    output logic [7:0]  rxf_data,
    output logic        rxf_push,
    input  logic        rxf_full,

    input  logic [23:0] pins_in,
    output logic [23:0] pins_out,
    output logic [23:0] pins_oe,

    output logic        stalled,
    output logic [4:0]  pc,
    output logic        unsupported
);

  logic [4:0]  imem_addr;
  logic [15:0] tick_clocks;

  // The enable bit alone selects the owner, so the host can never delay an instruction fetch
  always_comb begin
    if (enable) begin
      sram_men  = 1'b1;
      sram_wen  = 1'b0;
      sram_ren  = 1'b1;
      sram_addr = {1'b0, imem_addr};
      host_dout = 16'h0000;
    end else begin
      sram_men  = host_men;
      sram_wen  = host_wen;
      sram_ren  = host_ren;
      sram_addr = host_addr;
      host_dout = sram_dout;
    end
  end

  // The SRAM answers one clock after the address, so with one clock per tick every tick would
  // execute the instruction before the one at the PC
  assign tick_clocks = (clkdiv < 16'd2) ? 16'd2 : clkdiv;

  pio_sm i_pio_sm (
      .*,
      .clkdiv   (tick_clocks),
      .imem_data(sram_dout)
  );

endmodule

`default_nettype wire
