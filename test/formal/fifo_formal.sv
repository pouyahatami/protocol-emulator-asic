/*
 * Copyright (c) 2026 Bruce Liu
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Formal wrapper for fifo at its default 8-bit, 4-deep size. Every input is left free. The
// outputs are compared with a reference queue built as a ring buffer, which stores the same
// entries as the shift queue in a different layout. The properties are listed in
// fifo_properties.md
module fifo_formal (
    input logic       clk,
    input logic       rst_n,
    input logic       push,
    input logic [7:0] push_data,
    input logic       pop
);

  localparam int DATA_WIDTH = 8;
  localparam int DEPTH      = 4;
  localparam int CountWidth = $clog2(DEPTH + 1);
  localparam int IndexWidth = $clog2(DEPTH);

  logic                  full;
  logic [DATA_WIDTH-1:0] pop_data;
  logic                  empty;
  logic                  overflow;

  fifo #(
      .DATA_WIDTH(DATA_WIDTH),
      .DEPTH     (DEPTH)
  ) dut (
      .clk      (clk),
      .rst_n    (rst_n),
      .push     (push),
      .push_data(push_data),
      .full     (full),
      .pop      (pop),
      .pop_data (pop_data),
      .empty    (empty),
      .overflow (overflow)
  );

  // Reference queue. f_head points at the oldest entry, and the entries run from f_head for
  // f_count slots, wrapping at DEPTH
  logic [DATA_WIDTH-1:0] f_queue [DEPTH];
  logic [IndexWidth-1:0] f_head;
  logic [CountWidth-1:0] f_count;
  logic                  f_overflow;

  logic                  f_pop_ok;
  logic                  f_push_ok;
  int                    f_tail;
  logic [DATA_WIDTH-1:0] f_oldest;

  assign f_pop_ok  = pop && (f_count != '0);
  assign f_push_ok = push && ((f_count != CountWidth'(DEPTH)) || f_pop_ok);
  assign f_tail    = (int'(f_head) + int'(f_count)) % DEPTH;
  // Assertions cannot index an array in this flow, so array reads go through a net first
  assign f_oldest  = f_queue[f_head];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      f_head     <= '0;
      f_count    <= '0;
      f_overflow <= 1'b0;
    end else begin
      f_count <= f_count + CountWidth'(f_push_ok) - CountWidth'(f_pop_ok);
      if (f_pop_ok) begin
        f_head <= IndexWidth'((int'(f_head) + 1) % DEPTH);
      end
      // When full, f_tail equals f_head, so a push with a pop reuses the slot being popped
      if (f_push_ok) begin
        f_queue[f_tail] <= push_data;
      end
      if (push && !f_push_ok) begin
        f_overflow <= 1'b1;
      end
    end
  end

  logic f_past_valid = 1'b0;

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
  end

  // A1: start in reset, so the FIFO and the reference begin from their reset values
  a1_reset_at_power_up: assume property (@(posedge clk) f_past_valid || !rst_n);

  // The open-source flow has no implication operator, so each "if A then B" is written !A || B

  p1_empty: assert property (@(posedge clk) disable iff (!f_past_valid)
      empty == (f_count == '0));
  p2_full: assert property (@(posedge clk) disable iff (!f_past_valid)
      full == (f_count == CountWidth'(DEPTH)));
  p3_overflow: assert property (@(posedge clk) disable iff (!f_past_valid)
      overflow == f_overflow);
  p4_pop_data_oldest: assert property (@(posedge clk) disable iff (!f_past_valid)
      empty || (pop_data == f_oldest));
  p5_pop_data_zero_when_empty: assert property (@(posedge clk) disable iff (!f_past_valid)
      !empty || (pop_data == '0));
  p6_overflow_sticky: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && overflow) || overflow);
  p7_reset_clears: assert property (@(posedge clk) disable iff (!f_past_valid)
      $past(rst_n) || (empty && !full && !overflow));

  // Induction helpers. They tie the internal slots to the reference, so the solver cannot
  // start the induction step from a state where an entry not yet popped already differs
  h1_count: assert property (@(posedge clk) disable iff (!f_past_valid)
      dut.count == f_count);
  // The count register is wider than DEPTH needs, so values above DEPTH must be ruled out
  h3_count_in_range: assert property (@(posedge clk) disable iff (!f_past_valid)
      f_count <= CountWidth'(DEPTH));
  for (genvar i = 0; i < DEPTH; i++) begin : g_slot
    logic [DATA_WIDTH-1:0] f_dut_entry;
    logic [DATA_WIDTH-1:0] f_ref_entry;

    assign f_dut_entry = dut.slot[i];
    assign f_ref_entry = f_queue[(int'(f_head) + i) % DEPTH];

    h2_slot: assert property (@(posedge clk) disable iff (!f_past_valid)
        (CountWidth'(i) >= f_count) || (f_dut_entry == f_ref_entry));
  end

  // Cover statements: the solver must find a trace that reaches each one. A cover that cannot
  // be reached means the assumptions are too strict
  c1_full: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && full);
  c2_overflow: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && overflow);
  c3_push_pop_while_full: cover property (@(posedge clk) disable iff (!f_past_valid)
      $past(rst_n && full && push && pop) && full && !overflow);
  c4_push_pop_while_empty: cover property (@(posedge clk) disable iff (!f_past_valid)
      $past(rst_n && empty && push && pop) && !empty);
  c5_full_after_wrap: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && full && (f_head != '0));

endmodule

`default_nettype wire
