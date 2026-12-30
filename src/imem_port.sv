/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Joins the four 64x16 instruction SRAMs into one 256-word memory; see docs/imem_port.md
module imem_port (
    input  logic        clk,
    input  logic        rst_n,

    // Access port, with the same signal meaning and timing as the macro pins
    input  logic        men,
    input  logic        wen,
    input  logic        ren,
    input  logic [7:0]  addr,
    input  logic [15:0] din,
    output logic [15:0] dout,

    // Macro side. Only the memory enables are separate per macro
    output logic        mem0_men,
    output logic        mem1_men,
    output logic        mem2_men,
    output logic        mem3_men,
    output logic        mem_wen,
    output logic        mem_ren,
    output logic [5:0]  mem_addr,
    output logic [15:0] mem_din,
    input  logic [15:0] mem0_dout,
    input  logic [15:0] mem1_dout,
    input  logic [15:0] mem2_dout,
    input  logic [15:0] mem3_dout
);

  // Captured on reads only, because a macro output changes only after a read
  logic [1:0] read_bank_q;

  always_ff @(posedge clk) begin
    if (!rst_n)          read_bank_q <= 2'd0;
    else if (men && ren) read_bank_q <= addr[7:6];
  end

  always_comb begin
    mem0_men = men && (addr[7:6] == 2'd0);
    mem1_men = men && (addr[7:6] == 2'd1);
    mem2_men = men && (addr[7:6] == 2'd2);
    mem3_men = men && (addr[7:6] == 2'd3);
    mem_wen  = wen;
    mem_ren  = ren;
    mem_addr = addr[5:0];
    mem_din  = din;

    case (read_bank_q)
      2'd0:    dout = mem0_dout;
      2'd1:    dout = mem1_dout;
      2'd2:    dout = mem2_dout;
      default: dout = mem3_dout;
    endcase
  end

endmodule

`default_nettype wire
