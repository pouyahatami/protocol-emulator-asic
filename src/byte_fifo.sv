/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// First-word fall-through FIFO built from flip-flops
module byte_fifo #(
    parameter int WIDTH = 9,
    parameter int DEPTH = 8
) (
    input  logic                       clk,
    input  logic                       rst_n,

    // Write side. A write while full is dropped
    input  logic                       write_en,
    input  logic [WIDTH-1:0]           write_data,

    // Read side. read_data is the oldest entry; a read while empty is ignored
    input  logic                       read_en,
    output logic [WIDTH-1:0]           read_data,

    output logic                       empty,
    output logic                       full,
    output logic [$clog2(DEPTH):0]     level
);

  localparam int ADDR_BITS = $clog2(DEPTH);

  logic [WIDTH-1:0]   memory_q [DEPTH];
  logic [ADDR_BITS:0] write_ptr_q;
  logic [ADDR_BITS:0] read_ptr_q;
  logic               do_write;
  logic               do_read;

  assign level     = write_ptr_q - read_ptr_q;
  assign empty     = (level == '0);
  assign full      = (level == (ADDR_BITS + 1)'(DEPTH));
  assign do_write  = write_en && !full;
  assign do_read   = read_en && !empty;
  assign read_data = memory_q[read_ptr_q[ADDR_BITS-1:0]];

  // The storage has no reset: an entry is only read after it has been written
  always_ff @(posedge clk) begin
    if (do_write) begin
      memory_q[write_ptr_q[ADDR_BITS-1:0]] <= write_data;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      write_ptr_q <= '0;
      read_ptr_q  <= '0;
    end else begin
      if (do_write) write_ptr_q <= write_ptr_q + 1'b1;
      if (do_read)  read_ptr_q  <= read_ptr_q + 1'b1;
    end
  end

endmodule

`default_nettype wire
