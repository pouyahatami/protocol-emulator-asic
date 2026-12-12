/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_tx_bus. The testbench plays the host: it sets a dibit, waits,
// and toggles the strobe. A monitor records every FIFO write
module eth_tx_bus_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;

  logic       clk;
  logic       rst_n;
  logic [1:0] tx_data;
  logic       tx_strobe;
  logic       tx_last;
  logic       fifo_write;
  logic [8:0] fifo_write_data;

  int         errors = 0;
  logic [8:0] written_entries[$];

  eth_tx_bus dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  always @(posedge clk) begin
    if (fifo_write) written_entries.push_back(fifo_write_data);
  end

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: 0x%0h, expected 0x%0h", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: 0x%0h", test_name, actual);
    end
  endtask

  // Checks the next recorded FIFO write, or fails if there is none
  task automatic check_next_entry(input string test_name, input logic [8:0] expected_entry);
    if (written_entries.size() == 0) begin
      $display("  FAIL %s: no FIFO write, expected 0x%0h", test_name, expected_entry);
      errors++;
    end else begin
      check_value(test_name, written_entries.pop_front(), expected_entry);
    end
  endtask

  // Sends one dibit: data first, then the strobe edge setup_cycles later, then waits
  // spacing_cycles before returning
  task automatic send_dibit(input logic [1:0] dibit, input logic last,
                            input int setup_cycles, input int spacing_cycles);
    @(negedge clk);
    tx_data = dibit;
    tx_last = last;
    repeat (setup_cycles) @(negedge clk);
    tx_strobe = ~tx_strobe;
    repeat (spacing_cycles) @(negedge clk);
  endtask

  task automatic send_byte(input logic [7:0] data_byte, input logic last, input int spacing);
    for (int dibit_index = 0; dibit_index < 4; dibit_index++) begin
      send_dibit(data_byte[2*dibit_index +: 2], last && (dibit_index == 3), 1, spacing);
    end
  endtask

  initial begin
    rst_n     = 1'b0;
    tx_data   = '0;
    tx_strobe = 1'b0;
    tx_last   = 1'b0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;
    repeat (4) @(negedge clk);

    // Test 1, host bus: four dibits become one byte, first dibit least significant
    $display("Test 1: host bus, four dibits become one byte");
    send_byte(8'hA5, 1'b0, 11);
    repeat (4) @(negedge clk);
    check_next_entry("byte 0xA5 without last", 9'h0A5);

    // Test 2, host bus: tx_last on the final dibit sets the last flag
    $display("Test 2: host bus, tx_last marks the last byte");
    send_byte(8'h3C, 1'b0, 11);
    send_byte(8'hC3, 1'b1, 11);
    repeat (4) @(negedge clk);
    check_next_entry("first byte", 9'h03C);
    check_next_entry("last byte", 9'h1C3);

    // Test 3, host bus: dibits at the minimum spacing of 4 cycles between strobe edges
    $display("Test 3: host bus, minimum strobe spacing");
    send_byte(8'h96, 1'b0, 3);
    send_byte(8'h69, 1'b1, 3);
    repeat (6) @(negedge clk);
    check_next_entry("first byte at minimum spacing", 9'h096);
    check_next_entry("second byte at minimum spacing", 9'h169);

    // Test 4, host bus: tx_last on the second dibit ends the frame with a partial byte
    $display("Test 4: host bus, tx_last before the fourth dibit");
    send_dibit(2'b11, 1'b0, 1, 11);
    send_dibit(2'b01, 1'b1, 1, 11);
    repeat (4) @(negedge clk);
    check_next_entry("partial byte with last", 9'h107);

    // Test 5, host bus: a strobe that is already high when reset is released is not an edge
    $display("Test 5: host bus, strobe high at reset release is ignored");
    @(negedge clk);
    rst_n     = 1'b0;
    tx_strobe = 1'b1;
    repeat (3) @(negedge clk);
    rst_n = 1'b1;
    repeat (8) @(negedge clk);
    send_byte(8'h5A, 1'b0, 11);
    repeat (4) @(negedge clk);
    check_next_entry("byte after reset with strobe high", 9'h05A);
    check_value("no extra FIFO writes", written_entries.size(), 0);

    if (errors == 0) $display("PASS: eth_tx_bus_tb, all checks passed");
    else $display("FAIL: eth_tx_bus_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
