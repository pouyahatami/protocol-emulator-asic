/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Host model for one eth_10baset: sends frames as strobed dibits and records the frames it
// receives with their status. A frame to send is put in tx_bytes before calling send_frame
module eth_host_model #(
    parameter realtime DIBIT_NS = 180.0
) (
    output logic [1:0] tx_data,
    output logic       tx_strobe,
    output logic       tx_last,
    input  logic       tx_ready,
    input  logic [1:0] rx_data,
    input  logic       rx_strobe,
    input  logic       rx_last
);

  logic [7:0] tx_bytes[$];
  logic [7:0] received_bytes[$];
  int         received_lengths[$];
  logic [1:0] received_status[$];

  logic [7:0] current_byte;
  int         dibit_index    = 0;
  int         current_length = 0;
  logic       strobe_known   = 1'b0;

  initial begin
    tx_data   = '0;
    tx_strobe = 1'b0;
    tx_last   = 1'b0;
  end

  // Every rx_strobe edge carries one dibit; the dibit with rx_last is the frame status
  always @(rx_strobe) begin
    if (strobe_known) begin
      if (rx_last) begin
        received_status.push_back(rx_data);
        received_lengths.push_back(current_length);
        current_length = 0;
        dibit_index    = 0;
      end else begin
        current_byte[2*dibit_index +: 2] = rx_data;
        dibit_index++;
        if (dibit_index == 4) begin
          received_bytes.push_back(current_byte);
          current_length++;
          dibit_index = 0;
        end
      end
    end
    strobe_known = !$isunknown(rx_strobe);
  end

  // Sends tx_bytes, waiting for tx_ready before each byte. With mark_last clear the frame has
  // no end, as when the host stops early
  task automatic send_frame(input bit mark_last);
    foreach (tx_bytes[byte_index]) begin
      wait (tx_ready);
      for (int dibit = 0; dibit < 4; dibit++) begin
        tx_data = tx_bytes[byte_index][2*dibit +: 2];
        tx_last = mark_last && (byte_index == tx_bytes.size() - 1) && (dibit == 3);
        #(DIBIT_NS / 4.0);
        tx_strobe = ~tx_strobe;
        #(DIBIT_NS * 3.0 / 4.0);
      end
    end
    tx_last = 1'b0;
  endtask

endmodule

