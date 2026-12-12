/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for crc_unit with the low-speed USB CRC5 and CRC16, the classic CAN
// CRC15, and the Ethernet CRC32
module crc_unit_tb;

  // 60 MHz clk. The period is rounded to 16.666 ns so that each half period is a whole number of
  // the 1 ps time steps
  localparam realtime CLK_PERIOD_NS = 16.666;

  // The CRC catalogue check message. The first character sits in the top byte
  localparam int                              MSG_LENGTH_BYTES = 9;
  localparam logic [8*MSG_LENGTH_BYTES-1:0]   MSG              = "123456789";

  logic        clk;
  logic        rst_n;
  logic [4:0]  crc_width;
  logic [15:0] generator_poly;
  logic [15:0] crc_init_value;
  logic [15:0] expected_remainder;
  logic        crc_start;
  logic        bit_valid;
  logic        bit_in;
  logic        crc_ok;
  logic [15:0] crc_value;
  logic        crc32_ok;
  logic [31:0] crc32_value;

  int errors = 0;

  crc_unit crc_unit_instance (.*);

  // A second instance at 32 bits with the Ethernet FCS settings. It shares the bit inputs, so the
  // CRC32 tests use the same send tasks
  crc_unit #(.MAX_CRC_WIDTH(32)) crc32_instance (
      .*,
      .crc_width         (6'd32),
      .generator_poly    (32'h04C11DB7),
      .crc_init_value    (32'hFFFFFFFF),
      .expected_remainder(32'hC704DD7B),
      .crc_ok            (crc32_ok),
      .crc_value         (crc32_value)
  );

  initial clk = 1'b0;
  always #(CLK_PERIOD_NS / 2.0) clk = ~clk;

  function automatic logic [7:0] msg_byte(input int byte_index);
    return MSG[8*(MSG_LENGTH_BYTES-1-byte_index) +: 8];
  endfunction

  // Each check samples on the rising edge and reads the values from before that edge. The CRC
  // register is not a port, so the checks read it through the hierarchy
  task automatic check_crc_register(input string test_name, input logic [15:0] expected_crc);
    logic [15:0] crc;
    @(posedge clk);
    crc = crc_unit_instance.crc_q;
    if (crc !== expected_crc) begin
      $display("  FAIL %s: crc=%h, expected crc=%h", test_name, crc, expected_crc);
      errors++;
    end else begin
      $display("  pass %s: crc=%h", test_name, crc);
    end
  endtask

  // crc_ok is only meaningful at end of packet, so only end-of-packet checks test it
  task automatic check_crc_ok(input string test_name, input logic expected_crc_ok);
    @(posedge clk);
    if (crc_ok !== expected_crc_ok) begin
      $display("  FAIL %s: crc_ok=%b, expected crc_ok=%b", test_name, crc_ok, expected_crc_ok);
      errors++;
    end else begin
      $display("  pass %s: crc_ok=%b", test_name, crc_ok);
    end
  endtask

  task automatic check_crc_and_crc_ok(input string       test_name,
                       input logic [15:0] expected_crc,
                       input logic        expected_crc_ok);
    logic [15:0] crc;
    @(posedge clk);
    crc = crc_unit_instance.crc_q;
    if ((crc !== expected_crc) || (crc_ok !== expected_crc_ok)) begin
      $display("  FAIL %s: crc=%h crc_ok=%b, expected crc=%h crc_ok=%b",
               test_name, crc, crc_ok, expected_crc, expected_crc_ok);
      errors++;
    end else begin
      $display("  pass %s: crc=%h crc_ok=%b", test_name, crc, crc_ok);
    end
  endtask

  // Checks the 32-bit instance through its crc_value and crc_ok ports
  task automatic check_crc32_and_crc_ok(input string       test_name,
                                        input logic [31:0] expected_crc,
                                        input logic        expected_crc_ok);
    @(posedge clk);
    if ((crc32_value !== expected_crc) || (crc32_ok !== expected_crc_ok)) begin
      $display("  FAIL %s: crc=%h crc_ok=%b, expected crc=%h crc_ok=%b",
               test_name, crc32_value, crc32_ok, expected_crc, expected_crc_ok);
      errors++;
    end else begin
      $display("  pass %s: crc=%h crc_ok=%b", test_name, crc32_value, crc32_ok);
    end
  endtask

  task automatic check_crc32_ok(input string test_name, input logic expected_crc_ok);
    @(posedge clk);
    if (crc32_ok !== expected_crc_ok) begin
      $display("  FAIL %s: crc_ok=%b, expected crc_ok=%b", test_name, crc32_ok, expected_crc_ok);
      errors++;
    end else begin
      $display("  pass %s: crc_ok=%b", test_name, crc32_ok);
    end
  endtask

  function automatic logic [31:0] bit_reverse_32(input logic [31:0] value);
    for (int bit_index = 0; bit_index < 32; bit_index++) begin
      bit_reverse_32[bit_index] = value[31 - bit_index];
    end
  endfunction

  // Sends the Ethernet FCS for register value crc: its complement, bit 31 first
  task automatic send_fcs(input logic [31:0] crc);
    for (int bit_index = 31; bit_index >= 0; bit_index--) begin
      send_bit(~crc[bit_index]);
    end
  endtask

  // Inputs change on the falling edge, so each rising edge samples stable values.
  task automatic configure(input logic [4:0]  crc_width,
                           input logic [15:0] generator_poly,
                           input logic [15:0] crc_init_value,
                           input logic [15:0] expected_remainder);
    @(negedge clk);
    crc_unit_tb.crc_width          = crc_width;
    crc_unit_tb.generator_poly     = generator_poly;
    crc_unit_tb.crc_init_value     = crc_init_value;
    crc_unit_tb.expected_remainder = expected_remainder;
  endtask

  task automatic start_crc();
    @(negedge clk);
    crc_start = 1'b1;
    @(negedge clk);
    crc_start = 1'b0;
  endtask

  task automatic send_bit(input logic bit_in);
    @(negedge clk);
    crc_unit_tb.bit_in = bit_in;
    bit_valid          = 1'b1;
    @(negedge clk);
    bit_valid = 1'b0;
  endtask

  // Sends the low bit_count bits of value, least significant first, as USB sends every field
  task automatic send_field_lsb_first(input logic [15:0] value, input int bit_count);
    for (int bit_index = 0; bit_index < bit_count; bit_index++) begin
      send_bit(value[bit_index]);
    end
  endtask

  // Sends MSG and inverts the bit at flip_bit_index. A negative flip_bit_index flips no bit
  task automatic send_test_msg(input int flip_bit_index);
    logic [7:0] msg_data_byte;
    for (int byte_index = 0; byte_index < MSG_LENGTH_BYTES; byte_index++) begin
      msg_data_byte = msg_byte(byte_index);
      if (flip_bit_index >= 0 && flip_bit_index / 8 == byte_index) begin
        msg_data_byte[flip_bit_index % 8] = ~msg_data_byte[flip_bit_index % 8];
      end
      send_field_lsb_first(msg_data_byte, 8);
    end
  endtask

  // Sends a token's 7-bit address and then its 4-bit endpoint, and inverts the bit at
  // flip_bit_index. A negative flip_bit_index flips no bit
  task automatic send_token_fields(input logic [6:0] address,
                                   input logic [3:0] endpoint,
                                   input int         flip_bit_index);
    logic [10:0] token_fields;
    token_fields = {endpoint, address};
    if (flip_bit_index >= 0 && flip_bit_index < 11) begin
      token_fields[flip_bit_index] = ~token_fields[flip_bit_index];
    end
    send_field_lsb_first(token_fields, 11);
  endtask

  // Sends the low bit_count bits of value, most significant first, as CAN sends every field
  task automatic send_field_msb_first(input logic [63:0] value, input int bit_count);
    for (int bit_index = bit_count - 1; bit_index >= 0; bit_index--) begin
      send_bit(value[bit_index]);
    end
  endtask

  // Sends the 35 bits of a classic CAN standard data frame with two data bytes that its CRC15
  // covers: SOF, identifier, RTR, IDE, r0, DLC, and data. Inverts the bit at flip_bit_index,
  // counted in wire order from SOF. A negative flip_bit_index flips no bit
  task automatic send_can_frame_fields(input logic [10:0] identifier,
                                       input logic [15:0] data_bytes,
                                       input int          flip_bit_index);
    logic [34:0] frame_bits;
    frame_bits = {1'b0, identifier, 1'b0, 1'b0, 1'b0, 4'd2, data_bytes};
    if (flip_bit_index >= 0 && flip_bit_index < 35) begin
      frame_bits[34 - flip_bit_index] = ~frame_bits[34 - flip_bit_index];
    end
    send_field_msb_first(frame_bits, 35);
  endtask

  initial begin
    rst_n              = 1'b0;
    crc_start          = 1'b0;
    bit_valid          = 1'b0;
    bit_in             = 1'b0;
    crc_width          = 5'd16;
    generator_poly     = 16'h8005;
    crc_init_value     = 16'hFFFF;
    expected_remainder = 16'h800D;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 1, CRC16 USB: an error-free data packet is accepted. The sent CRC16 field is the
    // catalogue check value 0xB4C8, which is the bit-reversed complement of register 0xECD2
    $display("Test 1: CRC16 USB, error-free data packet is accepted");
    configure(5'd16, 16'h8005, 16'hFFFF, 16'h800D);  // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    check_crc_register("CRC16 crc_start loads crc_init_value", 16'hFFFF);
    send_test_msg(-1);
    check_crc_register("CRC16 over 123456789", 16'hECD2);
    // The CRC16 field the transmitter appends to this packet, sent one bit at a time from bit 0
    send_field_lsb_first(16'hB4C8, 16);
    check_crc_and_crc_ok("CRC16 expected remainder after the sent CRC", 16'h800D, 1'b1);

    // Test 2, CRC16 USB: the same data packet with bit 3 flipped is rejected
    $display("Test 2: CRC16 USB, data packet with one flipped bit is rejected");
    configure(5'd16, 16'h8005, 16'hFFFF, 16'h800D);  // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    send_test_msg(3);
    // The CRC16 field the transmitter appends to this packet, sent one bit at a time from bit 0
    send_field_lsb_first(16'hB4C8, 16);
    check_crc_ok("CRC16 with one flipped data bit", 1'b0);

    // Test 3, CRC5 USB: an error-free token with address 0x15 and endpoint 0xE is accepted
    $display("Test 3: CRC5 USB, error-free token is accepted");
    configure(5'd5, 16'h0005, 16'h001F, 16'h000C);   // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    check_crc_register("CRC5 crc_start loads crc_init_value", 16'h001F);
    send_token_fields(7'h15, 4'hE, -1);
    check_crc_register("CRC5 over the token fields", 16'h0008);
    // The CRC5 field the transmitter appends to this token, sent one bit at a time from bit 0
    send_field_lsb_first(16'h001D, 5);
    check_crc_and_crc_ok("CRC5 expected remainder after the sent CRC", 16'h000C, 1'b1);

    // Test 4, CRC5 USB: the same token with bit 2 flipped is rejected
    $display("Test 4: CRC5 USB, token with one flipped bit is rejected");
    configure(5'd5, 16'h0005, 16'h001F, 16'h000C);   // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    send_token_fields(7'h15, 4'hE, 2);
    // The CRC5 field the transmitter appends to this token, sent one bit at a time from bit 0
    send_field_lsb_first(16'h001D, 5);
    check_crc_ok("CRC5 with one flipped token bit", 1'b0);

    // Test 5, CRC15 classic CAN: an error-free data frame with identifier 0x123 and data bytes
    // 0x11 0x22 is accepted. CAN starts the register at 0 and does not invert the CRC, so the
    // residue is 0. 0x04B7 comes from a reference model that reproduces the catalogue value 0x059E
    $display("Test 5: CRC15 classic CAN, error-free data frame is accepted");
    configure(5'd15, 16'h4599, 16'h0000, 16'h0000);  // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    check_crc_register("CRC15 crc_start loads crc_init_value", 16'h0000);
    send_can_frame_fields(11'h123, 16'h1122, -1);
    check_crc_register("CRC15 over the frame fields", 16'h04B7);
    // The CRC15 field the transmitter appends to this frame, sent one bit at a time from bit 14
    send_field_msb_first(16'h04B7, 15);
    check_crc_and_crc_ok("CRC15 expected remainder after the sent CRC", 16'h0000, 1'b1);

    // Test 6, CRC15 classic CAN: the same data frame with bit 5 flipped is rejected
    $display("Test 6: CRC15 classic CAN, data frame with one flipped bit is rejected");
    configure(5'd15, 16'h4599, 16'h0000, 16'h0000);  // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    send_can_frame_fields(11'h123, 16'h1122, 5);
    // The CRC15 field the transmitter appends to this frame, sent one bit at a time from bit 14
    send_field_msb_first(16'h04B7, 15);
    check_crc_ok("CRC15 with one flipped frame bit", 1'b0);

    // Test 7, register control with CRC16 USB settings: the register holds while bit_valid is low.
    // From 0xFFFF a 1 bit does not XOR the generator polynomial, so the register shifts to 0xFFFE
    $display("Test 7: register control, register holds while bit_valid is low");
    configure(5'd16, 16'h8005, 16'hFFFF, 16'h800D);  // crc_width, generator_poly, crc_init_value, expected_remainder
    start_crc();
    send_bit(1'b1);
    check_crc_register("one valid bit shifts the register", 16'hFFFE);
    // bit_valid stays low and bit_in stays 1 for 3 cycles, so any shift would change the register
    repeat (3) @(negedge clk);
    check_crc_register("register holds while bit_valid is low", 16'hFFFE);

    // Test 8, register control: with crc_start and bit_valid high together, the register reloads
    // 0xFFFF instead of shifting. Starts from the 0xFFFE that test 7 leaves
    $display("Test 8: register control, crc_start takes priority over bit_valid");
    @(negedge clk);
    crc_start = 1'b1;
    bit_valid = 1'b1;
    bit_in    = 1'b1;
    @(negedge clk);
    crc_start      = 1'b0;
    bit_valid      = 1'b0;
    check_crc_register("crc_start takes priority over bit_valid", 16'hFFFF);

    // Test 9, register control: reset during use clears the register
    $display("Test 9: register control, reset during use clears the register");
    send_bit(1'b0);
    @(negedge clk);
    rst_n = 1'b0;
    @(posedge clk);
    check_crc_register("reset during use clears the register", 16'h0000);
    @(negedge clk);
    rst_n = 1'b1;

    // Test 10, CRC32 Ethernet: the check message, sent LSB first, leaves the register whose
    // complement, bit-reversed, is the published CRC-32 check value 0xCBF43926
    $display("Test 10: CRC32 Ethernet, check message gives the published check value");
    start_crc();
    send_test_msg(-1);
    check_crc32_and_crc_ok("register after the check message", ~bit_reverse_32(32'hCBF43926),
                           1'b0);

    // Test 11, CRC32 Ethernet: the check message followed by its FCS leaves the residue
    $display("Test 11: CRC32 Ethernet, message and FCS leave the residue 0xC704DD7B");
    start_crc();
    send_test_msg(-1);
    send_fcs(~bit_reverse_32(32'hCBF43926));
    check_crc32_and_crc_ok("residue after the FCS", 32'hC704DD7B, 1'b1);

    // Test 12, CRC32 Ethernet: the message with bit 20 flipped and the original FCS is rejected
    $display("Test 12: CRC32 Ethernet, message with one flipped bit is rejected");
    start_crc();
    send_test_msg(20);
    send_fcs(~bit_reverse_32(32'hCBF43926));
    check_crc32_ok("message with one flipped bit", 1'b0);

    if (errors == 0) $display("PASS: crc_unit_tb, all checks passed");
    else $display("FAIL: crc_unit_tb, %0d check(s) failed", errors);
    $finish;
  end

endmodule

`default_nettype wire
