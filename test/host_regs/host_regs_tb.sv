/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for host_regs. It plays the bootloader and the four state machines
module host_regs_tb;

  // 60 MHz clk, rounded so that each half period is a whole number of 1 ps steps
  localparam realtime CLK_PERIOD_NS = 16.666;
  localparam int FIFO_DEPTH    = 4;

  localparam logic [7:0] ADDR_CTRL      = 8'h00;
  localparam logic [7:0] ADDR_FSTAT     = 8'h01;
  localparam logic [3:0] OFFSET_CLKDIV  = 4'h0;
  localparam logic [3:0] OFFSET_WRAP    = 4'h1;
  localparam logic [3:0] OFFSET_SIDESET = 4'h2;
  localparam logic [3:0] OFFSET_OUT     = 4'h3;
  localparam logic [3:0] OFFSET_IN      = 4'h4;
  localparam logic [3:0] OFFSET_STATUS  = 4'h5;
  localparam logic [3:0] OFFSET_TXF     = 4'h8;
  localparam logic [3:0] OFFSET_RXF     = 4'h9;

  logic             clk;
  logic             rst_n;
  logic [7:0]       reg_addr;
  logic             reg_wen;
  logic [15:0]      reg_wdata;
  logic             reg_load;
  logic             reg_sent;
  logic [15:0]      reg_rdata;
  logic             reg_addr_hold;
  logic [3:0]       sm_enable;
  logic [3:0]       sm_rst_n;
  logic [3:0][15:0] sm_clkdiv;
  logic [3:0][4:0]  sm_wrap_bottom;
  logic [3:0][4:0]  sm_wrap_top;
  logic [3:0][4:0]  sm_sideset_base;
  logic [3:0][2:0]  sm_sideset_count;
  logic [3:0]       sm_sideset_opt;
  logic [3:0][4:0]  sm_out_base;
  logic [3:0][3:0]  sm_out_count;
  logic [3:0]       sm_out_shift_right;
  logic [3:0][4:0]  sm_in_base;
  logic [3:0]       sm_in_shift_right;
  logic [3:0][4:0]  sm_pc;
  logic [3:0]       sm_stalled;
  logic [3:0]       sm_unsupported;
  logic [3:0][7:0]  txf_data;
  logic [3:0]       txf_empty;
  logic [3:0]       txf_pop;
  logic [3:0][7:0]  rxf_data;
  logic [3:0]       rxf_push;
  logic [3:0]       rxf_full;

  int errors = 0;

  // The value every address must read, updated by the tests
  logic [15:0] expected_registers [256];

  host_regs host_regs_instance (.*);

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  function automatic logic [7:0] sm_addr(input int sm, input logic [3:0] offset);
    return 8'(16 * (sm + 1)) + 8'(offset);
  endfunction

  function automatic logic is_sm_address(input int address);
    return (address >= 16) && (address < 80);
  endfunction

  // Bits that a configuration register stores
  function automatic logic [15:0] stored_bits(input logic [3:0] offset);
    case (offset)
      OFFSET_CLKDIV:  return 16'hFFFF;
      OFFSET_WRAP:    return 16'h1F1F;
      OFFSET_SIDESET: return 16'h171F;
      OFFSET_OUT:     return 16'h1F1F;
      OFFSET_IN:      return 16'h101F;
      default:        return 16'h0000;
    endcase
  endfunction

  task automatic check_value(input string test_name, input logic [15:0] actual,
                             input logic [15:0] expected);
    if (actual !== expected) begin
      $display("  FAIL %s: got %h, expected %h", test_name, actual, expected);
      errors++;
    end else begin
      $display("  pass %s: got %h", test_name, actual);
    end
  endtask

  // Reads all 256 addresses without marking any word as sent, so no FIFO changes
  task automatic check_all_registers(input string test_name);
    int          mismatches;
    logic [7:0]  first_address;
    logic [15:0] first_value;
    mismatches = 0;
    for (int address = 0; address < 256; address++) begin
      @(negedge clk);
      reg_addr = 8'(address);
      @(posedge clk);
      if (reg_rdata !== expected_registers[address]) begin
        if (mismatches == 0) begin
          first_address = 8'(address);
          first_value   = reg_rdata;
        end
        mismatches++;
      end
    end
    if (mismatches != 0) begin
      $display("  FAIL %s: %0d of 256 addresses differ, first %h reads %h, expected %h", test_name,
               mismatches, first_address, first_value, expected_registers[first_address]);
      errors++;
    end else begin
      $display("  pass %s: all 256 addresses read their expected value", test_name);
    end
    @(negedge clk);
  endtask

  // Compares the configuration outputs of one state machine with its expected registers
  task automatic check_config_outputs(input string test_name, input int sm);
    logic [79:0] actual;
    logic [79:0] expected;
    actual = {sm_clkdiv[sm],
              3'b0, sm_wrap_top[sm], 3'b0, sm_wrap_bottom[sm],
              3'b0, sm_sideset_opt[sm], 1'b0, sm_sideset_count[sm], 3'b0, sm_sideset_base[sm],
              3'b0, sm_out_shift_right[sm], sm_out_count[sm], 3'b0, sm_out_base[sm],
              3'b0, sm_in_shift_right[sm], 4'b0, 3'b0, sm_in_base[sm]};
    expected = {expected_registers[sm_addr(sm, OFFSET_CLKDIV)],
                expected_registers[sm_addr(sm, OFFSET_WRAP)],
                expected_registers[sm_addr(sm, OFFSET_SIDESET)],
                expected_registers[sm_addr(sm, OFFSET_OUT)],
                expected_registers[sm_addr(sm, OFFSET_IN)]};
    if (actual !== expected) begin
      $display("  FAIL %s, SM %0d: got %h, expected %h", test_name, sm, actual, expected);
      errors++;
    end else begin
      $display("  pass %s, SM %0d: got %h", test_name, sm, actual);
    end
  endtask

  task automatic set_reset_values();
    for (int address = 0; address < 256; address++) expected_registers[address] = 16'h0000;
    expected_registers[ADDR_FSTAT] = 16'hF0F0;
    for (int sm = 0; sm < 4; sm++) begin
      expected_registers[sm_addr(sm, OFFSET_CLKDIV)] = 16'h0001;
      expected_registers[sm_addr(sm, OFFSET_WRAP)]   = 16'h1F00;
      expected_registers[sm_addr(sm, OFFSET_OUT)]    = 16'h1000;
      expected_registers[sm_addr(sm, OFFSET_IN)]     = 16'h1000;
    end
  endtask

  // Inputs change on the falling edge, so each rising edge samples stable values
  task automatic reset();
    @(negedge clk);
    rst_n          = 1'b0;
    reg_addr       = 8'h00;
    reg_wen        = 1'b0;
    reg_wdata      = 16'h0000;
    reg_load       = 1'b0;
    reg_sent       = 1'b0;
    sm_pc          = '0;
    sm_stalled     = '0;
    sm_unsupported = '0;
    txf_pop        = '0;
    rxf_data       = '0;
    rxf_push       = '0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    set_reset_values();
  endtask

  task automatic write_register(input logic [7:0] address, input logic [15:0] value);
    @(negedge clk);
    reg_addr  = address;
    reg_wdata = value;
    reg_wen   = 1'b1;
    @(negedge clk);
    reg_wen = 1'b0;
  endtask

  // Loads one word for the host, as the bootloader does at the start of an SPI word
  task automatic load_word(input logic [7:0] address, output logic [15:0] value);
    @(negedge clk);
    reg_addr = address;
    reg_load = 1'b1;
    @(posedge clk);
    value = reg_rdata;
    @(negedge clk);
    reg_load = 1'b0;
  endtask

  // Reports that the host has received all 16 bits of the loaded word
  task automatic finish_word();
    @(negedge clk);
    reg_sent = 1'b1;
    @(negedge clk);
    reg_sent = 1'b0;
  endtask

  task automatic check_read(input string test_name, input logic [7:0] address,
                            input logic [15:0] expected);
    logic [15:0] value;
    load_word(address, value);
    finish_word();
    check_value(test_name, value, expected);
  endtask

  task automatic push_received_byte(input int sm, input logic [7:0] value);
    @(negedge clk);
    rxf_data[sm] = value;
    rxf_push[sm] = 1'b1;
    @(negedge clk);
    rxf_push[sm] = 1'b0;
  endtask

  task automatic check_transmit_byte(input string test_name, input int sm,
                                     input logic [7:0] expected);
    @(negedge clk);
    txf_pop[sm] = 1'b1;
    @(posedge clk);
    check_value(test_name, {7'b0, txf_empty[sm], txf_data[sm]}, {8'h00, expected});
    @(negedge clk);
    txf_pop[sm] = 1'b0;
  endtask

  initial begin
    logic [15:0] value;

    // Test 1, register map: every address reads its reset value
    $display("Test 1: register map, reset values");
    reset();
    @(posedge clk);
    check_value("resets are released on the first clock", {12'b0, sm_rst_n}, 16'h000F);
    check_all_registers("reset values");
    for (int sm = 0; sm < 4; sm++) check_config_outputs("reset configuration", sm);
    check_value("no state machine is enabled", {12'b0, sm_enable}, 16'h0000);

    // Test 2, configuration: each register stores its own bits and changes no other register
    $display("Test 2: configuration, write and read back");
    reset();
    for (int sm = 0; sm < 4; sm++) begin
      for (int offset = 0; offset < 5; offset++) begin
        write_register(sm_addr(sm, 4'(offset)), 16'hFFFF);
        expected_registers[sm_addr(sm, 4'(offset))] = stored_bits(4'(offset));
        check_all_registers($sformatf("ones in SM %0d offset %0d", sm, offset));
        value = 16'($urandom);
        write_register(sm_addr(sm, 4'(offset)), value);
        expected_registers[sm_addr(sm, 4'(offset))] = value & stored_bits(4'(offset));
      end
    end
    check_all_registers("random values in all 20 registers");
    for (int sm = 0; sm < 4; sm++) check_config_outputs("random configuration", sm);

    // Test 3, configuration: writes to an enabled state machine are ignored, for that one only
    $display("Test 3: configuration, writes while enabled");
    for (int enabled_sm = 0; enabled_sm < 4; enabled_sm++) begin
      reset();
      write_register(ADDR_CTRL, 16'(1 << enabled_sm));
      expected_registers[ADDR_CTRL] = 16'(1 << enabled_sm);
      for (int sm = 0; sm < 4; sm++) begin
        for (int offset = 0; offset < 5; offset++) begin
          write_register(sm_addr(sm, 4'(offset)), 16'h0A0A);
          if (sm != enabled_sm) begin
            expected_registers[sm_addr(sm, 4'(offset))] = 16'h0A0A & stored_bits(4'(offset));
          end
        end
      end
      check_all_registers($sformatf("only SM %0d is enabled", enabled_sm));
    end
    write_register(ADDR_CTRL, 16'h0000);
    write_register(sm_addr(3, OFFSET_CLKDIV), 16'h1234);
    check_read("SM 3 accepts writes after it is disabled", sm_addr(3, OFFSET_CLKDIV), 16'h1234);

    // Test 4, register control: enable bits change together on the clock of the write
    $display("Test 4: register control, enable and restart");
    reset();
    @(negedge clk);
    reg_addr  = ADDR_CTRL;
    reg_wdata = 16'hFF0B;
    reg_wen   = 1'b1;
    @(posedge clk);
    check_value("enable bits before the write", {12'b0, sm_enable}, 16'h0000);
    @(negedge clk);
    reg_wdata = 16'h006B;
    @(posedge clk);
    check_value("enable bits one clock later", {12'b0, sm_enable}, 16'h000B);
    check_value("CTRL[15:8] restarts nothing", {12'b0, sm_rst_n}, 16'h000F);
    @(negedge clk);
    reg_wen = 1'b0;
    @(posedge clk);
    check_value("SM 1 and SM 2 restart", {12'b0, sm_rst_n}, 16'h0009);
    check_value("restart bits read 0", reg_rdata, 16'h000B);
    @(posedge clk);
    check_value("restart lasts one clock", {12'b0, sm_rst_n}, 16'h000F);
    check_value("restart keeps the enable bits", {12'b0, sm_enable}, 16'h000B);

    // Test 5, TX FIFO: order, full, overflow, empty, and separation between state machines
    $display("Test 5: TX FIFO");
    for (int sm = 0; sm < 4; sm++) begin
      reset();
      for (int entry = 0; entry < FIFO_DEPTH; entry++) begin
        write_register(sm_addr(sm, OFFSET_TXF), 16'hFF00 | 16'(8'hA0 + entry));
        if (entry == 0) begin
          check_read($sformatf("SM %0d TX not empty", sm), ADDR_FSTAT,
                     16'hF0F0 & ~(16'h0010 << sm));
        end
      end
      expected_registers[ADDR_FSTAT] = (16'hF0F0 & ~(16'h0010 << sm)) | (16'h0001 << sm);
      check_all_registers($sformatf("SM %0d TX full, no overflow", sm));
      write_register(sm_addr(sm, OFFSET_TXF), 16'h00EE);
      expected_registers[sm_addr(sm, OFFSET_STATUS)] = 16'h0400;
      check_all_registers($sformatf("SM %0d TX overflow", sm));
      for (int entry = 0; entry < FIFO_DEPTH; entry++) begin
        check_transmit_byte($sformatf("SM %0d byte %0d", sm, entry), sm, 8'hA0 + 8'(entry));
      end
      @(negedge clk);
      check_value("TX empty after the last byte", {12'b0, txf_empty}, 16'h000F);
    end

    // Test 6, TX FIFO: a write to a full FIFO is kept when the state machine pops on that clock
    $display("Test 6: TX FIFO, push and pop on the same clock while full");
    reset();
    for (int entry = 0; entry < FIFO_DEPTH; entry++) begin
      write_register(sm_addr(1, OFFSET_TXF), 16'(entry));
    end
    @(negedge clk);
    reg_addr   = sm_addr(1, OFFSET_TXF);
    reg_wdata  = 16'h0077;
    reg_wen    = 1'b1;
    txf_pop[1] = 1'b1;
    @(negedge clk);
    reg_wen    = 1'b0;
    txf_pop[1] = 1'b0;
    check_read("no overflow", sm_addr(1, OFFSET_STATUS), 16'h0000);
    for (int entry = 1; entry < FIFO_DEPTH; entry++) begin
      check_transmit_byte($sformatf("byte %0d", entry), 1, 8'(entry));
    end
    check_transmit_byte("byte written while full", 1, 8'h77);

    // Test 7, RX FIFO: order, full, empty, and separation between state machines
    $display("Test 7: RX FIFO");
    for (int sm = 0; sm < 4; sm++) begin
      reset();
      check_read($sformatf("SM %0d empty RX", sm), sm_addr(sm, OFFSET_RXF), 16'h0000);
      for (int entry = 0; entry < FIFO_DEPTH; entry++) begin
        check_value("RX not full yet", {12'b0, rxf_full}, 16'h0000);
        push_received_byte(sm, 8'hC0 + 8'(entry));
      end
      check_value("RX full reaches the state machine", {12'b0, rxf_full}, 16'(1 << sm));
      expected_registers[ADDR_FSTAT] = (16'hF0F0 & ~(16'h1000 << sm)) | (16'h0100 << sm);
      expected_registers[sm_addr(sm, OFFSET_RXF)] = 16'h80C0;
      check_all_registers($sformatf("SM %0d RX full", sm));
      for (int entry = 0; entry < FIFO_DEPTH; entry++) begin
        check_read($sformatf("SM %0d byte %0d", sm, entry), sm_addr(sm, OFFSET_RXF),
                   16'h80C0 + 16'(entry));
      end
      check_read("read past the last byte", sm_addr(sm, OFFSET_RXF), 16'h0000);
    end

    // Test 8, RX FIFO: a byte leaves the FIFO only after its whole word has been sent
    $display("Test 8: RX FIFO, interrupted and invalid words");
    reset();
    push_received_byte(2, 8'h00);
    load_word(sm_addr(2, OFFSET_RXF), value);
    check_value("a zero byte is valid", value, 16'h8000);
    check_read("the interrupted word is sent again", sm_addr(2, OFFSET_RXF), 16'h8000);
    load_word(sm_addr(2, OFFSET_RXF), value);
    check_value("the FIFO is now empty", value, 16'h0000);
    push_received_byte(2, 8'h5A);
    finish_word();
    check_read("a byte that arrives during an invalid word stays", sm_addr(2, OFFSET_RXF),
               16'h805A);

    // A word loaded from another address must not remove a byte
    push_received_byte(2, 8'h66);
    load_word(sm_addr(2, OFFSET_STATUS), value);
    @(negedge clk);
    reg_addr = sm_addr(2, OFFSET_RXF);
    finish_word();
    check_read("a status read removes no byte", sm_addr(2, OFFSET_RXF), 16'h8066);
    push_received_byte(2, 8'h67);
    load_word(sm_addr(1, OFFSET_RXF), value);
    finish_word();
    check_read("reading RX of SM 1 removes nothing from SM 2", sm_addr(2, OFFSET_RXF), 16'h8067);

    // Test 9, register control: restart empties both FIFOs of one state machine only
    $display("Test 9: register control, restart with data in every FIFO");
    for (int sm = 0; sm < 4; sm++) begin
      reset();
      for (int other = 0; other < 4; other++) begin
        write_register(sm_addr(other, OFFSET_CLKDIV), 16'h0100 + 16'(other));
        expected_registers[sm_addr(other, OFFSET_CLKDIV)] = 16'h0100 + 16'(other);
        for (int entry = 0; entry < FIFO_DEPTH + 1; entry++) begin
          write_register(sm_addr(other, OFFSET_TXF), 16'h0011);
        end
        push_received_byte(other, 8'h22);
        if (other != sm) begin
          expected_registers[sm_addr(other, OFFSET_STATUS)] = 16'h0400;
          expected_registers[sm_addr(other, OFFSET_RXF)]    = 16'h8022;
        end
      end
      write_register(ADDR_CTRL, 16'(1 << (sm + 4)));
      expected_registers[ADDR_FSTAT] = (16'h1010 << sm) | (16'h000F & ~(16'h0001 << sm));
      check_all_registers($sformatf("restart SM %0d", sm));
    end

    // Test 10, status: each input reaches its own bit, and the FIFO addresses hold the address
    $display("Test 10: status and address hold");
    reset();
    for (int sm = 0; sm < 4; sm++) begin
      sm_pc             = '0;
      sm_pc[sm]         = 5'h15;
      sm_stalled        = 4'(1 << sm);
      sm_unsupported    = '0;
      check_read($sformatf("SM %0d PC and stalled", sm), sm_addr(sm, OFFSET_STATUS), 16'h0115);
      sm_stalled        = '0;
      sm_unsupported    = 4'(1 << sm);
      check_read($sformatf("SM %0d PC and unsupported", sm), sm_addr(sm, OFFSET_STATUS),
                 16'h0215);
      check_read("the next SM is not affected", sm_addr((sm + 1) % 4, OFFSET_STATUS), 16'h0000);
    end
    begin
      int hold_errors;
      hold_errors = 0;
      for (int address = 0; address < 256; address++) begin
        @(negedge clk);
        reg_addr = 8'(address);
        @(posedge clk);
        if (reg_addr_hold !== (is_sm_address(address) &&
                               (address % 16 == 8 || address % 16 == 9))) hold_errors++;
      end
      check_value("addresses with a wrong hold flag", 16'(hold_errors), 16'h0000);
    end

    // Test 11, register map: writes to read-only and unused addresses change nothing
    $display("Test 11: register map, read-only and unused addresses");
    reset();
    for (int address = 1; address < 256; address++) begin
      if (!(is_sm_address(address) && (address % 16 < 5 || address % 16 == 8))) begin
        write_register(8'(address), 16'hFFFF);
      end
    end
    check_all_registers("after writes to every other address");
    check_value("no state machine was enabled", {12'b0, sm_enable}, 16'h0000);

    // Test 12, register control: reset during use restores every register and empties the FIFOs
    $display("Test 12: register control, reset during use");
    reset();
    for (int sm = 0; sm < 4; sm++) begin
      for (int offset = 0; offset < 5; offset++) begin
        write_register(sm_addr(sm, 4'(offset)), 16'h0E0E);
      end
      write_register(sm_addr(sm, OFFSET_TXF), 16'h0033);
      push_received_byte(sm, 8'h44);
    end
    write_register(ADDR_CTRL, 16'h000F);
    load_word(sm_addr(0, OFFSET_RXF), value);
    @(negedge clk);
    rst_n = 1'b0;
    @(posedge clk);
    check_value("state machines are held in reset", {12'b0, sm_rst_n}, 16'h0000);
    @(negedge clk);
    rst_n = 1'b1;
    set_reset_values();
    check_all_registers("reset during use");
    check_value("reset disables every state machine", {12'b0, sm_enable}, 16'h0000);
    push_received_byte(0, 8'h45);
    @(negedge clk);
    reg_addr = sm_addr(0, OFFSET_RXF);
    finish_word();
    check_read("a word loaded before reset removes no byte", sm_addr(0, OFFSET_RXF), 16'h8045);

    if (errors == 0) $display("PASS: host_regs_tb, all checks passed");
    else $display("FAIL: host_regs_tb, %0d check(s) failed", errors);
    $finish;
  end

  initial begin
    #5ms;
    $display("FAIL: host_regs_tb, the simulation did not finish");
    $finish;
  end

endmodule

`default_nettype wire
