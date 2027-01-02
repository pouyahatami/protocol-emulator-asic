/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for sm_slot with the IHP SRAM model from the PDK
module sm_slot_tb;

  localparam int CLK_PERIOD_NS = 20;

  // The program writes an incrementing 5-bit side-set value to pins 9 to 13, one per instruction,
  // so the pins show which instruction executed. Each word is jmp to the next address, side value
  localparam int PROGRAM_LENGTH = 32;

  logic        clk;
  logic        rst_n;
  logic        enable;
  logic [15:0] clkdiv;
  logic [4:0]  wrap_top;
  logic [4:0]  wrap_bottom;
  logic [2:0]  sideset_count;
  logic        sideset_opt;
  logic [4:0]  sideset_base;
  logic [4:0]  out_base;
  logic [3:0]  out_count;
  logic        shift_right;
  logic [4:0]  in_base;
  logic        in_shift_right;
  logic        host_men;
  logic        host_wen;
  logic        host_ren;
  logic [5:0]  host_addr;
  logic [15:0] host_dout;
  logic        sram_men;
  logic        sram_wen;
  logic        sram_ren;
  logic [5:0]  sram_addr;
  logic [15:0] sram_dout;
  logic [15:0] sram_din;
  logic [7:0]  txf_data;
  logic        txf_empty;
  logic        txf_pop;
  logic [7:0]  rxf_data;
  logic        rxf_push;
  logic        rxf_full;
  logic [23:0] pins_in;
  logic [23:0] pins_out;
  logic [23:0] pins_oe;
  logic        stalled;
  logic [4:0]  pc;
  logic        unsupported;

  int errors;

  sm_slot sm_slot_instance (.*);

  RM_IHPSG13_1P_64x16_c2 sram_instance (
      .A_CLK (clk),
      .A_MEN (sram_men),
      .A_WEN (sram_wen),
      .A_REN (sram_ren),
      .A_ADDR(sram_addr),
      .A_DIN (sram_din),
      .A_DLY (1'b1),
      .A_DOUT(sram_dout)
  );

  initial begin
    clk = 1'b0;
    forever #(CLK_PERIOD_NS / 2) clk = ~clk;
  end

  task automatic check(input string check_name, input int actual, input int expected);
    if (actual === expected) begin
      $display("  pass: %s = %0d", check_name, actual);
    end else begin
      errors++;
      $display("  FAIL: %s = %0d, expected %0d", check_name, actual, expected);
    end
  endtask

  // jmp to the next address with a side-set value that differs from the address
  function automatic logic [15:0] program_word(input int address);
    logic [4:0] next_address;
    logic [4:0] side_value;
    next_address = 5'(address + 1);
    side_value   = ~5'(address);
    return {3'b000, side_value, 3'b000, next_address};
  endfunction

  task automatic host_write(input logic [5:0] address, input logic [15:0] data);
    @(negedge clk);
    host_men  = 1'b1;
    host_wen  = 1'b1;
    host_addr = address;
    sram_din  = data;
    @(negedge clk);
    host_men = 1'b0;
    host_wen = 1'b0;
  endtask

  task automatic host_read(input logic [5:0] address, output logic [15:0] data);
    @(negedge clk);
    host_men  = 1'b1;
    host_ren  = 1'b1;
    host_addr = address;
    @(negedge clk);
    host_men = 1'b0;
    host_ren = 1'b0;
    @(posedge clk);
    data = host_dout;
  endtask

  // Leaves the slot disabled with PC 0 and the pins at 1
  task automatic reset_slot();
    @(negedge clk);
    enable = 1'b0;
    rst_n  = 1'b0;
    @(negedge clk);
    rst_n = 1'b1;
  endtask

  // Counts the clocks from the enable change to the first write of the pins, then checks that
  // each of the next 40 instructions follows after exactly clocks_per_tick clocks
  task automatic check_run(input logic [15:0] divider, input int clocks_per_tick,
                           input logic with_restart);
    int first_change;
    int mismatches;
    reset_slot();
    clkdiv = divider;
    // Runs into the program and stops, so that a restart has a PC to clear
    if (with_restart) begin
      enable = 1'b1;
      repeat (10 * clocks_per_tick) @(negedge clk);
      enable = 1'b0;
      @(negedge clk);
      check("PC before the restart is not 0", int'(pc != 5'd0), 1);
      rst_n = 1'b0;
    end
    enable       = 1'b1;
    first_change = 0;
    do begin
      @(negedge clk);
      rst_n = 1'b1;
      first_change++;
    end while ((pc == 5'd0 || (with_restart && first_change == 1)) && first_change < 1000);
    check($sformatf("CLKDIV %0d, restart %0d: clocks to the first instruction", divider,
                    with_restart), first_change, clocks_per_tick + 1 + int'(with_restart));

    mismatches = 0;
    for (int instruction = 0; instruction < 40; instruction++) begin
      for (int clock_index = 0; clock_index < clocks_per_tick; clock_index++) begin
        if (pins_out[13:9] !== ~5'(instruction) || pc !== 5'(instruction + 1)) mismatches++;
        if (unsupported !== 1'b0) mismatches++;
        @(negedge clk);
      end
    end
    check("mismatched clocks in 40 instructions", mismatches, 0);
  endtask

  initial begin
    logic [15:0] read_data;
    int          mismatches;

    errors         = 0;
    rst_n          = 1'b0;
    enable         = 1'b0;
    clkdiv         = 16'd2;
    wrap_top       = 5'd31;
    wrap_bottom    = 5'd0;
    sideset_count  = 3'd5;
    sideset_opt    = 1'b0;
    sideset_base   = 5'd9;
    out_base       = 5'd0;
    out_count      = 4'd0;
    shift_right    = 1'b1;
    in_base        = 5'd0;
    in_shift_right = 1'b1;
    host_men       = 1'b0;
    host_wen       = 1'b0;
    host_ren       = 1'b0;
    host_addr      = 6'd0;
    sram_din       = 16'h0000;
    txf_data       = 8'h00;
    txf_empty      = 1'b1;
    rxf_full       = 1'b0;
    pins_in        = 24'h000000;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;

    // Test 1, host access: all 64 words are written and read back while the slot is disabled.
    // Words 32 to 63 hold an illegal instruction, so an SM that fetched them would be noticed
    $display("Test 1: host access while disabled");
    for (int address = 0; address < 64; address++) begin
      host_write(6'(address), address < PROGRAM_LENGTH ? program_word(address) : 16'hFFFF);
    end
    mismatches = 0;
    for (int address = 0; address < 64; address++) begin
      host_read(6'(address), read_data);
      if (read_data !== (address < PROGRAM_LENGTH ? program_word(address) : 16'hFFFF)) begin
        mismatches++;
      end
    end
    check("mismatched words", mismatches, 0);

    // The host bus is shared, so an access to another macro appears here with host_men low
    mismatches = 0;
    for (int combination = 0; combination < 8; combination++) begin
      @(negedge clk);
      {host_men, host_wen, host_ren} = 3'(combination);
      host_addr = 6'd40;
      sram_din  = 16'hFFFF;
      @(posedge clk);
      if ({sram_men, sram_wen, sram_ren} !== 3'(combination)) mismatches++;
    end
    @(negedge clk);
    host_men = 1'b0;
    host_wen = 1'b0;
    host_ren = 1'b0;
    check("mismatched macro enables", mismatches, 0);

    // Test 2, instruction fetch: the start and every tick are exact, for dividers around the limit.
    // The last word read by the host before a start is illegal and must never be decoded
    $display("Test 2: instruction fetch at each clock divider");
    host_read(6'd63, read_data);
    check_run(16'd0, 2, 1'b0);
    check_run(16'd1, 2, 1'b0);
    check_run(16'd2, 2, 1'b0);
    check_run(16'd3, 3, 1'b0);
    check_run(16'd258, 258, 1'b0);

    // Test 3, restart: the program starts again at address 0 and never uses the old PC
    $display("Test 3: restart and enable on the same clock");
    check_run(16'd1, 2, 1'b1);
    check_run(16'd5, 5, 1'b1);

    // Test 4, host access to a running program: writes and reads in every clock have no effect
    $display("Test 4: host access while enabled");
    reset_slot();
    clkdiv = 16'd2;
    enable = 1'b1;
    repeat (3) @(negedge clk);
    mismatches = 0;
    for (int clock_index = 0; clock_index < 200; clock_index++) begin
      host_men  = 1'b1;
      host_wen  = clock_index[0];
      host_ren  = !clock_index[0];
      host_addr = 6'(clock_index);
      sram_din  = 16'hFFFF;
      if (host_dout !== 16'h0000) mismatches++;
      if (pins_out[13:9] !== ~5'(clock_index / 2)) mismatches++;
      if (unsupported !== 1'b0) mismatches++;
      @(negedge clk);
    end
    host_men = 1'b0;
    host_wen = 1'b0;
    host_ren = 1'b0;
    check("mismatched clocks", mismatches, 0);
    reset_slot();
    mismatches = 0;
    for (int address = 0; address < PROGRAM_LENGTH; address++) begin
      host_read(6'(address), read_data);
      if (read_data !== program_word(address)) mismatches++;
    end
    check("words changed by the host", mismatches, 0);

    // Test 5, unsupported flag: an illegal instruction still reaches the status output
    $display("Test 5: illegal instruction");
    host_write(6'd2, 16'hFFFF);
    enable = 1'b1;
    repeat (12) @(negedge clk);
    check("unsupported", int'(unsupported), 1);
    check("PC", int'(pc), 2);

    if (errors == 0) $display("PASS: sm_slot_tb, all checks passed");
    else             $display("FAIL: sm_slot_tb, %0d checks failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
