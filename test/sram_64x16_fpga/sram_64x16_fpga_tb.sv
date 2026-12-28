/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Compares the block RAM with the IHP model of the SRAM macro on every clock
module sram_64x16_fpga_tb;

  localparam CLK_PERIOD_NS = 16.666;
  localparam int RANDOM_CYCLES = 50000;

  logic        clk;
  logic        men;
  logic        wen;
  logic        ren;
  logic [5:0]  addr;
  logic [15:0] din;
  logic [15:0] dout;
  logic [15:0] macro_dout;

  int errors       = 0;
  int compared     = 0;
  int mismatches   = 0;
  int random_seed  = 1;
  bit compare_outputs = 1'b0;

  sram_64x16_fpga sram_64x16_fpga_instance (.*);

  RM_IHPSG13_1P_64x16_c2 macro_instance (
      .A_CLK (clk),
      .A_MEN (men),
      .A_WEN (wen),
      .A_REN (ren),
      .A_ADDR(addr),
      .A_DIN (din),
      .A_DLY (1'b1),
      .A_DOUT(macro_dout)
  );

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  // An unknown value in either output counts as a mismatch
  always @(posedge clk) begin
    if (compare_outputs) begin
      compared++;
      if ((dout !== macro_dout) || $isunknown(macro_dout)) begin
        mismatches++;
        if (mismatches <= 5) $display("  mismatch: dout=%h, macro dout=%h", dout, macro_dout);
      end
    end
  end

  task automatic drive(input logic men_value, input logic wen_value, input logic ren_value,
                       input logic [5:0] addr_value, input logic [15:0] din_value);
    @(negedge clk);
    men  = men_value;
    wen  = wen_value;
    ren  = ren_value;
    addr = addr_value;
    din  = din_value;
  endtask

  task automatic check_dout(input string test_name, input logic [15:0] expected_dout);
    @(negedge clk);
    men = 1'b0;
    @(posedge clk);
    if (dout !== expected_dout) begin
      $display("  FAIL %s: dout=%h, expected dout=%h", test_name, dout, expected_dout);
      errors++;
    end else begin
      $display("  pass %s: dout=%h", test_name, dout);
    end
  endtask

  task automatic check_no_mismatch(input string test_name, input int minimum_compared);
    drive(1'b0, 1'b0, 1'b0, 6'd0, 16'h0000);
    @(posedge clk);
    if ((mismatches != 0) || (compared < minimum_compared)) begin
      $display("  FAIL %s: %0d mismatches in %0d clocks, expected 0 in at least %0d", test_name,
               mismatches, compared, minimum_compared);
      errors++;
    end else begin
      $display("  pass %s: 0 mismatches in %0d clocks", test_name, compared);
    end
  endtask

  initial begin
    men  = 1'b0;
    wen  = 1'b0;
    ren  = 1'b0;
    addr = 6'd0;
    din  = 16'h0000;

    // Test 1: the block RAM powers up with the pattern, not with zeros
    $display("Test 1: power-up pattern");
    drive(1'b1, 1'b0, 1'b1, 6'd0, 16'h0000);
    check_dout("word 0", 16'hA5C3);
    drive(1'b1, 1'b0, 1'b1, 6'd63, 16'h0000);
    check_dout("word 63", 16'hA5C3 ^ 16'h3F3F);

    // Test 2: every combination of the enables with known data
    $display("Test 2: enables, write-through, and output hold");
    drive(1'b1, 1'b1, 1'b0, 6'd5, 16'h1234);
    drive(1'b1, 1'b0, 1'b1, 6'd5, 16'hFFFF);
    check_dout("a read returns the written word", 16'h1234);
    drive(1'b1, 1'b1, 1'b0, 6'd5, 16'h5678);
    check_dout("a write without a read holds the output", 16'h1234);
    drive(1'b1, 1'b1, 1'b1, 6'd6, 16'h9ABC);
    check_dout("a write with a read returns the new word", 16'h9ABC);
    drive(1'b0, 1'b1, 1'b1, 6'd6, 16'h0000);
    check_dout("no access while men is low", 16'h9ABC);
    drive(1'b1, 1'b0, 1'b1, 6'd6, 16'h0000);
    check_dout("the ignored write did not change the word", 16'h9ABC);
    drive(1'b1, 1'b0, 1'b1, 6'd5, 16'h0000);
    check_dout("the write that held the output was stored", 16'h5678);

    // Test 3: random accesses. Both memories start with the same contents
    $display("Test 3: random accesses against the IHP model");
    for (int i = 0; i < 64; i++) drive(1'b1, 1'b1, 1'b0, 6'(i), 16'($random(random_seed)));
    drive(1'b1, 1'b0, 1'b1, 6'd0, 16'h0000);
    @(negedge clk);
    men             = 1'b0;
    compare_outputs = 1'b1;
    for (int i = 0; i < RANDOM_CYCLES; i++) begin
      drive(1'($random(random_seed)), 1'($random(random_seed)), 1'($random(random_seed)),
            6'($random(random_seed)), 16'($random(random_seed)));
    end
    for (int i = 0; i < 64; i++) drive(1'b1, 1'b0, 1'b1, 6'(i), 16'h0000);
    check_no_mismatch("random accesses and final contents", RANDOM_CYCLES);

    if (errors == 0) $display("PASS: sram_64x16_fpga_tb, all checks passed");
    else $display("FAIL: sram_64x16_fpga_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
