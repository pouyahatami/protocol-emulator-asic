/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T frame decoder: SFD search, bytes into the RX FIFO, and an FCS and size status entry
module eth_rx #(
    parameter int FIFO_DEPTH = 8,
    parameter int MIN_BYTES  = 64,
    parameter int MAX_BYTES  = 1518
) (
    input  logic                        clk,
    input  logic                        rst_n,

    // Decoded bits from eth_rx_cdr
    input  logic                        bit_valid,
    input  logic                        bit_value,
    input  logic                        carrier,

    // RX FIFO write side: {is_status, byte}
    input  logic [$clog2(FIFO_DEPTH):0] fifo_level,
    output logic                        fifo_write,
    output logic [8:0]                  fifo_write_data,

    // One-cycle pulse when an SFD is found
    output logic                        frame_start
);

  localparam int ALTERNATING_MIN = 6;

  logic        in_frame_q;
  logic        carrier_previous_q;
  logic        last_bit_q;
  logic [2:0]  run_length_q;
  logic [7:0]  shift_q;
  logic [2:0]  bit_count_q;
  logic [10:0] byte_count_q;
  logic        overflow_q;

  logic        sfd_found;
  logic        byte_done;
  logic [7:0]  assembled_byte;
  logic        data_room;
  logic        write_data_byte;
  logic        frame_end;
  logic        size_ok;
  logic        crc_ok;
  logic [31:0] crc_value_unused;

  crc_unit #(.MAX_CRC_WIDTH(32)) i_crc (
      .clk,
      .rst_n,
      .crc_width         (6'd32),
      .generator_poly    (32'h04C11DB7),
      .crc_init_value    (32'hFFFFFFFF),
      .expected_remainder(32'hC704DD7B),
      .crc_start         (sfd_found),
      .bit_valid         (bit_valid && in_frame_q),
      .bit_in            (bit_value),
      .crc_ok,
      .crc_value         (crc_value_unused)
  );

  // The preamble alternates, and the SFD ends it with two 1s in a row
  assign sfd_found = !in_frame_q && bit_valid && bit_value && last_bit_q &&
                     (run_length_q >= 3'(ALTERNATING_MIN));

  // Bytes arrive least significant bit first. One FIFO entry is kept free for the status entry
  assign assembled_byte  = {bit_value, shift_q[7:1]};
  assign byte_done       = in_frame_q && bit_valid && (bit_count_q == 3'd7);
  assign data_room       = (fifo_level < ($clog2(FIFO_DEPTH) + 1)'(FIFO_DEPTH - 1));
  assign write_data_byte = byte_done && data_room && (byte_count_q < 11'(MAX_BYTES));
  assign frame_end       = in_frame_q && carrier_previous_q && !carrier;

  assign size_ok = (byte_count_q >= 11'(MIN_BYTES)) && (byte_count_q <= 11'(MAX_BYTES)) &&
                   (bit_count_q == 3'd0) && !overflow_q;

  assign fifo_write      = write_data_byte || frame_end;
  assign fifo_write_data = frame_end ? {1'b1, 6'b0, size_ok, crc_ok} : {1'b0, assembled_byte};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      in_frame_q         <= 1'b0;
      carrier_previous_q <= 1'b0;
      last_bit_q         <= 1'b0;
      run_length_q       <= '0;
      shift_q            <= '0;
      bit_count_q        <= '0;
      byte_count_q       <= '0;
      overflow_q         <= 1'b0;
      frame_start        <= 1'b0;
    end else begin
      carrier_previous_q <= carrier;
      frame_start        <= sfd_found;

      if (!carrier) begin
        in_frame_q   <= 1'b0;
        run_length_q <= '0;
      end else if (sfd_found) begin
        in_frame_q   <= 1'b1;
        bit_count_q  <= '0;
        byte_count_q <= '0;
        overflow_q   <= 1'b0;
      end else if (bit_valid && !in_frame_q) begin
        // Length of the alternating run that ends with this bit
        last_bit_q <= bit_value;
        if ((run_length_q != '0) && (bit_value != last_bit_q)) begin
          if (run_length_q != 3'd7) run_length_q <= run_length_q + 1'b1;
        end else begin
          run_length_q <= 3'd1;
        end
      end else if (bit_valid) begin
        shift_q     <= assembled_byte;
        bit_count_q <= bit_count_q + 1'b1;
        if (byte_done) begin
          if (byte_count_q != 11'h7FF) byte_count_q <= byte_count_q + 1'b1;
          if (!data_room && (byte_count_q < 11'(MAX_BYTES))) overflow_q <= 1'b1;
        end
      end
    end
  end

endmodule

`default_nettype wire
