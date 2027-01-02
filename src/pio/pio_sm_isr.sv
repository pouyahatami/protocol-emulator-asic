/*
 * Copyright (c) 2026 Bruce Liu
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Input shift register for one state machine. Written only on commit: IN shifts in_bits bits of
// in_data in, and PUSH clears the register and the shift count after the wrapper sends isr to
// the RX FIFO. See docs/spec/control-fsm.md
module pio_sm_isr (
    input  logic       clk,
    input  logic       rst_n,

    input  logic       commit,
    input  logic       is_in,
    input  logic       is_push,
    // 1 to 8. The wrapper never commits 0 or values above 8, which are unsupported in v0
    input  logic [4:0] in_bits,
    // Must not change while the SM is enabled
    input  logic       in_shift_right,
    // Right-aligned. Bits at and above in_bits are ignored
    input  logic [7:0] in_data,

    output logic [7:0] isr,
    output logic [3:0] isr_count
);

  logic       do_in;
  logic       do_push;
  logic [3:0] shift_count;
  logic [7:0] new_bits;
  logic [4:0] count_sum;

  assign do_in   = commit && is_in;
  assign do_push = commit && is_push;

  assign shift_count = (in_bits > 5'd8) ? 4'd8 : in_bits[3:0];
  assign new_bits    = in_data & ~(8'hFF << shift_count);
  assign count_sum   = {1'b0, isr_count} + {1'b0, shift_count};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      isr       <= 8'd0;
      isr_count <= 4'd0;
    end else if (do_push) begin
      isr       <= 8'd0;
      isr_count <= 4'd0;
    end else if (do_in) begin
      // A right shift brings the new bits in at the top, and a left shift at the bottom
      isr       <= in_shift_right ? ((isr >> shift_count) | (new_bits << (4'd8 - shift_count)))
                                  : ((isr << shift_count) | new_bits);
      isr_count <= (count_sum > 5'd8) ? 4'd8 : count_sum[3:0];
    end
  end

endmodule

`default_nettype wire
