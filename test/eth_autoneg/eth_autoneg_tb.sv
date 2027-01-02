/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_autoneg. The DUT is an eth_autoneg with its eth_link, as in
// eth_10baset. Its link partner is one of: another such pair advertising full duplex, one
// advertising half duplex only, one with no ability in common, or a legacy eth_link that sends
// only normal link pulses. Pulses go between the two through a fixed delay instead of the line.
// CYCLES_PER_US is 2, so every timer runs 30 times faster than on silicon; the long Clause 28
// timers are shortened further
module eth_autoneg_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS   = 16.666;
  localparam int      CYCLES_PER_US   = 2;
  localparam int      LINE_DELAY      = 20;
  localparam int      BREAK_LINK_MS   = 20;
  localparam int      AUTONEG_WAIT_MS = 60;
  localparam int      INHIBIT_MS      = 300;

  localparam int PARTNER_FULL   = 0;
  localparam int PARTNER_HALF   = 1;
  localparam int PARTNER_NONE   = 2;
  localparam int PARTNER_LEGACY = 3;

  logic clk;
  logic rst_n;
  logic tick_us;
  logic tick_ms;

  logic dut_rst_n;
  logic dut_pulse_in;
  logic dut_flp_request;
  logic dut_nlp_request;
  logic dut_link_restart;
  logic dut_nlp_enable;
  logic dut_link_pass;
  logic dut_link_up;
  logic dut_full_duplex;

  logic [3:0] partner_rst_n;
  logic [3:0] partner_pulse_out;
  logic [3:0] partner_link_up;
  logic [3:0] partner_full_duplex;

  int                     errors = 0;
  int                     partner_select = PARTNER_FULL;
  logic [LINE_DELAY-1:0]  to_dut_delay;
  logic [LINE_DELAY-1:0]  to_partner_delay;
  logic                   partner_pulse_in;
  int                     us_count = 0;
  int                     ms_count = 0;
  int                     flp_times[$];
  logic [15:0]            sent_words[$];

  eth_timebase #(.CYCLES_PER_US(CYCLES_PER_US)) timebase (.*);

  // DUT: eth_autoneg with its eth_link
  eth_link dut_link (
      .clk,
      .rst_n        (dut_rst_n),
      .tick_ms,
      .link_pulse   (dut_pulse_in),
      .frame_seen   (1'b0),
      .restart      (dut_link_restart),
      .nlp_enable   (dut_nlp_enable),
      .tx_frame_end (1'b0),
      .pulse_request(dut_nlp_request),
      .link_pass    (dut_link_pass)
  );

  eth_autoneg #(
      .CYCLES_PER_US       (CYCLES_PER_US),
      .BREAK_LINK_MS       (BREAK_LINK_MS),
      .AUTONEG_WAIT_MS     (AUTONEG_WAIT_MS),
      .LINK_FAIL_INHIBIT_MS(INHIBIT_MS)
  ) dut (
      .clk,
      .rst_n        (dut_rst_n),
      .tick_us,
      .tick_ms,
      .link_pulse   (dut_pulse_in),
      .link_pass    (dut_link_pass),
      .pulse_request(dut_flp_request),
      .link_restart (dut_link_restart),
      .nlp_enable   (dut_nlp_enable),
      .link_up      (dut_link_up),
      .full_duplex  (dut_full_duplex)
  );

  // Negotiating partners: full duplex, half duplex only, and 100BASE-TX only (no common ability)
  for (genvar partner = 0; partner < 3; partner++) begin : g_partner
    localparam logic [15:0] PARTNER_PAGE = (partner == PARTNER_FULL) ? 16'h0061 :
                                           (partner == PARTNER_HALF) ? 16'h0021 : 16'h0081;
    logic flp_request;
    logic nlp_request;
    logic link_restart;
    logic nlp_enable;
    logic link_pass;

    eth_link partner_link (
        .clk,
        .rst_n        (partner_rst_n[partner]),
        .tick_ms,
        .link_pulse   (partner_pulse_in),
        .frame_seen   (1'b0),
        .restart      (link_restart),
        .nlp_enable,
        .tx_frame_end (1'b0),
        .pulse_request(nlp_request),
        .link_pass
    );

    eth_autoneg #(
        .CYCLES_PER_US       (CYCLES_PER_US),
        .BASE_PAGE           (PARTNER_PAGE),
        .BREAK_LINK_MS       (BREAK_LINK_MS),
        .AUTONEG_WAIT_MS     (AUTONEG_WAIT_MS),
        .LINK_FAIL_INHIBIT_MS(INHIBIT_MS)
    ) partner_autoneg (
        .clk,
        .rst_n        (partner_rst_n[partner]),
        .tick_us,
        .tick_ms,
        .link_pulse   (partner_pulse_in),
        .link_pass,
        .pulse_request(flp_request),
        .link_restart,
        .nlp_enable,
        .link_up      (partner_link_up[partner]),
        .full_duplex  (partner_full_duplex[partner])
    );

    assign partner_pulse_out[partner] = flp_request || nlp_request;
  end

  // Legacy partner: Clause 14 link integrity only, sending link pulses all the time
  eth_link legacy_link (
      .clk,
      .rst_n        (partner_rst_n[PARTNER_LEGACY]),
      .tick_ms,
      .link_pulse   (partner_pulse_in),
      .frame_seen   (1'b0),
      .restart      (1'b0),
      .nlp_enable   (1'b1),
      .tx_frame_end (1'b0),
      .pulse_request(partner_pulse_out[PARTNER_LEGACY]),
      .link_pass    (partner_link_up[PARTNER_LEGACY])
  );
  assign partner_full_duplex[PARTNER_LEGACY] = 1'b0;

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  // The line: a fixed delay in each direction, as eth_tx, the cable, and eth_rx_cdr would add
  always @(posedge clk) begin
    to_dut_delay     <= {to_dut_delay[LINE_DELAY-2:0], partner_pulse_out[partner_select]};
    to_partner_delay <= {to_partner_delay[LINE_DELAY-2:0], dut_flp_request || dut_nlp_request};
  end
  assign dut_pulse_in     = to_dut_delay[LINE_DELAY-1];
  assign partner_pulse_in = to_partner_delay[LINE_DELAY-1];

  // Records the time in microseconds of every FLP pulse the DUT sends
  always @(posedge clk) begin
    if (tick_us) us_count++;
    if (tick_ms) ms_count++;
    if (dut_flp_request) flp_times.push_back(us_count);
  end

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: 0x%0h, expected 0x%0h", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: 0x%0h", test_name, actual);
    end
  endtask

  // Decodes the recorded FLP pulses into words, independently of the DUT receiver: a gap over
  // 200 us starts a new burst; within a burst a gap under 94 us is a data 1 pulse and the next
  // pulse is a clock pulse, and a gap of a whole slot is a data 0
  task automatic decode_sent_words();
    int          gap;
    int          bit_count;
    logic [15:0] word;
    logic        after_clock;
    sent_words.delete();
    bit_count = -1;
    for (int pulse_index = 0; pulse_index < flp_times.size(); pulse_index++) begin
      gap = (pulse_index == 0) ? 1000 : flp_times[pulse_index] - flp_times[pulse_index - 1];
      if (gap > 200) begin
        if (bit_count == 16) sent_words.push_back(word);
        bit_count   = 0;
        after_clock = 1'b1;
      end else if (after_clock && gap < 94) begin
        word[bit_count] = 1'b1;
        bit_count++;
        after_clock = 1'b0;
      end else if (after_clock) begin
        word[bit_count] = 1'b0;
        bit_count++;
      end else begin
        after_clock = 1'b1;
      end
    end
    if (bit_count == 16) sent_words.push_back(word);
    flp_times.delete();
  endtask

  // Resets the DUT and selects one partner; the others are held in reset and send nothing
  task automatic start_with_partner(input int partner);
    @(negedge clk);
    dut_rst_n      = 1'b0;
    partner_rst_n  = '0;
    partner_select = partner;
    repeat (4) @(negedge clk);
    flp_times.delete();
    dut_rst_n              = 1'b1;
    partner_rst_n[partner] = 1'b1;
  endtask

  // Waits for the DUT's link_up, up to timeout_ms, and returns the milliseconds taken
  task automatic wait_for_link_up(input int timeout_ms, output int taken_ms);
    int start_ms = ms_count;
    while (!dut_link_up && (ms_count - start_ms < timeout_ms)) @(negedge clk);
    taken_ms = ms_count - start_ms;
  endtask

  initial begin
    int taken_ms;
    int ack_words;
    dut_rst_n     = 1'b0;
    partner_rst_n = '0;
    rst_n         = 1'b0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;

    // Test 1, auto-negotiation: two full duplex ends both come up in full duplex
    $display("Test 1: auto-negotiation, full duplex partner");
    start_with_partner(PARTNER_FULL);
    wait_for_link_up(1000, taken_ms);
    repeat (CYCLES_PER_US * 1000 * 20) @(negedge clk);
    $display("  link up after %0d ms of scaled time", taken_ms);
    check_value("DUT link_up", dut_link_up, 1);
    check_value("DUT full_duplex", dut_full_duplex, 1);
    check_value("partner link_up", partner_link_up[PARTNER_FULL], 1);
    check_value("partner full_duplex", partner_full_duplex[PARTNER_FULL], 1);

    // Test 2, auto-negotiation: the DUT's bursts carry 0x0061 first and then 0x4061 with Ack.
    // Depends on the bursts recorded in test 1
    $display("Test 2: auto-negotiation, base page sent");
    decode_sent_words();
    check_value("first word sent", sent_words[0], 'h0061);
    ack_words = 0;
    foreach (sent_words[word_index]) if (sent_words[word_index] == 16'h4061) ack_words++;
    check_value("at least 6 words with Ack sent", ack_words >= 6, 1);

    // Test 3, link integrity: when the partner stops sending link pulses, link_up drops after
    // link_loss (100 ms) and not before. Depends on the link from test 1
    $display("Test 3: auto-negotiation, missing link pulses drop the link");
    @(negedge clk);
    partner_rst_n[PARTNER_FULL] = 1'b0;
    repeat (CYCLES_PER_US * 1000 * 80) @(negedge clk);
    check_value("DUT link_up 80 ms after the last pulse", dut_link_up, 1);
    repeat (CYCLES_PER_US * 1000 * 40) @(negedge clk);
    check_value("DUT link_up 120 ms after the last pulse", dut_link_up, 0);

    // Test 4, auto-negotiation: a partner with 10BASE-T half duplex only gives half duplex
    $display("Test 4: auto-negotiation, half duplex partner");
    start_with_partner(PARTNER_HALF);
    wait_for_link_up(1000, taken_ms);
    repeat (CYCLES_PER_US * 1000 * 20) @(negedge clk);
    check_value("DUT link_up", dut_link_up, 1);
    check_value("DUT full_duplex", dut_full_duplex, 0);
    check_value("partner link_up", partner_link_up[PARTNER_HALF], 1);
    check_value("partner full_duplex", partner_full_duplex[PARTNER_HALF], 0);

    // Test 5, parallel detection: a partner that sends only link pulses gives half duplex
    $display("Test 5: parallel detection, legacy partner");
    start_with_partner(PARTNER_LEGACY);
    wait_for_link_up(1000, taken_ms);
    repeat (CYCLES_PER_US * 1000 * 20) @(negedge clk);
    check_value("DUT link_up", dut_link_up, 1);
    check_value("DUT full_duplex", dut_full_duplex, 0);
    check_value("legacy partner link pass", partner_link_up[PARTNER_LEGACY], 1);

    // Test 6, auto-negotiation: with no ability in common the link never comes up
    $display("Test 6: auto-negotiation, no common ability");
    start_with_partner(PARTNER_NONE);
    wait_for_link_up(800, taken_ms);
    check_value("DUT link_up within 800 ms", dut_link_up, 0);
    check_value("partner link_up", partner_link_up[PARTNER_NONE], 0);

    if (errors == 0) $display("PASS: eth_autoneg_tb, all checks passed");
    else $display("FAIL: eth_autoneg_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