// System testbench for eth_10baset: two instances, A and B, connected by a line model,
// negotiate full duplex and exchange frames in both directions at once. B's clock is 120 ppm
// slower than A's, and each line direction adds 50 ns of delay and uniform jitter of 13.5 ns on
// every edge. CYCLES_PER_US is 2, so the link timers run 30 times faster than on silicon
module eth_10baset_tb;

  localparam realtime A_HALF_PERIOD_NS = 8.333;
  localparam realtime B_HALF_PERIOD_NS = 8.334;
  localparam realtime LINE_DELAY_NS    = 50.0;
  localparam realtime JITTER_NS        = 13.5;
  localparam int      CYCLES_PER_US    = 2;
  localparam int      CYCLES_PER_MS    = CYCLES_PER_US * 1000;

  logic       clk_a;
  logic       clk_b;
  logic       rst_n;

  logic       rd_a;
  logic       td_p_a;
  logic       td_n_a;
  logic [1:0] tx_data_a;
  logic       tx_strobe_a;
  logic       tx_last_a;
  logic       tx_ready_a;
  logic [1:0] rx_data_a;
  logic       rx_strobe_a;
  logic       rx_last_a;
  logic       link_up_a;
  logic       full_duplex_a;
  logic       tx_error_a;

  logic       rd_b;
  logic       td_p_b;
  logic       td_n_b;
  logic [1:0] tx_data_b;
  logic       tx_strobe_b;
  logic       tx_last_b;
  logic       tx_ready_b;
  logic [1:0] rx_data_b;
  logic       rx_strobe_b;
  logic       rx_last_b;
  logic       link_up_b;
  logic       full_duplex_b;
  logic       tx_error_b;

  logic       line_ab;
  logic       line_ba;
  logic       cut_ab;
  realtime    delay_ab;
  realtime    delay_ba;

  int         errors = 0;
  int         a_frames_checked = 0;
  int         b_frames_checked = 0;
  int         a_bytes_checked = 0;
  int         b_bytes_checked = 0;

  eth_10baset #(
      .CYCLES_PER_US       (CYCLES_PER_US),
      .BREAK_LINK_MS       (150),
      .AUTONEG_WAIT_MS     (60),
      .LINK_FAIL_INHIBIT_MS(300)
  ) dut_a (
      .clk        (clk_a),
      .rst_n,
      .rd         (rd_a),
      .td_p       (td_p_a),
      .td_n       (td_n_a),
      .tx_data    (tx_data_a),
      .tx_strobe  (tx_strobe_a),
      .tx_last    (tx_last_a),
      .tx_ready   (tx_ready_a),
      .rx_data    (rx_data_a),
      .rx_strobe  (rx_strobe_a),
      .rx_last    (rx_last_a),
      .link_up    (link_up_a),
      .full_duplex(full_duplex_a),
      .tx_error   (tx_error_a)
  );

  eth_10baset #(
      .CYCLES_PER_US       (CYCLES_PER_US),
      .BREAK_LINK_MS       (150),
      .AUTONEG_WAIT_MS     (60),
      .LINK_FAIL_INHIBIT_MS(300)
  ) dut_b (
      .clk        (clk_b),
      .rst_n,
      .rd         (rd_b),
      .td_p       (td_p_b),
      .td_n       (td_n_b),
      .tx_data    (tx_data_b),
      .tx_strobe  (tx_strobe_b),
      .tx_last    (tx_last_b),
      .tx_ready   (tx_ready_b),
      .rx_data    (rx_data_b),
      .rx_strobe  (rx_strobe_b),
      .rx_last    (rx_last_b),
      .link_up    (link_up_b),
      .full_duplex(full_duplex_b),
      .tx_error   (tx_error_b)
  );

  eth_host_model host_a (
      .tx_data  (tx_data_a),
      .tx_strobe(tx_strobe_a),
      .tx_last  (tx_last_a),
      .tx_ready (tx_ready_a),
      .rx_data  (rx_data_a),
      .rx_strobe(rx_strobe_a),
      .rx_last  (rx_last_a)
  );

  eth_host_model host_b (
      .tx_data  (tx_data_b),
      .tx_strobe(tx_strobe_b),
      .tx_last  (tx_last_b),
      .tx_ready (tx_ready_b),
      .rx_data  (rx_data_b),
      .rx_strobe(rx_strobe_b),
      .rx_last  (rx_last_b)
  );

  initial clk_a = 1'b0;
  always #(A_HALF_PERIOD_NS) clk_a = ~clk_a;
  initial clk_b = 1'b0;
  always #(B_HALF_PERIOD_NS) clk_b = ~clk_b;

  // The receive comparator reads 1 for a positive differential level and 0 for negative or idle.
  // Each edge reaches the far end after the line delay plus its own jitter; edges are at least
  // 50 ns apart, so they cannot pass each other
  assign line_ab = td_p_a && !td_n_a && !cut_ab;
  assign line_ba = td_p_b && !td_n_b;

  initial begin
    rd_a = 1'b0;
    rd_b = 1'b0;
  end

  always @(line_ab) begin
    delay_ab = LINE_DELAY_NS + JITTER_NS * ($urandom_range(2000, 0) / 1000.0 - 1.0);
    rd_b <= #(delay_ab) line_ab;
  end

  always @(line_ba) begin
    delay_ba = LINE_DELAY_NS + JITTER_NS * ($urandom_range(2000, 0) / 1000.0 - 1.0);
    rd_a <= #(delay_ba) line_ba;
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

  // Random frame bytes as the host sends them, Destination Address to the end of the data
  task automatic build_frame(input int byte_count, output logic [7:0] frame_bytes[$]);
    frame_bytes.delete();
    for (int byte_index = 0; byte_index < byte_count; byte_index++) begin
      frame_bytes.push_back(8'($urandom_range(255, 0)));
    end
  endtask

  // The frame as it arrives: padded with zeros to 60 bytes, then the FCS
  task automatic expected_on_wire(input logic [7:0] sent_bytes[$],
                                  output logic [7:0] wire_bytes[$]);
    logic [31:0] fcs;
    wire_bytes = sent_bytes;
    while (wire_bytes.size() < 60) wire_bytes.push_back(8'h00);
    fcs = reference_crc32(wire_bytes);
    for (int byte_index = 0; byte_index < 4; byte_index++) begin
      wire_bytes.push_back(fcs[8*byte_index +: 8]);
    end
  endtask

  // Checks the next frame received by host A (to_a) or host B against the expected bytes
  task automatic check_received_frame(input string frame_name, input bit to_a,
                                      input logic [7:0] expected_bytes[$],
                                      input bit check_bytes, input logic [1:0] expected_status);
    logic [7:0] received_bytes[$];
    int         received_lengths[$];
    logic [1:0] received_status[$];
    int         frame_index;
    int         byte_offset;
    int         mismatches = 0;
    if (to_a) begin
      received_bytes   = host_a.received_bytes;
      received_lengths = host_a.received_lengths;
      received_status  = host_a.received_status;
      frame_index      = a_frames_checked;
      byte_offset      = a_bytes_checked;
    end else begin
      received_bytes   = host_b.received_bytes;
      received_lengths = host_b.received_lengths;
      received_status  = host_b.received_status;
      frame_index      = b_frames_checked;
      byte_offset      = b_bytes_checked;
    end
    if (received_lengths.size() <= frame_index) begin
      $display("  FAIL %s: not received", frame_name);
      errors++;
      return;
    end
    check_value({frame_name, ": status"}, received_status[frame_index], expected_status);
    if (check_bytes) begin
      check_value({frame_name, ": length"}, received_lengths[frame_index],
                  expected_bytes.size());
      if (received_lengths[frame_index] == expected_bytes.size()) begin
        foreach (expected_bytes[byte_index]) begin
          if (received_bytes[byte_offset + byte_index] !== expected_bytes[byte_index]) begin
            mismatches++;
          end
        end
        check_value({frame_name, ": bytes that differ"}, mismatches, 0);
      end
    end
    if (to_a) begin
      a_frames_checked++;
      a_bytes_checked += received_lengths[frame_index];
    end else begin
      b_frames_checked++;
      b_bytes_checked += received_lengths[frame_index];
    end
  endtask

  task automatic wait_ms(input int milliseconds);
    repeat (milliseconds * CYCLES_PER_MS) @(negedge clk_a);
  endtask

  // Waits until host A (to_a) or host B has received frame_count frames, up to 50 ms
  task automatic wait_for_frames(input bit to_a, input int frame_count);
    for (int waited_ms = 0; waited_ms < 50; waited_ms++) begin
      if ((to_a ? host_a.received_lengths.size() : host_b.received_lengths.size()) >= frame_count)
        break;
      wait_ms(1);
    end
  endtask

  // Waits until both ends report link_up, up to timeout_ms
  task automatic wait_for_both_up(input int timeout_ms, output int taken_ms);
    taken_ms = 0;
    while (!(link_up_a && link_up_b) && (taken_ms < timeout_ms)) begin
      wait_ms(1);
      taken_ms++;
    end
  endtask

  initial begin
    logic [7:0] a_frame1[$];
    logic [7:0] a_frame2[$];
    logic [7:0] a_frame3[$];
    logic [7:0] b_frame1[$];
    logic [7:0] b_frame2[$];
    logic [7:0] expected[$];
    int         taken_ms;
    rst_n  = 1'b0;
    cut_ab = 1'b0;
    repeat (4) @(negedge clk_a);
    rst_n = 1'b1;

    // Test 1, link: both ends negotiate full duplex
    $display("Test 1: link, auto-negotiation between two instances");
    wait_for_both_up(1500, taken_ms);
    $display("  both ends up after %0d ms of scaled time", taken_ms);
    check_value("A link_up", link_up_a, 1);
    check_value("B link_up", link_up_b, 1);
    check_value("A full_duplex", full_duplex_a, 1);
    check_value("B full_duplex", full_duplex_b, 1);

    // Test 2, full duplex: A sends frames of 60, 300, and 1514 bytes to B while B sends frames
    // of 100 and 60 bytes to A. Every frame arrives with its FCS and status 11
    $display("Test 2: full duplex, frames in both directions at once");
    build_frame(60, a_frame1);
    build_frame(300, a_frame2);
    build_frame(1514, a_frame3);
    build_frame(100, b_frame1);
    build_frame(60, b_frame2);
    fork
      begin
        host_a.tx_bytes = a_frame1;
        host_a.send_frame(1'b1);
        host_a.tx_bytes = a_frame2;
        host_a.send_frame(1'b1);
        host_a.tx_bytes = a_frame3;
        host_a.send_frame(1'b1);
      end
      begin
        host_b.tx_bytes = b_frame1;
        host_b.send_frame(1'b1);
        host_b.tx_bytes = b_frame2;
        host_b.send_frame(1'b1);
      end
    join
    wait_for_frames(1'b0, 3);
    wait_for_frames(1'b1, 2);
    expected_on_wire(a_frame1, expected);
    check_received_frame("A to B, 64 octets", 1'b0, expected, 1'b1, 2'b11);
    expected_on_wire(a_frame2, expected);
    check_received_frame("A to B, 304 octets", 1'b0, expected, 1'b1, 2'b11);
    expected_on_wire(a_frame3, expected);
    check_received_frame("A to B, 1518 octets", 1'b0, expected, 1'b1, 2'b11);
    expected_on_wire(b_frame1, expected);
    check_received_frame("B to A, 104 octets", 1'b1, expected, 1'b1, 2'b11);
    expected_on_wire(b_frame2, expected);
    check_received_frame("B to A, 64 octets", 1'b1, expected, 1'b1, 2'b11);
    check_value("A tx_error", tx_error_a, 0);
    check_value("B tx_error", tx_error_b, 0);

    // Test 3, short frame: 20 bytes from the host arrive padded to 60 bytes with a valid FCS
    $display("Test 3: short frame, padded by the transmitter");
    build_frame(20, a_frame1);
    host_a.tx_bytes = a_frame1;
    host_a.send_frame(1'b1);
    wait_for_frames(1'b0, 4);
    expected_on_wire(a_frame1, expected);
    check_received_frame("padded frame", 1'b0, expected, 1'b1, 2'b11);

    // Test 4, bad CRC: the host stops after 70 bytes without tx_last, so A sends a wrong FCS and
    // sets tx_error, and B reports a valid size with a bad FCS
    $display("Test 4: bad CRC, transmit underrun");
    build_frame(70, a_frame1);
    host_a.tx_bytes = a_frame1;
    host_a.send_frame(1'b0);
    wait_for_frames(1'b0, 5);
    check_value("A tx_error", tx_error_a, 1);
    check_received_frame("underrun frame", 1'b0, expected, 1'b0, 2'b10);
    check_value("B frame length, 70 bytes and FCS", host_b.received_lengths[b_frames_checked - 1],
                74);

    // Test 5, link loss: with the A to B direction cut, B loses link pulses and drops the link,
    // then A sees B go quiet and drops too. After the line is restored, both negotiate again
    $display("Test 5: link loss and recovery");
    cut_ab = 1'b1;
    wait_ms(120);
    check_value("B link_up 120 ms after the cut", link_up_b, 0);
    wait_ms(150);
    check_value("A link_up 270 ms after the cut", link_up_a, 0);
    cut_ab = 1'b0;
    wait_for_both_up(1500, taken_ms);
    $display("  both ends up again after %0d ms of scaled time", taken_ms);
    check_value("A link_up after recovery", link_up_a, 1);
    check_value("B link_up after recovery", link_up_b, 1);
    check_value("A full_duplex after recovery", full_duplex_a, 1);
    check_value("B full_duplex after recovery", full_duplex_b, 1);

    // Test 6, after recovery: a frame from B to A arrives intact. Depends on test 5
    $display("Test 6: frame after recovery");
    build_frame(200, b_frame1);
    host_b.tx_bytes = b_frame1;
    host_b.send_frame(1'b1);
    wait_for_frames(1'b1, 3);
    expected_on_wire(b_frame1, expected);
    check_received_frame("B to A after recovery", 1'b1, expected, 1'b1, 2'b11);
    check_value("frames received by A", host_a.received_lengths.size(), 3);
    check_value("frames received by B", host_b.received_lengths.size(), 5);

    if (errors == 0) $display("PASS: eth_10baset_tb, all checks passed");
    else $display("FAIL: eth_10baset_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
