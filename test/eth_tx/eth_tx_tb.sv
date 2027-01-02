/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_tx. A queue plays the TX FIFO. Every cycle's td_p and td_n are
// logged, and a decoder checks the Manchester line against a reference built in the testbench,
// including an independent byte-wise CRC-32. MAX_DATA_BYTES is shortened to keep the too-long
// test short
module eth_tx_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS   = 16.666;
  localparam int      END_HOLD_CYCLES = 18;
  localparam int      GAP_CYCLES      = 576;
  localparam int      MAX_DATA_BYTES  = 100;

  logic       clk;
  logic       rst_n;
  logic       link_up;
  logic       full_duplex;
  logic       carrier;
  logic       fifo_empty;
  logic [8:0] fifo_read_data;
  logic       frame_available;
  logic       fifo_read;
  logic       pulse_request;
  logic       td_p;
  logic       td_n;
  logic       frame_end;
  logic       tx_error;

  int         errors = 0;
  logic [8:0] fifo_queue[$];
  logic       td_p_log[$];
  logic       td_n_log[$];

  eth_tx #(
      .END_HOLD_CYCLES(END_HOLD_CYCLES),
      .GAP_CYCLES     (GAP_CYCLES),
      .MAX_DATA_BYTES (MAX_DATA_BYTES)
  ) dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  always @(posedge clk) begin
    td_p_log.push_back(td_p);
    td_n_log.push_back(td_n);
    if (fifo_read && fifo_queue.size() > 0) void'(fifo_queue.pop_front());
  end

  // The FIFO model presents its head entry after each falling edge. A frame is available with at
  // least 4 entries or a last entry, as eth_10baset computes it
  always @(negedge clk) begin
    fifo_empty      = (fifo_queue.size() == 0);
    fifo_read_data  = fifo_empty ? 9'h000 : fifo_queue[0];
    frame_available = (fifo_queue.size() >= 4);
    foreach (fifo_queue[entry]) if (fifo_queue[entry][8]) frame_available = 1'b1;
  end

  task automatic check_value(input string test_name, input longint actual,
                             input longint expected);
    if (actual !== expected) begin
      $display("  FAIL %s: 0x%0h, expected 0x%0h", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: 0x%0h", test_name, actual);
    end
  endtask

  // Byte-wise reflected CRC-32, independent of the bit-serial crc_unit. The FCS on the wire is
  // this value, bit 0 first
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

  task automatic queue_frame(input logic [7:0] frame_bytes[$], input logic mark_last);
    foreach (frame_bytes[byte_index]) begin
      fifo_queue.push_back({mark_last && (byte_index == frame_bytes.size() - 1),
                            frame_bytes[byte_index]});
    end
  endtask

  function automatic logic [7:0] pattern_byte(input int byte_index);
    return 8'(byte_index * 37 + 5);
  endfunction

  // Finds the next frame in the log at or after from_cycle and decodes it. A frame starts at the
  // first cycle with td_n high. Each bit is 6 cycles whose halves must be complementary; the
  // first window that is not a valid Manchester bit ends the frame
  task automatic decode_frame(input int from_cycle, output int start_cycle,
                              output int end_cycle, output logic decoded_bits[$]);
    int window;
    logic first_half;
    logic second_half;
    logic window_valid;
    decoded_bits.delete();
    start_cycle = from_cycle;
    while (start_cycle < td_n_log.size() && !td_n_log[start_cycle]) start_cycle++;
    window = start_cycle;
    forever begin
      if (window + 6 > td_p_log.size()) break;
      window_valid = 1'b1;
      for (int offset = 0; offset < 6; offset++) begin
        if (td_n_log[window + offset] != ~td_p_log[window + offset]) window_valid = 1'b0;
        if (td_p_log[window + offset] != td_p_log[window + ((offset < 3) ? 0 : 3)])
          window_valid = 1'b0;
      end
      first_half  = td_p_log[window];
      second_half = td_p_log[window + 3];
      if (!window_valid || (first_half == second_half)) break;
      decoded_bits.push_back(second_half);
      window += 6;
    end
    end_cycle = window;
  endtask

  // Checks a decoded frame: preamble and SFD, the data bytes, and the FCS. expect_good_fcs
  // selects whether the FCS must match the reference or must not
  task automatic check_frame(input string frame_name, input logic decoded_bits[$],
                             input logic [7:0] expected_bytes[$], input logic expect_good_fcs);
    logic [63:0] header;
    logic [7:0]  data_byte;
    logic [31:0] fcs;
    int          byte_mismatches = 0;
    check_value({frame_name, ": bit count"}, decoded_bits.size(),
                64 + 8 * expected_bytes.size() + 32);
    if (decoded_bits.size() != 64 + 8 * expected_bytes.size() + 32) return;
    for (int bit_index = 0; bit_index < 64; bit_index++) begin
      header[bit_index] = decoded_bits[bit_index];
    end
    check_value({frame_name, ": preamble and SFD, first bit in bit 0"}, header,
                64'hD555555555555555);
    foreach (expected_bytes[byte_index]) begin
      for (int bit_index = 0; bit_index < 8; bit_index++) begin
        data_byte[bit_index] = decoded_bits[64 + 8 * byte_index + bit_index];
      end
      if (data_byte !== expected_bytes[byte_index]) byte_mismatches++;
    end
    check_value({frame_name, ": data bytes that differ"}, byte_mismatches, 0);
    for (int bit_index = 0; bit_index < 32; bit_index++) begin
      fcs[bit_index] = decoded_bits[64 + 8 * expected_bytes.size() + bit_index];
    end
    check_value({frame_name, ": FCS matches the reference"},
                (fcs == reference_crc32(expected_bytes)), expect_good_fcs);
  endtask

  task automatic reset_dut();
    @(negedge clk);
    rst_n = 1'b0;
    fifo_queue.delete();
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
  endtask

  initial begin
    logic [7:0] frame_bytes[$];
    logic [7:0] padded_bytes[$];
    logic       decoded_bits[$];
    int         start_cycle;
    int         end_cycle;
    int         second_start;
    int         second_end;
    int         hold_cycles;
    int         log_mark;
    rst_n         = 1'b0;
    link_up       = 1'b1;
    full_duplex   = 1'b1;
    carrier       = 1'b0;
    pulse_request = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;

    // Test 1, 10BASE-T transmit: a 64-byte frame has the preamble, SFD, data LSB first, and the
    // reference FCS
    $display("Test 1: 10BASE-T transmit, 64-byte frame");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < 64; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index));
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (6 * (64 + 64 * 8 + 32) + GAP_CYCLES + 50) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_frame("64-byte frame", decoded_bits, frame_bytes, 1'b1);
    check_value("tx_error", tx_error, 0);

    // Test 2, 10BASE-T transmit: start of idle holds td_p high for END_HOLD_CYCLES after the
    // last bit, then both pins are low. Depends on the frame from test 1
    $display("Test 2: 10BASE-T transmit, start of idle after the last bit");
    hold_cycles = 0;
    while (td_p_log[end_cycle + hold_cycles] && !td_n_log[end_cycle + hold_cycles]) hold_cycles++;
    check_value("cycles with td_p high after the last bit", hold_cycles, END_HOLD_CYCLES);
    check_value("td_p and td_n low after the hold",
                {td_p_log[end_cycle + hold_cycles], td_n_log[end_cycle + hold_cycles]}, 0);

    // Test 3, 10BASE-T transmit: a 10-byte frame is padded with zeros to 60 bytes and the FCS
    // covers the padding
    $display("Test 3: 10BASE-T transmit, short frame is padded to 60 bytes");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < 10; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index));
    padded_bytes = frame_bytes;
    while (padded_bytes.size() < 60) padded_bytes.push_back(8'h00);
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (6 * (64 + 60 * 8 + 32) + GAP_CYCLES + 50) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_frame("padded frame", decoded_bits, padded_bytes, 1'b1);

    // Test 4, 10BASE-T transmit: two queued frames are separated by the interpacket gap,
    // measured from the end of the first frame's last bit
    $display("Test 4: 10BASE-T transmit, interpacket gap between back-to-back frames");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < 60; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index + 3));
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    queue_frame(frame_bytes, 1'b1);
    repeat (2 * (6 * (64 + 60 * 8 + 32) + GAP_CYCLES) + 50) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_frame("first back-to-back frame", decoded_bits, frame_bytes, 1'b1);
    decode_frame(end_cycle, second_start, second_end, decoded_bits);
    check_frame("second back-to-back frame", decoded_bits, frame_bytes, 1'b1);
    check_value("gap at least 576 cycles", (second_start - end_cycle) >= GAP_CYCLES, 1);
    check_value("gap at most 576 + 3 cycles", (second_start - end_cycle) <= GAP_CYCLES + 3, 1);

    // Test 5, 10BASE-T transmit: a frame whose FIFO runs empty before its last byte ends with a
    // wrong FCS and sets tx_error
    $display("Test 5: 10BASE-T transmit, FIFO underrun");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < 8; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index));
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b0);
    repeat (6 * (64 + 8 * 8 + 32) + GAP_CYCLES + 50) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_frame("underrun frame", decoded_bits, frame_bytes, 1'b0);
    check_value("tx_error after underrun", tx_error, 1);

    // Test 6, 10BASE-T transmit: a frame longer than MAX_DATA_BYTES is cut there with a wrong
    // FCS and sets tx_error. Bytes after the cut stay in the FIFO and are flushed by a reset
    $display("Test 6: 10BASE-T transmit, frame longer than the maximum");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < MAX_DATA_BYTES + 10; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index));
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (6 * (64 + MAX_DATA_BYTES * 8 + 32) + 100) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    frame_bytes = frame_bytes[0:MAX_DATA_BYTES-1];
    check_frame("too-long frame", decoded_bits, frame_bytes, 1'b0);
    check_value("tx_error after too-long frame", tx_error, 1);
    reset_dut();

    // Test 7, link pulse: a request while idle gives one positive pulse of 6 cycles
    $display("Test 7: link pulse, 100 ns positive pulse while idle");
    repeat (4) @(negedge clk);
    log_mark = td_p_log.size();
    pulse_request = 1'b1;
    @(negedge clk);
    pulse_request = 1'b0;
    repeat (20) @(negedge clk);
    hold_cycles = 0;
    for (int log_index = log_mark; log_index < td_p_log.size(); log_index++) begin
      if (td_p_log[log_index] && !td_n_log[log_index]) hold_cycles++;
    end
    check_value("cycles with td_p high and td_n low", hold_cycles, 6);

    // Test 8, link pulse: a request during a frame waits until the gap has ended
    $display("Test 8: link pulse, deferred until after the gap");
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < 60; byte_index++)
      frame_bytes.push_back(pattern_byte(byte_index));
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (200) @(negedge clk);
    pulse_request = 1'b1;
    @(negedge clk);
    pulse_request = 1'b0;
    repeat (6 * (64 + 60 * 8 + 32) + GAP_CYCLES + 50) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_frame("frame with a pending pulse", decoded_bits, frame_bytes, 1'b1);
    second_start = end_cycle + END_HOLD_CYCLES;
    while (second_start < td_p_log.size() && !td_p_log[second_start]) second_start++;
    check_value("pulse starts after the gap",
                (second_start - end_cycle) >= GAP_CYCLES, 1);

    // Test 9, half duplex: with carrier present no frame starts, and carrier during a frame
    // aborts it with a wrong FCS and tx_error
    $display("Test 9: half duplex, defer to carrier and abort on collision");
    full_duplex = 1'b0;
    carrier     = 1'b1;
    log_mark    = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (500) @(negedge clk);
    hold_cycles = 0;
    for (int log_index = log_mark; log_index < td_n_log.size(); log_index++) begin
      if (td_n_log[log_index]) hold_cycles++;
    end
    check_value("cycles with td_n high while deferring", hold_cycles, 0);
    check_value("frame still queued", fifo_queue.size(), 60);
    carrier = 1'b0;
    repeat (600) @(negedge clk);
    carrier = 1'b1;
    repeat (6 * (64 + 60 * 8 + 32)) @(negedge clk);
    carrier = 1'b0;
    check_value("tx_error after collision", tx_error, 1);
    full_duplex = 1'b1;
    reset_dut();

    // Test 10, link state: no frame starts while link_up is low
    $display("Test 10: link state, no frame without link_up");
    link_up  = 1'b0;
    log_mark = td_p_log.size();
    queue_frame(frame_bytes, 1'b1);
    repeat (500) @(negedge clk);
    decode_frame(log_mark, start_cycle, end_cycle, decoded_bits);
    check_value("bits sent without link_up", decoded_bits.size(), 0);
    link_up = 1'b1;

    if (errors == 0) $display("PASS: eth_tx_tb, all checks passed");
    else $display("FAIL: eth_tx_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
