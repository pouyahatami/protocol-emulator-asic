/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_timebase. The tick periods are shortened through the parameters
// so the test runs quickly; the logic does not depend on their values
module eth_timebase_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int      CYCLES_PER_US = 6;
  localparam int      US_PER_MS     = 5;

  logic clk;
  logic rst_n;
  logic tick_us;
  logic tick_ms;

  int errors = 0;

  eth_timebase #(.CYCLES_PER_US(CYCLES_PER_US), .US_PER_MS(US_PER_MS)) dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: %0d, expected %0d", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: %0d", test_name, actual);
    end
  endtask

  // Counts rising edges until one samples the given tick high, including that edge
  task automatic count_edges_to_tick(input bit use_ms, output int edge_count);
    edge_count = 0;
    do begin
      @(posedge clk);
      edge_count++;
    end while (!(use_ms ? tick_ms : tick_us));
  endtask

  initial begin
    int edge_count;
    rst_n = 1'b0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 1, timebase: tick_us is a one-cycle pulse every CYCLES_PER_US cycles
    $display("Test 1: timebase, tick_us period");
    count_edges_to_tick(1'b0, edge_count);
    count_edges_to_tick(1'b0, edge_count);
    check_value("first tick_us period", edge_count, CYCLES_PER_US);
    count_edges_to_tick(1'b0, edge_count);
    check_value("second tick_us period", edge_count, CYCLES_PER_US);

    // Test 2, timebase: tick_ms is a pulse every US_PER_MS microsecond ticks, on a tick_us cycle
    $display("Test 2: timebase, tick_ms period and alignment");
    count_edges_to_tick(1'b1, edge_count);
    check_value("tick_us high with tick_ms", tick_us, 1);
    count_edges_to_tick(1'b1, edge_count);
    check_value("tick_ms period", edge_count, CYCLES_PER_US * US_PER_MS);

    // Test 3, timebase: reset restarts the count. tick_us is registered, so the first rising edge
    // that samples it high is edge CYCLES_PER_US + 1 after reset is released
    $display("Test 3: timebase, reset restarts the count");
    @(negedge clk);
    rst_n = 1'b0;
    @(negedge clk);
    rst_n = 1'b1;
    count_edges_to_tick(1'b0, edge_count);
    check_value("edges from reset release to the first tick_us", edge_count, CYCLES_PER_US + 1);

    if (errors == 0) $display("PASS: eth_timebase_tb, all checks passed");
    else $display("FAIL: eth_timebase_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
