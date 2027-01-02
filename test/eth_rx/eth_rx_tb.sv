/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_rx. The testbench plays eth_rx_cdr, giving one bit every 6
// cycles with carrier, and records every FIFO write. fifo_level is set by the testbench, so the
// FIFO can be held nearly full. Frames carry an FCS from an independent byte-wise CRC-32
module eth_rx_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int      FIFO_DEPTH    = 8;

  logic       clk;
  logic       rst_n;
  logic       bit_valid;
  logic       bit_value;
  logic       carrier;
  logic [3:0] fifo_level;
  logic       fifo_write;
  logic [8:0] fifo_write_data;
  logic       frame_start;

  int         errors = 0;
  int         frame_start_count = 0;
  logic [8:0] written_entries[$];

  eth_rx #(.FIFO_DEPTH(FIFO_DEPTH)) dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  always @(posedge clk) begin
    if (fifo_write) written_entries.push_back(fifo_write_data);
    if (frame_start) frame_start_count++;
  end

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: %0d, expected %0d", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: %0d", test_name, actual);
    end
  endtask

  // Byte-wise reflected CRC-32. The FCS goes on the wire as this value, bit 0 first
  function automatic logic [31:0] reference_crc32(input logic [7:0] frame_bytes[$]);
    logic [31:0] crc = 32'hFFFFFFFF;
    foreach (frame_bytes[byte_index]) begin
      crc ^= {24'h0, frame_bytes[byte_index]};
      for (int bit_index = 0; bit_index < 8; bit_index++) begin
        crc = crc[0] ? ((crc >> 1) ^ 32'hEDB88320) : (crc >> 1);
      end
    end
    return ~crc;
  endfunction

  // Builds data bytes followed by their four FCS bytes
  task automatic build_frame(input int data_bytes, output logic [7:0] frame_bytes[$]);
    logic [31:0] fcs;
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < data_bytes; byte_index++) begin
      frame_bytes.push_back(8'($urandom_range(255, 0)));
    end
    fcs = reference_crc32(frame_bytes);
    for (int byte_index = 0; byte_index < 4; byte_index++) begin
      frame_bytes.push_back(fcs[8*byte_index +: 8]);
    end
  endtask

  task automatic send_bit(input logic value);
    @(negedge clk);
    bit_valid = 1'b1;
    bit_value = value;
    @(negedge clk);
    bit_valid = 1'b0;
    repeat (4) @(negedge clk);
  endtask

  // Sends preamble_bits of 1010..., the SFD ending 11, the frame bytes LSB first, then
  // extra_bits zeros, then drops carrier after 14 cycles
  task automatic send_frame(input logic [7:0] frame_bytes[$], input int preamble_bits,
                            input int extra_bits, input int flip_bit);
    @(negedge clk);
    carrier = 1'b1;
    for (int bit_index = 0; bit_index < preamble_bits; bit_index++) send_bit(~bit_index[0]);
    send_bit(1'b1);
    send_bit(1'b1);
    foreach (frame_bytes[byte_index]) begin
      for (int bit_index = 0; bit_index < 8; bit_index++) begin
        send_bit(frame_bytes[byte_index][bit_index] ^ (8 * byte_index + bit_index == flip_bit));
      end
    end
    for (int bit_index = 0; bit_index < extra_bits; bit_index++) send_bit(1'b0);
    repeat (14) @(negedge clk);
    carrier = 1'b0;
    repeat (4) @(negedge clk);
  endtask

  // Checks the recorded writes: the data bytes that are expected to be written, then the status
  task automatic check_frame(input string frame_name, input logic [7:0] expected_bytes[$],
                             input int expected_written, input logic [1:0] expected_status);
    int mismatches = 0;
    check_value({frame_name, ": FIFO writes"}, written_entries.size(), expected_written + 1);
    if (written_entries.size() != expected_written + 1) begin
      written_entries.delete();
      return;
    end
    for (int byte_index = 0; byte_index < expected_written; byte_index++) begin
      if (written_entries[byte_index] !== {1'b0, expected_bytes[byte_index]}) mismatches++;
    end
    check_value({frame_name, ": data bytes that differ"}, mismatches, 0);
    check_value({frame_name, ": status entry marker"}, written_entries[expected_written][8], 1);
    check_value({frame_name, ": status size_ok"}, written_entries[expected_written][1],
                expected_status[1]);
    check_value({frame_name, ": status crc_ok"}, written_entries[expected_written][0],
                expected_status[0]);
    written_entries.delete();
  endtask

  initial begin
    logic [7:0] frame_bytes[$];
    rst_n      = 1'b0;
    bit_valid  = 1'b0;
    bit_value  = 1'b0;
    carrier    = 1'b0;
    fifo_level = '0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;

    // Test 1, receive: a 64-octet frame with a correct FCS is written in full, then status 11
    $display("Test 1: receive, 64-octet frame with a correct FCS");
    build_frame(60, frame_bytes);
    send_frame(frame_bytes, 56, 0, -1);
    check_frame("64-octet frame", frame_bytes, 64, 2'b11);
    check_value("frame_start pulses", frame_start_count, 1);

    // Test 2, receive: one flipped data bit gives a bad FCS, status 10
    $display("Test 2: receive, bad CRC");
    build_frame(100, frame_bytes);
    send_frame(frame_bytes, 56, 0, 77);
    frame_bytes[9] ^= 8'h20;
    check_frame("bad CRC frame", frame_bytes, 104, 2'b10);

    // Test 3, receive: a 63-octet frame with a correct FCS is too short, status 01
    $display("Test 3: receive, short frame");
    build_frame(59, frame_bytes);
    send_frame(frame_bytes, 56, 0, -1);
    check_frame("63-octet frame", frame_bytes, 63, 2'b01);

    // Test 4, receive: a 1518-octet frame is the longest valid size, status 11
    $display("Test 4: receive, 1518-octet frame");
    build_frame(1514, frame_bytes);
    send_frame(frame_bytes, 56, 0, -1);
    check_frame("1518-octet frame", frame_bytes, 1518, 2'b11);

    // Test 5, receive: a 1519-octet frame is too long; writing stops at 1518 octets
    $display("Test 5: receive, frame longer than 1518 octets");
    build_frame(1515, frame_bytes);
    send_frame(frame_bytes, 56, 0, -1);
    check_frame("1519-octet frame", frame_bytes, 1518, 2'b01);

    // Test 6, receive: 3 bits after the FCS leave a partial octet, so the size is not valid
    $display("Test 6: receive, partial octet at the end");
    build_frame(60, frame_bytes);
    send_frame(frame_bytes, 56, 3, -1);
    check_frame("partial frame", frame_bytes, 64, 2'b00);

    // Test 7, receive: with only 6 preamble bits, as when the clock recovery loses the first
    // ones, the SFD is still found
    $display("Test 7: receive, shortened preamble");
    build_frame(60, frame_bytes);
    send_frame(frame_bytes, 6, 0, -1);
    check_frame("short preamble frame", frame_bytes, 64, 2'b11);

    // Test 8, receive: a FIFO held at 7 of 8 entries takes no data bytes; the status entry still
    // goes in, and the overflow marks the size bad
    $display("Test 8: receive, FIFO overflow");
    fifo_level = 4'd7;
    build_frame(60, frame_bytes);
    send_frame(frame_bytes, 56, 0, -1);
    fifo_level = 4'd0;
    check_frame("overflow frame", frame_bytes, 0, 2'b01);

    // Test 9, receive: a short burst of carrier with two bits and no SFD writes nothing
    $display("Test 9: receive, carrier with no SFD");
    @(negedge clk);
    carrier = 1'b1;
    send_bit(1'b1);
    send_bit(1'b1);
    repeat (14) @(negedge clk);
    carrier = 1'b0;
    repeat (4) @(negedge clk);
    check_value("FIFO writes", written_entries.size(), 0);

    if (errors == 0) $display("PASS: eth_rx_tb, all checks passed");
    else $display("FAIL: eth_rx_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
