/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_link. tick_ms comes from the testbench every MS_CYCLES cycles,
// so a millisecond is short; the timers are kept at their design values in milliseconds
module eth_link_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int      MS_CYCLES     = 20;

  logic clk;
  logic rst_n;
  logic tick_ms;
  logic link_pulse;
  logic frame_seen;
  logic restart;
  logic nlp_enable;
  logic tx_frame_end;
  logic pulse_request;
  logic link_pass;

  int errors = 0;
  int ms_count = 0;
  int pulse_request_count = 0;
  int last_request_ms = 0;
  int request_spacing_ms = 0;

  eth_link dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  initial begin
    tick_ms = 1'b0;
    forever begin
      repeat (MS_CYCLES - 1) @(negedge clk);
      tick_ms = 1'b1;
      @(negedge clk);
      tick_ms = 1'b0;
    end
  end

  always @(posedge clk) begin
    if (tick_ms) ms_count++;
    if (pulse_request) begin
      pulse_request_count++;
      request_spacing_ms = ms_count - last_request_ms;
      last_request_ms    = ms_count;
    end
  end

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: %0d, expected %0d", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: %0d", test_name, actual);
    end
  endtask

  task automatic wait_ms(input int milliseconds);
    repeat (milliseconds * MS_CYCLES) @(negedge clk);
  endtask

  task automatic pulse(ref logic signal);
    @(negedge clk);
    signal = 1'b1;
    @(negedge clk);
    signal = 1'b0;
  endtask

  task automatic restart_link();
    pulse(restart);
    wait_ms(120);
  endtask

  // Sends link pulses spacing_ms apart
  task automatic send_link_pulses(input int pulse_count, input int spacing_ms);
    for (int pulse_index = 0; pulse_index < pulse_count; pulse_index++) begin
      if (pulse_index != 0) wait_ms(spacing_ms);
      pulse(link_pulse);
    end
  endtask

  // An FLP burst as eth_link sees it: 17 to 33 pulses about 62.5 us apart, well under 1 ms
  task automatic send_flp_burst();
    for (int pulse_index = 0; pulse_index < 25; pulse_index++) begin
      pulse(link_pulse);
      repeat (2) @(negedge clk);
    end
  endtask

  initial begin
    int pass_at_second;
    rst_n        = 1'b0;
    link_pulse   = 1'b0;
    frame_seen   = 1'b0;
    restart      = 1'b0;
    nlp_enable   = 1'b0;
    tx_frame_end = 1'b0;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;

    // Test 1, link integrity: link fail after reset, and three pulses 16 ms apart give link pass
    // on the third
    $display("Test 1: link integrity, three link pulses give link pass");
    check_value("link_pass after reset", link_pass, 0);
    send_link_pulses(2, 16);
    @(negedge clk);
    pass_at_second = link_pass;
    wait_ms(16);
    send_link_pulses(1, 16);
    @(negedge clk);
    check_value("link_pass after the second pulse", pass_at_second, 0);
    check_value("link_pass after the third pulse", link_pass, 1);

    // Test 2, link integrity: link pulses every 16 ms hold link pass. Depends on test 1
    $display("Test 2: link integrity, regular pulses hold link pass");
    send_link_pulses(10, 16);
    check_value("link_pass after 160 ms of pulses", link_pass, 1);

    // Test 3, link integrity: missing link pulses for longer than link_loss (100 ms) give link
    // fail, and not before. Depends on test 2
    $display("Test 3: link integrity, missing link pulses give link fail");
    wait_ms(95);
    check_value("link_pass 95 ms after the last pulse", link_pass, 1);
    wait_ms(10);
    check_value("link_pass 105 ms after the last pulse", link_pass, 0);

    // Test 4, link integrity: FLP bursts every 14 ms never give link pass
    $display("Test 4: link integrity, FLP bursts are not link pulses");
    for (int burst_index = 0; burst_index < 8; burst_index++) begin
      send_flp_burst();
      wait_ms(14);
    end
    check_value("link_pass after 8 FLP bursts", link_pass, 0);

    // Test 5, link integrity: pulses more than link_test_max (100 ms) apart never give link pass
    $display("Test 5: link integrity, pulses too far apart");
    restart_link();
    send_link_pulses(4, 110);
    @(negedge clk);
    check_value("link_pass after 4 pulses 110 ms apart", link_pass, 0);

    // Test 6, link integrity: a received frame gives link pass at once
    $display("Test 6: link integrity, a frame gives link pass");
    restart_link();
    pulse(frame_seen);
    @(negedge clk);
    check_value("link_pass after a frame", link_pass, 1);

    // Test 7, link integrity: restart forces link fail. Depends on test 6
    $display("Test 7: link integrity, restart forces link fail");
    pulse(restart);
    @(negedge clk);
    check_value("link_pass after restart", link_pass, 0);

    // Test 8, link pulse transmit: with nlp_enable, a request every 16 ms, and none when disabled
    $display("Test 8: link pulse transmit, every 16 ms while enabled");
    pulse_request_count = 0;
    wait_ms(40);
    check_value("requests while disabled", pulse_request_count, 0);
    nlp_enable = 1'b1;
    wait_ms(70);
    check_value("requests in 70 ms", pulse_request_count, 4);
    check_value("spacing in ms", request_spacing_ms, 16);

    // Test 9, link pulse transmit: the end of a transmitted frame restarts the interval
    $display("Test 9: link pulse transmit, frame end restarts the interval");
    wait_ms(1);
    while (ms_count - last_request_ms != 10) @(negedge clk);
    pulse(tx_frame_end);
    wait_ms(20);
    check_value("ms from the previous request, restarted by the frame end",
                request_spacing_ms, 26);
    nlp_enable = 1'b0;

    if (errors == 0) $display("PASS: eth_link_tb, all checks passed");
    else $display("FAIL: eth_link_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
