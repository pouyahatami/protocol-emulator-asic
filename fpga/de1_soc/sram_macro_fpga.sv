/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Stands in for the IHP SRAM macro, so that src/project.v builds unchanged; see README.md
module RM_IHPSG13_1P_64x16_c2 (
    input  logic        A_CLK,
    input  logic        A_MEN,
    input  logic        A_WEN,
    input  logic        A_REN,
    input  logic [5:0]  A_ADDR,
    input  logic [15:0] A_DIN,
    input  logic        A_DLY,
    output logic [15:0] A_DOUT
);

  // The delay setting has no meaning in block RAM
  logic unused_dly;
  assign unused_dly = A_DLY;

  // The instance has the name used in the IHP model, because test/test.py reads its memory
  sram_64x16_fpga i_SRAM_1P_behavioral (
      .clk (A_CLK),
      .men (A_MEN),
      .wen (A_WEN),
      .ren (A_REN),
      .addr(A_ADDR),
      .din (A_DIN),
      .dout(A_DOUT)
  );

endmodule

`default_nettype wire
