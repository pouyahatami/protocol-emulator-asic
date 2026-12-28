/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for the DE1-SoC top level with the real chip RTL inside
module de1_soc_top_tb;

  localparam int RESET_HOLD_CYCLES = 64;
  // The self-test needs about 400,000 clocks
  localparam int SELF_TEST_TIMEOUT = 600000;

  logic       CLOCK_50 = 1'b0;
  logic [0:0] KEY      = 1'b1;
  logic [9:8] SW       = 2'b00;
  logic [9:0] LEDR;
  wire [25:0] GPIO_0;

  // The external side of the header
  logic       host_sclk     = 1'b0;
  logic       host_cs_n     = 1'b1;
  logic       host_mosi     = 1'b0;
  logic [4:0] header_ui     = 5'b00000;
  logic [7:0] header_uio    = 8'h00;
  logic       header_drives_uio = 1'b1;
  logic       header_rst_n  = 1'bz;

  assign GPIO_0[7:0]   = {header_ui, host_mosi, host_cs_n, host_sclk};
  assign GPIO_0[23:16] = header_drives_uio ? header_uio : 8'bz;
  assign GPIO_0[24]    = header_rst_n;
  // The weak pull-up of the FPGA pin
  pullup (GPIO_0[24]);

  int errors = 0;

  de1_soc_top #(
      .RESET_HOLD_CYCLES(RESET_HOLD_CYCLES)
  ) dut (.*);

  always #10 CLOCK_50 = ~CLOCK_50;

  wire clk = dut.clk;

  task automatic check_value(input string test_name, input logic [31:0] value,
                             input logic [31:0] expected_value);
    if (value !== expected_value) begin
      $display("  FAIL %s: %h, expected %h", test_name, value, expected_value);
      errors++;
    end else begin
      $display("  pass %s: %h", test_name, value);
    end
  endtask

  task automatic check_at_least(input string test_name, input int value, input int minimum);
    if (value < minimum) begin
      $display("  FAIL %s: %0d, expected at least %0d", test_name, value, minimum);
      errors++;
    end else begin
      $display("  pass %s: %0d, at least %0d", test_name, value, minimum);
    end
  endtask

  task automatic press_reset_key(input logic [9:8] switches);
    @(negedge clk);
    SW     = switches;
    KEY[0] = 1'b0;
    repeat (10) @(negedge clk);
    KEY[0] = 1'b1;
    repeat (RESET_HOLD_CYCLES + 10) @(negedge clk);
  endtask

  // External SPI mode 0 host at the fastest legal rate
  task automatic host_word(input logic [15:0] word_out, output logic [15:0] word_in);
    for (int i = 15; i >= 0; i--) begin
      host_mosi = word_out[i];
      repeat (8) @(negedge clk);
      word_in[i] = GPIO_0[8];
      host_sclk  = 1'b1;
      repeat (8) @(negedge clk);
      host_sclk  = 1'b0;
    end
  endtask

  task automatic host_write(input logic [15:0] address, input logic [15:0] data);
    logic [15:0] unused_word;
    @(negedge clk);
    host_cs_n = 1'b0;
    host_word(16'h0002, unused_word);
    host_word(address, unused_word);
    host_word(data, unused_word);
    repeat (4) @(negedge clk);
    host_cs_n = 1'b1;
    repeat (8) @(negedge clk);
  endtask

  task automatic host_read(input logic [15:0] address, output logic [15:0] data);
    logic [15:0] unused_word;
    @(negedge clk);
    host_cs_n = 1'b0;
    host_word(16'h0003, unused_word);
    host_word(address, unused_word);
    host_word(16'h0000, data);
    repeat (4) @(negedge clk);
    host_cs_n = 1'b1;
    repeat (8) @(negedge clk);
  endtask

  task automatic check_host_read(input string test_name, input logic [15:0] address,
                                 input logic [15:0] expected_data);
    logic [15:0] data;
    host_read(address, data);
    check_value(test_name, {16'h0, data}, {16'h0, expected_data});
  endtask

  // Waits for the self-test to stop, then checks the LEDs above the heartbeat
  task automatic check_self_test_result(input string test_name, input logic [9:2] expected_leds);
    int cycles;
    cycles = 0;
    while (LEDR[3] && (cycles < SELF_TEST_TIMEOUT)) begin
      @(negedge clk);
      cycles++;
    end
    $display("  self-test stopped after %0d clocks", cycles);
    check_value(test_name, {24'h0, LEDR[9:2]}, {24'h0, expected_leds});
  endtask

  // Shortest SPI phases that the self-test makes, in clocks
  int  sclk_phase_cycles  = 0;
  int  shortest_sclk_phase = 1000;
  int  cs_high_cycles     = 0;
  int  shortest_cs_high   = 1000;
  int  since_sclk_rise    = 0;
  int  shortest_cs_hold   = 1000;
  int  sclk_rises         = 0;
  int  broken_words       = 0;
  bit  first_phase        = 1'b1;
  logic sclk_previous     = 1'b0;
  logic cs_n_previous     = 1'b1;

  always @(posedge clk) begin
    if (dut.rst_n && dut.self_test_mode_q) begin
      sclk_phase_cycles++;
      cs_high_cycles++;
      since_sclk_rise++;
      if (dut.test_sclk !== sclk_previous) begin
        if (!first_phase && (sclk_phase_cycles < shortest_sclk_phase))
          shortest_sclk_phase = sclk_phase_cycles;
        first_phase       = 1'b0;
        sclk_phase_cycles = 0;
        if (dut.test_sclk) begin
          since_sclk_rise = 0;
          sclk_rises++;
        end
      end
      if (cs_n_previous && !dut.test_cs_n) begin
        if (cs_high_cycles < shortest_cs_high) shortest_cs_high = cs_high_cycles;
        first_phase = 1'b1;
        sclk_rises  = 0;
      end
      if (!cs_n_previous && dut.test_cs_n) begin
        if (since_sclk_rise < shortest_cs_hold) shortest_cs_hold = since_sclk_rise;
        if (sclk_rises % 16 != 0) broken_words++;
        cs_high_cycles = 0;
      end
    end
    sclk_previous = dut.test_sclk;
    cs_n_previous = dut.test_cs_n;
  end

  realtime clock_1mhz_rise;
  realtime clock_1mhz_period;

  // The test script runs both halves at the same time, one with each plusarg. Without a plusarg,
  // every test runs
  initial begin
    if (!$test$plusargs("only_faults")) begin
      // Test 1: reset is held until the PLL has locked, and for the hold time after that
      $display("Test 1: reset after power-up");
      #500;
      check_value("no lock LED before the PLL locks", {31'h0, LEDR[0]}, 0);
      wait (LEDR[0]);
      repeat (RESET_HOLD_CYCLES - 4) @(negedge clk);
      check_value("reset still held", {31'h0, dut.rst_n}, 0);
      repeat (12) @(negedge clk);
      check_value("reset released", {31'h0, dut.rst_n}, 1);
      check_value("LEDs in header mode", {24'h0, LEDR[9:2]}, 0);

      // Test 2: an external host uses the chip through the header
      $display("Test 2: external SPI host on the header");
      host_write(16'h0000, 16'hC3A5);
      host_write(16'h00FF, 16'h0F1E);
      host_write(16'h0110, 16'h0209);
      check_host_read("memory word 0", 16'h0000, 16'hC3A5);
      check_host_read("memory word 255", 16'h00FF, 16'h0F1E);
      check_host_read("SM 0 CLKDIV", 16'h0110, 16'h0209);
      check_value("the self-test is held in reset",
                  {30'h0, dut.i_self_test.rst_n, dut.test_cs_n}, 1);

      // Test 3: the switches have no effect until the next reset
      $display("Test 3: switches are read only during reset");
      @(negedge clk);
      SW = 2'b11;
      repeat (20) @(negedge clk);
      check_value("still in header mode", {31'h0, LEDR[2]}, 0);
      check_host_read("the header still controls SPI", 16'h0000, 16'hC3A5);
      SW = 2'b00;

      // Test 4: every source of reset clears the registers and keeps the memory
      $display("Test 4: reset sources");
      KEY[0] = 1'b0;
      repeat (4) @(negedge clk);
      check_value("KEY0 resets the PLL", {31'h0, LEDR[0]}, 0);
      force dut.pll_locked = 1'b1;
      repeat (RESET_HOLD_CYCLES + 10) @(negedge clk);
      check_value("KEY0 asserts reset without the PLL", {31'h0, dut.rst_n}, 0);
      release dut.pll_locked;
      press_reset_key(2'b00);
      check_host_read("KEY0 clears CLKDIV", 16'h0110, 16'h0001);
      check_host_read("KEY0 keeps the memory", 16'h0000, 16'hC3A5);
      host_write(16'h0110, 16'h0209);
      header_rst_n = 1'b0;
      repeat (10) @(negedge clk);
      check_value("header pin asserts reset", {31'h0, dut.rst_n}, 0);
      header_rst_n = 1'bz;
      repeat (RESET_HOLD_CYCLES + 10) @(negedge clk);
      check_host_read("header pin clears CLKDIV", 16'h0110, 16'h0001);
      host_write(16'h0110, 16'h0209);
      dut.i_pll.lock_allowed = 1'b0;
      repeat (10) @(negedge clk);
      check_value("lost lock asserts reset", {31'h0, dut.rst_n}, 0);
      dut.i_pll.lock_allowed = 1'b1;
      repeat (RESET_HOLD_CYCLES + 10) @(negedge clk);
      check_host_read("lost lock clears CLKDIV", 16'h0110, 16'h0001);

      // Test 5: the other chip pins. The force replaces the state machines, which are not connected
      $display("Test 5: header pin map");
      header_ui  = 5'b10110;
      header_uio = 8'h3C;
      @(negedge clk);
      check_value("ui_in[7:3]", {27'h0, dut.i_chip.ui_in[7:3]}, 32'h16);
      check_value("uio_in", {24'h0, dut.i_chip.uio_in}, 32'h3C);
      header_drives_uio = 1'b0;
      @(negedge clk);
      check_value("uio floats while uio_oe is 0", {24'h0, GPIO_0[23:16]}, {24'h0, 8'hzz});
      force dut.uio_oe  = 8'b1010_0101;
      force dut.uio_out = 8'b1100_0110;
      force dut.uo_out  = 8'h96;
      @(negedge clk);
      check_value("uio drives only enabled pins", {24'h0, GPIO_0[23:16]}, {24'h0, 8'b1z0z_z1z0});
      check_value("uo_out", {24'h0, GPIO_0[15:8]}, 32'h96);
      release dut.uio_oe;
      release dut.uio_out;
      release dut.uo_out;
      header_drives_uio = 1'b1;

      // Test 6: the measurement clock is the chip clock divided by 60
      $display("Test 6: 1 MHz measurement clock");
      @(posedge GPIO_0[25]);
      clock_1mhz_rise = $realtime;
      @(posedge GPIO_0[25]);
      clock_1mhz_period = $realtime - clock_1mhz_rise;
      check_value("period in ps", 32'($rtoi(clock_1mhz_period * 1000.0 + 0.5)), 60 * 16666);

      // Test 7: the self-test passes on the unchanged chip, and obeys the SPI timing limits
      $display("Test 7: self-test on a working chip");
      press_reset_key(2'b10);
      check_value("LEDs while running", {24'h0, LEDR[9:2]}, 8'b0000_0011);
      check_self_test_result("pass LED", 8'b0000_0101);
      check_value("last step reached", {27'h0, dut.i_self_test.step_q}, 22);
      check_at_least("shortest SCLK phase in clocks", shortest_sclk_phase, 8);
      check_at_least("shortest CS_N high time in clocks", shortest_cs_high, 5);
      check_at_least("shortest CS_N hold time in clocks", shortest_cs_hold, 3);
      check_value("transfers with a broken word", broken_words, 0);
      check_value("memory word 1 after the test",
                  {16'h0, dut.i_chip.i_imem0.i_SRAM_1P_behavioral.memory[1]}, 32'h01FE);
    end

    if (!$test$plusargs("skip_faults")) begin
      // Test 8: the switch that inverts MISO makes the self-test fail at once
      $display("Test 8: self-test with injected MISO errors");
      press_reset_key(2'b11);
      check_self_test_result("fail LED, group 1", 8'b0001_1001);

      // Test 9: one fault for each group of checks
      $display("Test 9: self-test finds faults in the chip");
      force dut.i_chip.mem3_dout[15] = 1'b0;
      press_reset_key(2'b10);
      check_self_test_result("stuck read data bit of SM 3, group 1", 8'b0001_1001);
      release dut.i_chip.mem3_dout[15];
      force dut.i_chip.i_host_regs.rxf_empty = 4'b0111;
      press_reset_key(2'b10);
      check_self_test_result("wrong FSTAT reset value, group 2", 8'b0010_1001);
      release dut.i_chip.i_host_regs.rxf_empty;
      force dut.i_chip.i_host_regs.sm_enable = 4'b0001;
      press_reset_key(2'b10);
      check_self_test_result("wrong CTRL, the first word of a read, group 2", 8'b0010_1001);
      release dut.i_chip.i_host_regs.sm_enable;
      force dut.i_chip.i_host_regs.sm_in_base = {5'd22, 5'd22, 5'd21, 5'd20};
      press_reset_key(2'b10);
      check_self_test_result("wrong SM 3 configuration, group 3", 8'b0011_1001);
      release dut.i_chip.i_host_regs.sm_in_base;
      force dut.i_chip.i_host_regs.txf_overflow = 4'b0000;
      press_reset_key(2'b10);
      check_self_test_result("missing overflow flag, group 4", 8'b0100_1001);
      release dut.i_chip.i_host_regs.txf_overflow;
    end

    if (errors == 0) $display("PASS: de1_soc_top_tb, all checks passed");
    else $display("FAIL: de1_soc_top_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
