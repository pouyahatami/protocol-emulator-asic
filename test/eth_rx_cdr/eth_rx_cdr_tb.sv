/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_rx_cdr. A link partner model drives rd in real time with its
// own bit rate offset and per-edge jitter. The testbench clk is 16.666 ns, 40 ppm fast, so a
// partner at +100 ppm or -100 ppm is 60 ppm or 140 ppm away from the DUT
module eth_rx_cdr_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam realtime BIT_NS        = 100.0;
  localparam realtime END_HOLD_NS   = 300.0;
  localparam realtime SPEC_JITTER   = 13.5;

  // Jitter modes: none; uniform in [-J, +J] on every edge; every edge at -J or +J at random;
  // or duty-cycle skew, every rising edge J late and every falling edge J early, which is the
  // steady worst case of the decoder evaluation in IEEE 802.3 B.1.4.2
  localparam int JITTER_NONE    = 0;
  localparam int JITTER_UNIFORM = 1;
  localparam int JITTER_EXTREME = 2;
  localparam int JITTER_SKEW    = 3;

  logic clk;
  logic rst_n;
  logic rd;
  logic bit_valid;
  logic bit_value;
  logic carrier;
  logic link_pulse;

  int      errors = 0;
  logic    decoded_bits[$];
  int      link_pulse_count = 0;
  int      carrier_rise_count = 0;
  realtime carrier_fall_time;
  logic    carrier_previous = 1'b0;

  eth_rx_cdr dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  always @(posedge clk) begin
    if (bit_valid) decoded_bits.push_back(bit_value);
    if (link_pulse) link_pulse_count++;
    if (carrier && !carrier_previous) carrier_rise_count++;
    if (!carrier && carrier_previous) carrier_fall_time = $realtime;
    carrier_previous = carrier;
  end

  task automatic check_value(input string test_name, input longint actual,
                             input longint expected);
    if (actual !== expected) begin
      $display("  FAIL %s: %0d, expected %0d", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: %0d", test_name, actual);
    end
  endtask

  task automatic check_true(input string test_name, input bit condition, input string detail);
    if (!condition) begin
      $display("  FAIL %s: %s", test_name, detail);
      errors++;
    end else begin
      $display("  pass %s: %s", test_name, detail);
    end
  endtask

  function automatic realtime edge_jitter(input int mode, input realtime jitter_ns,
                                         input logic new_level);
    case (mode)
      JITTER_UNIFORM: return jitter_ns * ($urandom_range(2000, 0) / 1000.0 - 1.0);
      JITTER_EXTREME: return $urandom_range(1, 0) ? jitter_ns : -jitter_ns;
      JITTER_SKEW:    return new_level ? jitter_ns : -jitter_ns;
      default:        return 0.0;
    endcase
  endfunction

  // Sets rd to level at the ideal time plus this edge's jitter
  task automatic set_rd_at(input realtime ideal_time, input logic level, input int mode,
                           input realtime jitter_ns);
    realtime target_time = ideal_time + edge_jitter(mode, jitter_ns, level);
    if (target_time > $realtime) #(target_time - $realtime);
    rd = level;
  endtask

  // Drives a Manchester frame: each bit's first half is the complement of the bit and its second
  // half the bit. After the last bit the line is held high for END_HOLD_NS, then goes idle low.
  // Returns the time at which the last bit ends
  task automatic send_frame(input logic frame_bits[$], input real ppm, input int mode,
                            input realtime jitter_ns, output realtime end_time);
    realtime bit_time   = BIT_NS / (1.0 + ppm * 1.0e-6);
    realtime start_time = $realtime;
    realtime boundary;
    logic    level = 1'b0;
    foreach (frame_bits[bit_index]) begin
      boundary = start_time + bit_index * bit_time;
      if (level != ~frame_bits[bit_index]) begin
        set_rd_at(boundary, ~frame_bits[bit_index], mode, jitter_ns);
      end
      set_rd_at(boundary + bit_time / 2.0, frame_bits[bit_index], mode, jitter_ns);
      level = frame_bits[bit_index];
    end
    end_time = start_time + frame_bits.size() * bit_time;
    if (!level) set_rd_at(end_time, 1'b1, mode, jitter_ns);
    set_rd_at(end_time + END_HOLD_NS, 1'b0, JITTER_NONE, 0.0);
  endtask

  // Payload patterns. A run of ones has a rising mid-bit edge and a falling boundary edge in every
  // bit; alternating bits have only mid-bit edges, a 5 MHz square wave as in IEEE 802.3 B.1.4.2
  localparam int PAYLOAD_RANDOM      = 0;
  localparam int PAYLOAD_ONES        = 1;
  localparam int PAYLOAD_ALTERNATING = 2;

  // Preamble and SFD, then payload bits in the given pattern
  task automatic build_frame(input int payload_bits, input int pattern,
                             output logic frame_bits[$]);
    frame_bits.delete();
    for (int bit_index = 0; bit_index < 62; bit_index++) frame_bits.push_back(~bit_index[0]);
    frame_bits.push_back(1'b1);
    frame_bits.push_back(1'b1);
    for (int bit_index = 0; bit_index < payload_bits; bit_index++) begin
      case (pattern)
        PAYLOAD_ONES:        frame_bits.push_back(1'b1);
        PAYLOAD_ALTERNATING: frame_bits.push_back(~bit_index[0]);
        default:             frame_bits.push_back(1'($urandom_range(1, 0)));
      endcase
    end
  endtask

  // Counts the decoded bits that differ from the end of the sent frame. The decoder drops the
  // first few preamble bits while it locks, so the decoded stream is compared as a suffix
  function automatic int count_bit_errors(input logic sent_bits[$], input logic received_bits[$]);
    int offset = sent_bits.size() - received_bits.size();
    int mismatches = 0;
    if (offset < 0) return received_bits.size();
    foreach (received_bits[bit_index]) begin
      if (received_bits[bit_index] !== sent_bits[offset + bit_index]) mismatches++;
    end
    return mismatches;
  endfunction

  // Sends one frame and checks that at most 8 preamble bits were dropped, that every decoded bit
  // is correct, and that no bit was decoded after the end of the frame
  task automatic run_frame_test(input string test_name, input int payload_bits, input int pattern,
                                input real ppm, input int mode, input realtime jitter_ns,
                                output realtime end_time);
    logic sent_bits[$];
    int   dropped_bits;
    build_frame(payload_bits, pattern, sent_bits);
    decoded_bits.delete();
    send_frame(sent_bits, ppm, mode, jitter_ns, end_time);
    #2000;
    dropped_bits = sent_bits.size() - decoded_bits.size();
    check_true({test_name, ": preamble bits dropped while locking"},
               (dropped_bits >= 0) && (dropped_bits <= 8), $sformatf("%0d", dropped_bits));
    check_value({test_name, ": bit errors"}, count_bit_errors(sent_bits, decoded_bits), 0);
  endtask

  // Sends frames of 4000 payload bits and reports the bit errors without checking them
  task automatic report_margin(input string sweep_name, input int mode, input real ppm,
                               input realtime jitter_ns);
    logic    sent_bits[$];
    realtime end_time;
    int      total_errors  = 0;
    int      total_dropped = 0;
    for (int frame_index = 0; frame_index < 3; frame_index++) begin
      build_frame(4000, PAYLOAD_RANDOM, sent_bits);
      decoded_bits.delete();
      send_frame(sent_bits, ppm, mode, jitter_ns, end_time);
      #2000;
      total_errors  += count_bit_errors(sent_bits, decoded_bits);
      total_dropped += sent_bits.size() - decoded_bits.size();
    end
    $display("  info %s, %0.1f ns: %0d bit errors and %0d bits dropped in 3 frames of 4064 bits",
             sweep_name, jitter_ns, total_errors, total_dropped);
  endtask

  initial begin
    realtime end_time;
    int      pulses_before;
    int      rises_before;
    rd    = 1'b0;
    rst_n = 1'b0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    #1000;

    // Test 1, clock recovery: lock on the preamble and decode a frame with no offset or jitter
    $display("Test 1: clock recovery, ideal frame");
    run_frame_test("ideal", 400, PAYLOAD_RANDOM, 0.0, JITTER_NONE, 0.0, end_time);

    // Test 2, clock recovery: partner at +100 ppm with uniform jitter of 13.5 ns on every edge,
    // for a maximum-length frame of 1518 octets
    $display("Test 2: clock recovery, +100 ppm and uniform 13.5 ns jitter, 1518 octets");
    run_frame_test("+100 ppm uniform", 1518 * 8, PAYLOAD_RANDOM, 100.0,
                   JITTER_UNIFORM, SPEC_JITTER, end_time);

    // Test 3, clock recovery: partner at -100 ppm with uniform jitter of 13.5 ns
    $display("Test 3: clock recovery, -100 ppm and uniform 13.5 ns jitter, 1518 octets");
    run_frame_test("-100 ppm uniform", 1518 * 8, PAYLOAD_RANDOM, -100.0,
                   JITTER_UNIFORM, SPEC_JITTER, end_time);

    // Test 4, clock recovery: partner at +100 ppm with 13.5 ns duty-cycle skew
    $display("Test 4: clock recovery, +100 ppm and 13.5 ns duty-cycle skew, 1518 octets");
    run_frame_test("+100 ppm skew", 1518 * 8, PAYLOAD_RANDOM, 100.0, JITTER_SKEW, SPEC_JITTER,
                   end_time);

    // Test 5, clock recovery: 13.5 ns duty-cycle skew on a payload of 1000 ones, where every
    // mid-bit edge is late and every boundary edge early
    $display("Test 5: clock recovery, 13.5 ns duty-cycle skew on a run of 1000 ones");
    run_frame_test("run of ones", 1000, PAYLOAD_ONES, -100.0, JITTER_SKEW, SPEC_JITTER,
                   end_time);

    // Test 6, clock recovery: the decoder evaluation waveform of IEEE 802.3 B.1.4.2, a 5 MHz
    // pulse train with skew on every edge, at the 13.5 ns limit of 14.3.1.3.1 and -100 ppm.
    // B.1.4.2 itself uses 18 ns; that level is in the report of test 9
    $display("Test 6: clock recovery, B.1.4.2 pulse train with 13.5 ns skew, 1518 octets");
    run_frame_test("pulse train", 1518 * 8, PAYLOAD_ALTERNATING, -100.0, JITTER_SKEW,
                   SPEC_JITTER, end_time);

    // Test 7, clock recovery: every edge independently 13.5 ns early or late at random, at
    // +100 ppm. This is harsher than any waveform the standard describes
    $display("Test 7: clock recovery, +100 ppm and every edge at -13.5 or +13.5 ns, 1518 octets");
    run_frame_test("independent extremes", 1518 * 8, PAYLOAD_RANDOM, 100.0, JITTER_EXTREME,
                   SPEC_JITTER, end_time);

    // Test 8, carrier: carrier ends within 2.3 bit times of the end of the last bit, plus the
    // 2-cycle synchronizer delay, and the end of a frame is not taken for a link pulse. Depends
    // on the frame from test 7
    $display("Test 8: carrier, end of frame");
    check_true("carrier end after the last bit",
               (carrier_fall_time > end_time) &&
               (carrier_fall_time - end_time <= 2.3 * BIT_NS + 2 * CLK_PERIOD_NS),
               $sformatf("%0.1f ns", carrier_fall_time - end_time));
    check_value("link pulses reported during tests 1 to 7", link_pulse_count, 0);

    // Test 9, link pulse: a 100 ns positive pulse is reported once, decodes no bits, and does
    // not raise carrier
    $display("Test 9: link pulse, reported and not decoded");
    decoded_bits.delete();
    pulses_before = link_pulse_count;
    rises_before  = carrier_rise_count;
    rd = 1'b1;
    #100;
    rd = 1'b0;
    #2000;
    check_value("link pulses reported", link_pulse_count - pulses_before, 1);
    check_value("bits decoded", decoded_bits.size(), 0);
    check_value("carrier rises", carrier_rise_count - rises_before, 0);

    // Test 10, margin (report only, not checked): bit errors at +100 ppm on random data beyond
    // the limit, for uniform jitter, duty-cycle skew, and every edge independently at -J or +J.
    // Skew above 16.7 ns makes the high pulse in a run of ones shorter than one clk cycle, and
    // it is filtered as a glitch
    $display("Test 10: margin sweep, report only");
    for (int step = 0; step < 4; step++) report_margin("uniform", JITTER_UNIFORM, 100.0,
                                                       16.0 + 2.0 * step);
    for (int step = 0; step < 4; step++) report_margin("skew", JITTER_SKEW, 100.0,
                                                       14.5 + 1.0 * step);
    for (int step = 0; step < 4; step++) report_margin("independent extremes", JITTER_EXTREME,
                                                       100.0, 14.5 + 1.0 * step);
    report_margin("B.1.4.2 pulse train", JITTER_SKEW, 100.0, 18.0);

    if (errors == 0) $display("PASS: eth_rx_cdr_tb, all checks passed");
    else $display("FAIL: eth_rx_cdr_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
