/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for pin_mux, with every combination of drivers on one pin
module pin_mux_tb;

  localparam int CLK_PERIOD_NS = 20;

  logic             clk;
  logic             rst_n;
  logic [7:0]       ui_in;
  logic [7:0]       uo_out;
  logic [7:0]       uio_in;
  logic [7:0]       uio_out;
  logic [7:0]       uio_oe;
  logic             miso;
  logic [3:0][23:0] sm_pins_out;
  logic [3:0][23:0] sm_pins_oe;
  logic [23:0]      pins_in;

  // Stimulus for each state machine. Icarus cannot write one bit of a packed array element
  logic [23:0] drive_out [4];
  logic [23:0] drive_oe  [4];

  for (genvar n = 0; n < 4; n++) begin : gen_drive
    assign sm_pins_out[n] = drive_out[n];
    assign sm_pins_oe[n]  = drive_oe[n];
  end

  int errors;

  pin_mux pin_mux_instance (.*);

  initial begin
    clk = 1'b0;
    forever #(CLK_PERIOD_NS / 2) clk = ~clk;
  end

  task automatic check(input string check_name, input logic [23:0] actual,
                       input logic [23:0] expected);
    if (actual === expected) begin
      $display("  pass: %s = %h", check_name, actual);
    end else begin
      errors++;
      $display("  FAIL: %s = %h, expected %h", check_name, actual, expected);
    end
  endtask

  // Drives nothing, as four state machines do after reset
  task automatic release_all();
    miso = 1'b0;
    for (int n = 0; n < 4; n++) begin
      drive_out[n] = '1;
      drive_oe[n]  = '0;
    end
  endtask

  // Checks one pin for all 256 combinations of the four output levels and output enables. The
  // other pins must not move
  task automatic check_every_driver_combination(input int pin);
    int          mismatches;
    logic        expected_level;
    logic        expected_enable;
    logic [23:0] expected_pins;
    mismatches = 0;
    for (int combination = 0; combination < 256; combination++) begin
      @(negedge clk);
      release_all();
      expected_level  = 1'b1;
      expected_enable = 1'b0;
      for (int n = 0; n < 4; n++) begin
        drive_out[n][pin] = combination[n];
        drive_oe[n][pin]  = combination[4 + n];
        // uo_out has no output enable, so a state machine always takes part there
        if (!combination[n] && (pin < 16 || combination[4 + n])) expected_level = 1'b0;
        if (combination[4 + n]) expected_enable = 1'b1;
      end
      expected_pins = {8'h00, 8'hFE, 8'h00};
      if (pin >= 16) begin
        expected_pins[pin]      = expected_level && expected_enable;
        expected_pins[pin - 16] = expected_enable;
      end else if (pin > 8) begin
        expected_pins[pin] = expected_level;
      end
      @(posedge clk);
      // Bits 7:0 hold uio_oe here, because ui_in has no output
      if ({uio_out, uo_out, uio_oe} !== expected_pins) mismatches++;
    end
    check($sformatf("pin %0d, mismatches in 256 combinations", pin), 24'(mismatches), 24'd0);
  endtask

  initial begin
    errors = 0;
    rst_n  = 1'b0;
    ui_in  = 8'hFF;
    uio_in = 8'hFF;
    release_all();
    repeat (3) @(negedge clk);

    // Test 1, reset: nothing is driven, the outputs idle high and the inputs read 0
    $display("Test 1: reset");
    @(posedge clk);
    check("uo_out", 24'(uo_out), 24'h0000FE);
    check("uio_out", 24'(uio_out), 24'h000000);
    check("uio_oe", 24'(uio_oe), 24'h000000);
    check("pins_in", pins_in, 24'h000000);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 2, input pins: a change on any pin arrives after exactly two clocks
    $display("Test 2: input pins, two clocks of latency");
    ui_in  = 8'h00;
    uio_in = 8'h00;
    repeat (3) @(negedge clk);
    ui_in           = 8'hA5;
    uio_in          = 8'h3C;
    drive_out[2][9] = 1'b0;
    miso            = 1'b1;
    @(posedge clk);
    @(negedge clk);
    check("pins_in after one clock", pins_in, 24'h00FE00);
    @(negedge clk);
    check("pins_in after two clocks", pins_in, 24'h3CFDA5);

    // Test 3, MISO: uo_out[0] follows miso, and no state machine can drive it
    $display("Test 3: MISO");
    release_all();
    for (int n = 0; n < 4; n++) begin
      drive_out[n] = '0;
      drive_oe[n]  = '1;
    end
    miso = 1'b1;
    @(posedge clk);
    check("uo_out with miso = 1", 24'(uo_out), 24'h000001);
    @(negedge clk);
    release_all();
    @(posedge clk);
    check("uo_out with miso = 0", 24'(uo_out), 24'h0000FE);

    // Test 4, shared pins: a 0 wins over a 1, and a released uio pin takes no part
    $display("Test 4: every driver combination on every pin");
    for (int pin = 0; pin < 24; pin++) check_every_driver_combination(pin);

    if (errors == 0) $display("PASS: pin_mux_tb, all checks passed");
    else             $display("FAIL: pin_mux_tb, %0d checks failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
