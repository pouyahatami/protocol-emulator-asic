/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

module crc_unit #(
    parameter int MAX_CRC_WIDTH = 16,
    parameter int WIDTH_BITS    = $clog2(MAX_CRC_WIDTH + 1)
) (
    input  logic                     clk,
    input  logic                     rst_n,

    // CRC Configuration: width, divisor, start value, and expected remainder
    input  logic [WIDTH_BITS-1:0]    crc_width,
    input  logic [MAX_CRC_WIDTH-1:0] generator_poly,
    input  logic [MAX_CRC_WIDTH-1:0] crc_init_value,
    input  logic [MAX_CRC_WIDTH-1:0] expected_remainder,
    input  logic                     crc_start,

    // Low for SYNC, PID, stuffed bits, and EOP, which must not enter the CRC
    input  logic                     bit_valid,
  
    input  logic                     bit_in,

    // Result
    output logic                     crc_ok,
    output logic [MAX_CRC_WIDTH-1:0] crc_value
);

  logic [MAX_CRC_WIDTH-1:0] width_mask;
  logic                     xor_generator_poly;
  // CRC register
  logic [MAX_CRC_WIDTH-1:0] crc_d;
  logic [MAX_CRC_WIDTH-1:0] crc_q;

  // Zeroes the bits above crc_width
  assign width_mask = {MAX_CRC_WIDTH{1'b1}} >> (MAX_CRC_WIDTH - crc_width);

  assign xor_generator_poly = bit_in ^ crc_q[crc_width - 1'b1];
  assign crc_d = ((crc_q << 1) ^ (xor_generator_poly ? generator_poly : '0)) & width_mask;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      crc_q <= '0;
    end else if (crc_start) begin
      crc_q <= crc_init_value & width_mask;
    end else if (bit_valid) begin
      crc_q <= crc_d;
    end
  end

  assign crc_ok    = ((crc_q ^ expected_remainder) & width_mask) == '0;
  assign crc_value = crc_q;

endmodule

`default_nettype wire
