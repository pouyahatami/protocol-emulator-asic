/*
 * Copyright (c) 2026 Bruce Liu
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Synchronous FIFO built as a shift queue. The oldest entry is always in slot 0, and a pop
// moves every entry down one slot. A push that does not fit is dropped and sets overflow,
// which stays set until reset
module fifo #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 4
) (
    input  logic                  clk,
    input  logic                  rst_n,

    input  logic                  push,
    input  logic [DATA_WIDTH-1:0] push_data,
    output logic                  full,

    input  logic                  pop,
    // Oldest entry. 0 while the FIFO is empty
    output logic [DATA_WIDTH-1:0] pop_data,
    output logic                  empty,

    // Sticky. Set when a push is dropped because the FIFO is full. Clears only on reset
    output logic                  overflow
);

  localparam int CountWidth = $clog2(DEPTH + 1);
  localparam logic [CountWidth-1:0] CountFull = CountWidth'(DEPTH);
  localparam logic [CountWidth-1:0] TopSlot   = CountWidth'(DEPTH - 1);

  logic [DATA_WIDTH-1:0] slot [DEPTH];
  logic [CountWidth-1:0] count;

  logic                  pop_ok;
  logic                  push_ok;
  logic                  push_dropped;
  logic [CountWidth-1:0] write_index;

  assign empty = (count == '0);
  assign full  = (count == CountFull);

  assign pop_ok       = pop && !empty;
  // A full FIFO still takes a push when a pop frees a slot on the same clock
  assign push_ok      = push && (!full || pop_ok);
  assign push_dropped = push && !push_ok;
  // A pop moves every entry down one slot, so a push on the same clock lands one slot lower
  assign write_index  = pop_ok ? (count - 1'b1) : count;

  assign pop_data = empty ? '0 : slot[0];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      count    <= '0;
      overflow <= 1'b0;
      for (int i = 0; i < DEPTH; i++) begin
        slot[i] <= '0;
      end
    end else begin
      count <= count + CountWidth'(push_ok) - CountWidth'(pop_ok);

      if (push_dropped) begin
        overflow <= 1'b1;
      end

      for (int i = 0; i < DEPTH - 1; i++) begin
        if (push_ok && (write_index == CountWidth'(i))) begin
          slot[i] <= push_data;
        end else if (pop_ok) begin
          slot[i] <= slot[i + 1];
        end
      end

      // The top slot has no slot above it, so a pop leaves it unchanged
      if (push_ok && (write_index == TopSlot)) begin
        slot[DEPTH - 1] <= push_data;
      end
    end
  end

endmodule

`default_nettype wire
