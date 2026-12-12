/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T Ethernet subsystem with link integrity, auto-negotiation, and a dibit host bus
module eth_10baset #(
    parameter int CYCLES_PER_US        = 60,
    parameter int BREAK_LINK_MS        = 1300,
    parameter int AUTONEG_WAIT_MS      = 750,
    parameter int LINK_FAIL_INHIBIT_MS = 875
) (
    input  logic       clk,
    input  logic       rst_n,

    // Line: receive comparator output and the two transmit pins
    input  logic       rd,
    output logic       td_p,
    output logic       td_n,

    // Host bus, transmit direction (host to chip)
    input  logic [1:0] tx_data,
    input  logic       tx_strobe,
    input  logic       tx_last,
    output logic       tx_ready,

    // Host bus, receive direction (chip to host)
    output logic [1:0] rx_data,
    output logic       rx_strobe,
    output logic       rx_last,

    // Status
    output logic       link_up,
    output logic       full_duplex,
    output logic       tx_error
);

  localparam int FIFO_DEPTH = 8;

  logic       tick_us;
  logic       tick_ms;

  logic       tx_fifo_write;
  logic [8:0] tx_fifo_write_data;
  logic       tx_fifo_read;
  logic [8:0] tx_fifo_read_data;
  logic       tx_fifo_empty;
  logic       tx_fifo_full_unused;
  logic [3:0] tx_fifo_level;
  logic [3:0] frames_queued_q;
  logic       frame_available;

  logic       rx_fifo_write;
  logic [8:0] rx_fifo_write_data;
  logic       rx_fifo_read;
  logic [8:0] rx_fifo_read_data;
  logic       rx_fifo_empty;
  logic       rx_fifo_full_unused;
  logic [3:0] rx_fifo_level;

  logic       bit_valid;
  logic       bit_value;
  logic       carrier;
  logic       link_pulse;
  logic       frame_start;
  logic       tx_frame_end;

  logic       nlp_request;
  logic       flp_request;
  logic       link_restart;
  logic       nlp_enable;
  logic       link_pass;

  eth_timebase #(.CYCLES_PER_US(CYCLES_PER_US)) i_timebase (.*);

  // Transmit path: host bus, FIFO, transmitter
  eth_tx_bus i_tx_bus (
      .*,
      .fifo_write     (tx_fifo_write),
      .fifo_write_data(tx_fifo_write_data)
  );

  byte_fifo #(.WIDTH(9), .DEPTH(FIFO_DEPTH)) i_tx_fifo (
      .clk,
      .rst_n,
      .write_en  (tx_fifo_write),
      .write_data(tx_fifo_write_data),
      .read_en   (tx_fifo_read),
      .read_data (tx_fifo_read_data),
      .empty     (tx_fifo_empty),
      .full      (tx_fifo_full_unused),
      .level     (tx_fifo_level)
  );

  // The host may send two more bytes while tx_ready is seen low through its synchronizer
  assign tx_ready = (tx_fifo_level <= 4'(FIFO_DEPTH - 2));

  // A frame starts once 4 bytes are queued, or once a whole frame is queued
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      frames_queued_q <= '0;
    end else begin
      case ({tx_fifo_write && tx_fifo_write_data[8], tx_fifo_read && tx_fifo_read_data[8]})
        2'b10:   frames_queued_q <= frames_queued_q + 1'b1;
        2'b01:   frames_queued_q <= frames_queued_q - 1'b1;
        default: frames_queued_q <= frames_queued_q;
      endcase
    end
  end
  assign frame_available = (tx_fifo_level >= 4'd4) || (frames_queued_q != '0);

  eth_tx i_tx (
      .clk,
      .rst_n,
      .link_up,
      .full_duplex,
      .carrier,
      .fifo_empty     (tx_fifo_empty),
      .fifo_read_data (tx_fifo_read_data),
      .frame_available,
      .fifo_read      (tx_fifo_read),
      .pulse_request  (nlp_request || flp_request),
      .td_p,
      .td_n,
      .frame_end      (tx_frame_end),
      .tx_error
  );

  // Receive path: clock recovery, decoder, FIFO, host bus
  eth_rx_cdr i_rx_cdr (.*);

  eth_rx #(.FIFO_DEPTH(FIFO_DEPTH)) i_rx (
      .*,
      .fifo_level     (rx_fifo_level),
      .fifo_write     (rx_fifo_write),
      .fifo_write_data(rx_fifo_write_data)
  );

  byte_fifo #(.WIDTH(9), .DEPTH(FIFO_DEPTH)) i_rx_fifo (
      .clk,
      .rst_n,
      .write_en  (rx_fifo_write),
      .write_data(rx_fifo_write_data),
      .read_en   (rx_fifo_read),
      .read_data (rx_fifo_read_data),
      .empty     (rx_fifo_empty),
      .full      (rx_fifo_full_unused),
      .level     (rx_fifo_level)
  );

  eth_rx_bus i_rx_bus (
      .*,
      .fifo_empty    (rx_fifo_empty),
      .fifo_read_data(rx_fifo_read_data),
      .fifo_read     (rx_fifo_read)
  );

  // Link integrity and auto-negotiation
  eth_link i_link (
      .clk,
      .rst_n,
      .tick_ms,
      .link_pulse,
      .frame_seen   (frame_start),
      .restart      (link_restart),
      .nlp_enable,
      .tx_frame_end,
      .pulse_request(nlp_request),
      .link_pass
  );

  eth_autoneg #(
      .CYCLES_PER_US       (CYCLES_PER_US),
      .BREAK_LINK_MS       (BREAK_LINK_MS),
      .AUTONEG_WAIT_MS     (AUTONEG_WAIT_MS),
      .LINK_FAIL_INHIBIT_MS(LINK_FAIL_INHIBIT_MS)
  ) i_autoneg (
      .clk,
      .rst_n,
      .tick_us,
      .tick_ms,
      .link_pulse,
      .link_pass,
      .pulse_request(flp_request),
      .link_restart,
      .nlp_enable,
      .link_up,
      .full_duplex
  );

endmodule

`default_nettype wire
