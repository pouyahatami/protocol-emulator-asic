/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Receives transmit frames from the host as strobed dibits and writes them to the TX FIFO as bytes
module eth_tx_bus (
    input  logic       clk,
    input  logic       rst_n,

    // Host bus pins, asynchronous to clk
    input  logic [1:0] tx_data,
    input  logic       tx_strobe,
    input  logic       tx_last,

    // TX FIFO write side: {last, byte}
    output logic       fifo_write,
    output logic [8:0] fifo_write_data
);

  logic [1:0] data_sync;
  logic       strobe_sync;
  logic       last_sync;
  logic       strobe_prev_q;
  logic [1:0] arm_count_q;
  logic       strobe_edge_q;
  logic [1:0] dibit_index_q;
  logic [5:0] partial_byte_q;
  logic [7:0] assembled_byte;
  logic       byte_done;

  // Each pin has its own synchronizer with the same delay, so a dibit set up before its strobe
  // edge is already through when the edge arrives
  sync_2ff i_data0_sync  (.*, .async_i(tx_data[0]), .sync_o(data_sync[0]));
  sync_2ff i_data1_sync  (.*, .async_i(tx_data[1]), .sync_o(data_sync[1]));
  sync_2ff i_strobe_sync (.*, .async_i(tx_strobe), .sync_o(strobe_sync));
  sync_2ff i_last_sync   (.*, .async_i(tx_last), .sync_o(last_sync));

  // A dibit lands at bit 2 * dibit_index_q, so the first dibit is the least significant
  always_comb begin
    case (dibit_index_q)
      2'd0: assembled_byte = {6'b0, data_sync};
      2'd1: assembled_byte = {4'b0, data_sync, partial_byte_q[1:0]};
      2'd2: assembled_byte = {2'b0, data_sync, partial_byte_q[3:0]};
      default: assembled_byte = {data_sync, partial_byte_q};
    endcase
  end

  assign byte_done       = strobe_edge_q && ((dibit_index_q == 2'd3) || last_sync);
  assign fifo_write      = byte_done;
  assign fifo_write_data = {last_sync, assembled_byte};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      strobe_prev_q  <= 1'b0;
      arm_count_q    <= '0;
      strobe_edge_q  <= 1'b0;
      dibit_index_q  <= '0;
      partial_byte_q <= '0;
    end else begin
      strobe_prev_q <= strobe_sync;
      // The synchronizers reset low, so edges are ignored until they show the real pin level
      if (arm_count_q != 2'd3) arm_count_q <= arm_count_q + 1'b1;
      // The data is sampled one cycle after the strobe edge is seen
      strobe_edge_q <= (arm_count_q == 2'd3) && (strobe_sync != strobe_prev_q);
      if (strobe_edge_q) begin
        if (byte_done) begin
          dibit_index_q  <= '0;
          partial_byte_q <= '0;
        end else begin
          dibit_index_q  <= dibit_index_q + 1'b1;
          partial_byte_q <= assembled_byte[5:0];
        end
      end
    end
  end

endmodule

`default_nettype wire
