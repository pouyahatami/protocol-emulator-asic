/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for byte_fifo at the Ethernet size: 8 entries of 9 bits
module byte_fifo_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int      WIDTH         = 9;
  localparam int      DEPTH         = 8;

  logic             clk;
  logic             rst_n;
  logic             write_en;
  logic [WIDTH-1:0] write_data;
  logic             read_en;
  logic [WIDTH-1:0] read_data;
  logic             empty;
  logic             full;
  logic [3:0]       level;

  int errors = 0;

  byte_fifo #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.*);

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

  // One cycle with the given write and read requests, driven on the falling edge
  task automatic fifo_cycle(input logic do_write, input logic [WIDTH-1:0] data,
                            input logic do_read);
    @(negedge clk);
    write_en   = do_write;
    write_data = data;
    read_en    = do_read;
    @(negedge clk);
    write_en = 1'b0;
    read_en  = 1'b0;
  endtask

  initial begin
    rst_n      = 1'b0;
    write_en   = 1'b0;
    write_data = '0;
    read_en    = 1'b0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 1, FIFO: empty after reset
    $display("Test 1: FIFO, empty after reset");
    @(posedge clk);
    check_value("empty", empty, 1);
    check_value("level", level, 0);

    // Test 2, FIFO: eight writes fill it
    $display("Test 2: FIFO, eight writes fill it");
    for (int entry = 0; entry < DEPTH; entry++) fifo_cycle(1'b1, WIDTH'(entry + 16), 1'b0);
    @(posedge clk);
    check_value("full", full, 1);
    check_value("level", level, DEPTH);

    // Test 3, FIFO: a write while full is dropped. Depends on the full FIFO from test 2
    $display("Test 3: FIFO, write while full is dropped");
    fifo_cycle(1'b1, 9'h1FF, 1'b0);
    @(posedge clk);
    check_value("level after the dropped write", level, DEPTH);

    // Test 4, FIFO: reads return the entries in write order, first word fall-through. Depends on
    // the entries from test 2
    $display("Test 4: FIFO, reads return the entries in order");
    for (int entry = 0; entry < DEPTH; entry++) begin
      @(posedge clk);
      check_value($sformatf("entry %0d", entry), read_data, entry + 16);
      fifo_cycle(1'b0, '0, 1'b1);
    end
    @(posedge clk);
    check_value("empty after eight reads", empty, 1);

    // Test 5, FIFO: a read while empty is ignored
    $display("Test 5: FIFO, read while empty is ignored");
    fifo_cycle(1'b0, '0, 1'b1);
    @(posedge clk);
    check_value("level after the ignored read", level, 0);

    // Test 6, FIFO: a write and a read in the same cycle keep the level
    $display("Test 6: FIFO, simultaneous write and read keep the level");
    fifo_cycle(1'b1, 9'h101, 1'b0);
    fifo_cycle(1'b1, 9'h102, 1'b1);
    @(posedge clk);
    check_value("level", level, 1);
    check_value("read_data", read_data, 'h102);

    if (errors == 0) $display("PASS: byte_fifo_tb, all checks passed");
    else $display("FAIL: byte_fifo_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
