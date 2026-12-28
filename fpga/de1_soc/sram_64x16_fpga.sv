/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Block RAM with the behavior of the IHP 64x16 SRAM macro; see README.md
module sram_64x16_fpga (
    input  logic        clk,
    input  logic        men,
    input  logic        wen,
    input  logic        ren,
    input  logic [5:0]  addr,
    input  logic [15:0] din,
    output logic [15:0] dout
);

  (* ramstyle = "M10K" *) logic [15:0] memory [0:63];

  // The macro powers up with undefined contents. A non-zero pattern exposes a program that relies
  // on cleared memory
  initial begin
    for (int i = 0; i < 64; i++) memory[i] = 16'hA5C3 ^ 16'(i * 257);
  end

  logic [15:0] read_q;
  logic [15:0] din_q;
  logic        write_through_q;

  always_ff @(posedge clk) begin
    if (men && wen) memory[addr] <= din;
    if (men && ren) read_q <= memory[addr];
  end

  // Quartus does not map a write-through read to block RAM, so the written word goes around it
  always_ff @(posedge clk) begin
    if (men && ren) begin
      write_through_q <= wen;
      din_q           <= din;
    end
  end

  assign dout = write_through_q ? din_q : read_q;

endmodule

`default_nettype wire
