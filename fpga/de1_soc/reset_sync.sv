/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Turns an asynchronous reset request into a long reset that is released on clk
module reset_sync #(
    // Longer than the bounce of a push button, about 1 ms at 60 MHz
    parameter int HOLD_CYCLES = 65536
) (
    input  logic clk,
    input  logic async_rst_n,
    output logic rst_n
);

  localparam int CountWidth = $clog2(HOLD_CYCLES);

  // The initial values are the power-up values of the flops, so the design starts in reset
  logic                  stage1_q     = 1'b0;
  logic                  stage2_q     = 1'b0;
  logic                  released_q   = 1'b0;
  logic [CountWidth-1:0] hold_count_q = '0;

  assign rst_n = released_q;

  // The request clears every flop without a clock, because the PLL may not be running
  always_ff @(posedge clk or negedge async_rst_n) begin
    if (!async_rst_n) begin
      stage1_q <= 1'b0;
      stage2_q <= 1'b0;
    end else begin
      stage1_q <= 1'b1;
      stage2_q <= stage1_q;
    end
  end

  always_ff @(posedge clk or negedge stage2_q) begin
    if (!stage2_q) begin
      hold_count_q <= '0;
      released_q   <= 1'b0;
    end else if (hold_count_q == CountWidth'(HOLD_CYCLES - 1)) begin
      released_q   <= 1'b1;
    end else begin
      hold_count_q <= hold_count_q + 1'b1;
    end
  end

endmodule

`default_nettype wire
