/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for eth_rx_bus with a byte_fifo in front of it, as in eth_10baset. A
// monitor plays the host and records each dibit at its strobe edge
module eth_rx_bus_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int      DIBIT_CYCLES  = 12;

  typedef struct {
    logic [1:0] data;
    logic       last;
    int         edge_cycle;
    logic       data_held;
  } dibit_record_t;

  logic       clk;
  logic       rst_n;
  logic       fifo_write;
  logic [8:0] fifo_write_data;
  logic       fifo_empty;
  logic       fifo_full;
  logic [3:0] fifo_level;
  logic [8:0] fifo_read_data;
  logic       fifo_read;
  logic [1:0] rx_data;
  logic       rx_strobe;
  logic       rx_last;

  int            errors = 0;
  int            cycle  = 0;
  logic          strobe_prev;
  logic [1:0]    data_prev;
  dibit_record_t dibits[$];

  byte_fifo #(.WIDTH(9), .DEPTH(8)) fifo (
      .*,
      .write_en  (fifo_write),
      .write_data(fifo_write_data),
      .read_en   (fifo_read),
      .read_data (fifo_read_data),
      .empty     (fifo_empty),
      .full      (fifo_full),
      .level     (fifo_level)
  );

  eth_rx_bus #(.DIBIT_CYCLES(DIBIT_CYCLES)) dut (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  // The host samples rx_data at each strobe edge. data_held records that rx_data did not change
  // in the same cycle as the edge
  always @(negedge clk) begin
    cycle++;
    if (rst_n && (rx_strobe != strobe_prev)) begin
      dibits.push_back('{data: rx_data, last: rx_last, edge_cycle: cycle,
                         data_held: (rx_data == data_prev)});
    end
    strobe_prev = rx_strobe;
    data_prev   = rx_data;
  end

  task automatic check_value(input string test_name, input int actual, input int expected);
    if (actual !== expected) begin
      $display("  FAIL %s: %0d, expected %0d", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: %0d", test_name, actual);
    end
  endtask

  task automatic write_entry(input logic [8:0] entry);
    @(negedge clk);
    fifo_write      = 1'b1;
    fifo_write_data = entry;
    @(negedge clk);
    fifo_write = 1'b0;
  endtask

  // Removes the next n dibits and returns them as a value, first dibit least significant, with
  // the last flag of the final dibit
  task automatic take_dibits(input int dibit_count, output logic [7:0] value,
                             output logic last, output int first_cycle, output int last_cycle,
                             output int held_count);
    dibit_record_t record;
    value      = '0;
    held_count = 0;
    for (int dibit_index = 0; dibit_index < dibit_count; dibit_index++) begin
      record = dibits.pop_front();
      value[2*dibit_index +: 2] = record.data;
      last = record.last;
      if (dibit_index == 0) first_cycle = record.edge_cycle;
      last_cycle = record.edge_cycle;
      if (record.data_held) held_count++;
    end
  endtask

  initial begin
    logic [7:0] value;
    logic       last;
    int         first_cycle;
    int         last_cycle;
    int         held_count;
    int         previous_first_cycle;
    rst_n           = 1'b0;
    fifo_write      = 1'b0;
    fifo_write_data = '0;
    strobe_prev     = 1'b0;
    data_prev       = '0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 1, host bus: a data entry goes out as four dibits, least significant first, without
    // rx_last, one dibit every DIBIT_CYCLES cycles
    $display("Test 1: host bus, data byte as four dibits");
    write_entry(9'h0B4);
    repeat (5 * DIBIT_CYCLES) @(negedge clk);
    check_value("dibits sent", dibits.size(), 4);
    take_dibits(4, value, last, first_cycle, last_cycle, held_count);
    check_value("byte", value, 'hB4);
    check_value("rx_last", last, 0);
    check_value("cycles from first to fourth strobe edge", last_cycle - first_cycle,
                3 * DIBIT_CYCLES);

    // Test 2, host bus: rx_data is already stable in the cycle before every strobe edge. The
    // pattern changes every dibit
    $display("Test 2: host bus, data stable before each strobe edge");
    write_entry(9'h0E4);
    repeat (5 * DIBIT_CYCLES) @(negedge clk);
    take_dibits(4, value, last, first_cycle, last_cycle, held_count);
    check_value("byte", value, 'hE4);
    check_value("dibits with data held at the edge", held_count, 4);

    // Test 3, host bus: a status entry goes out as one dibit with rx_last
    $display("Test 3: host bus, status entry as one dibit with rx_last");
    write_entry(9'h102);
    repeat (2 * DIBIT_CYCLES) @(negedge clk);
    check_value("dibits sent", dibits.size(), 1);
    take_dibits(1, value, last, first_cycle, last_cycle, held_count);
    check_value("status", value, 2);
    check_value("rx_last", last, 1);

    // Test 4, host bus: queued bytes go out back to back at exactly one byte per 48 cycles
    $display("Test 4: host bus, back-to-back bytes at line rate");
    write_entry(9'h011);
    write_entry(9'h022);
    write_entry(9'h033);
    repeat (13 * DIBIT_CYCLES) @(negedge clk);
    check_value("dibits sent", dibits.size(), 12);
    take_dibits(4, value, last, previous_first_cycle, last_cycle, held_count);
    check_value("first byte", value, 'h11);
    take_dibits(4, value, last, first_cycle, last_cycle, held_count);
    check_value("second byte", value, 'h22);
    check_value("cycles between first and second byte", first_cycle - previous_first_cycle,
                4 * DIBIT_CYCLES);
    previous_first_cycle = first_cycle;
    take_dibits(4, value, last, first_cycle, last_cycle, held_count);
    check_value("third byte", value, 'h33);
    check_value("cycles between second and third byte", first_cycle - previous_first_cycle,
                4 * DIBIT_CYCLES);

    if (errors == 0) $display("PASS: eth_rx_bus_tb, all checks passed");
    else $display("FAIL: eth_rx_bus_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
