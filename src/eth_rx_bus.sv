/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Sends received frames from the RX FIFO to the host as strobed dibits
module eth_rx_bus #(
    parameter int DIBIT_CYCLES = 12
) (
    input  logic       clk,
    input  logic       rst_n,

    // RX FIFO read side: {is_status, byte}
    input  logic       fifo_empty,
    input  logic [8:0] fifo_read_data,
    output logic       fifo_read,

    // Host bus pins
    output logic [1:0] rx_data,
    output logic       rx_strobe,
    output logic       rx_last
);

  localparam int COUNT_BITS = $clog2(DIBIT_CYCLES);

  logic                  busy_q;
  logic [8:0]            entry_q;
  logic [1:0]            dibit_index_q;
  logic [COUNT_BITS-1:0] cycle_count_q;
  logic                  last_cycle;
  logic                  entry_done;
  logic                  load_entry;
  logic [1:0]            current_dibit;

  // A status entry is one dibit; a data entry is four, least significant first
  assign last_cycle    = (cycle_count_q == COUNT_BITS'(DIBIT_CYCLES - 1));
  assign entry_done    = busy_q && last_cycle && (entry_q[8] || (dibit_index_q == 2'd3));
  assign load_entry    = !fifo_empty && (!busy_q || entry_done);
  assign fifo_read     = load_entry;
  assign current_dibit = entry_q[2*dibit_index_q +: 2];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      busy_q        <= 1'b0;
      entry_q       <= '0;
      dibit_index_q <= '0;
      cycle_count_q <= '0;
      rx_data       <= '0;
      rx_strobe     <= 1'b0;
      rx_last       <= 1'b0;
    end else begin
      if (load_entry) begin
        busy_q        <= 1'b1;
        entry_q       <= fifo_read_data;
        dibit_index_q <= '0;
        cycle_count_q <= '0;
      end else if (entry_done) begin
        busy_q <= 1'b0;
      end else if (busy_q) begin
        if (last_cycle) begin
          cycle_count_q <= '0;
          dibit_index_q <= dibit_index_q + 1'b1;
        end else begin
          cycle_count_q <= cycle_count_q + 1'b1;
        end
      end

      // Data changes at count 0 and the strobe toggles one cycle later, so the host sees stable
      // data at every strobe edge
      if (busy_q && (cycle_count_q == '0)) begin
        rx_data <= current_dibit;
        rx_last <= entry_q[8];
      end
      if (busy_q && (cycle_count_q == COUNT_BITS'(1))) begin
        rx_strobe <= ~rx_strobe;
      end
    end
  end

endmodule

`default_nettype wire
