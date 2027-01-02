/*
 * Copyright (c) 2026 Bruce Liu
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Formal wrapper for the whole pio_sm. The instruction word, FIFO flags, pins, and
// configuration are free on every cycle, apart from a small clkdiv. The properties cover the
// RX path through WAIT PIN, IN PINS, the ISR, and PUSH, and are listed in pio_sm_properties.md
module pio_sm_formal (
    input logic        clk,
    input logic        rst_n,
    input logic        enable,
    input logic [15:0] clkdiv,
    input logic [4:0]  wrap_top,
    input logic [4:0]  wrap_bottom,
    input logic [2:0]  sideset_count,
    input logic        sideset_opt,
    input logic [4:0]  sideset_base,
    input logic [4:0]  out_base,
    input logic [3:0]  out_count,
    input logic        shift_right,
    input logic [4:0]  in_base,
    input logic        in_shift_right,
    input logic [15:0] imem_data,
    input logic [7:0]  txf_data,
    input logic        txf_empty,
    input logic        rxf_full,
    input logic [23:0] pins_in
);

  logic [4:0]  imem_addr;
  logic        txf_pop;
  logic [7:0]  rxf_data;
  logic        rxf_push;
  logic [23:0] pins_out;
  logic [23:0] pins_oe;
  logic        stalled;
  logic [4:0]  pc;
  logic        unsupported;

  pio_sm dut (
      .clk           (clk),
      .rst_n         (rst_n),
      .enable        (enable),
      .clkdiv        (clkdiv),
      .wrap_top      (wrap_top),
      .wrap_bottom   (wrap_bottom),
      .sideset_count (sideset_count),
      .sideset_opt   (sideset_opt),
      .sideset_base  (sideset_base),
      .out_base      (out_base),
      .out_count     (out_count),
      .shift_right   (shift_right),
      .in_base       (in_base),
      .in_shift_right(in_shift_right),
      .imem_addr     (imem_addr),
      .imem_data     (imem_data),
      .txf_data      (txf_data),
      .txf_empty     (txf_empty),
      .txf_pop       (txf_pop),
      .rxf_data      (rxf_data),
      .rxf_push      (rxf_push),
      .rxf_full      (rxf_full),
      .pins_in       (pins_in),
      .pins_out      (pins_out),
      .pins_oe       (pins_oe),
      .stalled       (stalled),
      .pc            (pc),
      .unsupported   (unsupported)
  );

  localparam int NumPins = 24;

  // The only legal PUSH in v0 is a blocking PUSH with no IfFull, whatever the delay and
  // side-set bits hold
  logic f_legal_push;
  assign f_legal_push = (imem_data[15:13] == 3'b100) && (imem_data[7:0] == 8'h20);

  // Reference for IN PINS. Bit i is pin (in_base + i) mod 32, and pins 24 to 31 read 0
  logic [7:0] f_in_data;
  int         f_pin_index;

  always_comb begin
    f_in_data   = '0;
    f_pin_index = 0;
    for (int i = 0; i < 8; i++) begin
      f_pin_index  = (int'(in_base) + i) % 32;
      f_in_data[i] = (f_pin_index < NumPins) ? pins_in[f_pin_index] : 1'b0;
    end
  end

  // The only legal WAIT in v0 is WAIT PIN, with either polarity and any index
  logic f_legal_wait;
  logic f_wait_pol;
  int   f_wait_pin;
  logic f_wait_level;

  assign f_legal_wait = (imem_data[15:13] == 3'b001) && (imem_data[6:5] == 2'b01);
  assign f_wait_pol   = imem_data[7];
  assign f_wait_pin   = (int'(in_base) + int'(imem_data[4:0])) % 32;
  assign f_wait_level = (f_wait_pin < NumPins) ? pins_in[f_wait_pin] : 1'b0;

  logic f_wait_tick;
  assign f_wait_tick = enable && dut.tick && dut.on_instr && f_legal_wait;

  // ISR after a committed IN. The decoder only lets in_bits 1 to 8 commit. The 16-bit
  // intermediates keep a shift by 8 from wrapping
  logic [3:0]  f_in_count;
  logic [15:0] f_in_mask;
  logic [15:0] f_in_masked;
  logic [15:0] f_isr_wide;
  logic [7:0]  f_isr_after_in;

  assign f_in_count     = dut.in_bits[3:0];
  assign f_in_mask      = (16'd1 << f_in_count) - 16'd1;
  assign f_in_masked    = {8'd0, f_in_data} & f_in_mask;
  assign f_isr_wide     = in_shift_right
                        ? (({8'd0, rxf_data} >> f_in_count) | (f_in_masked << (4'd8 - f_in_count)))
                        : (({8'd0, rxf_data} << f_in_count) | f_in_masked);
  assign f_isr_after_in = f_isr_wide[7:0];

  logic f_past_valid = 1'b0;

  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
  end

  // A1: start in reset, so every register begins from its reset value
  a1_reset_at_power_up: assume property (@(posedge clk) f_past_valid || !rst_n);
  // A2: a small divider keeps the covers within the search depth. The RX properties do not
  // depend on the tick period
  a2_small_clkdiv: assume property (@(posedge clk) clkdiv <= 16'd3);

  // The open-source flow has no implication operator, so each "if A then B" is written !A || B

  p1_no_push_when_full: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(rxf_push && rxf_full));
  p2_push_only_from_legal_push: assert property (@(posedge clk) disable iff (!f_past_valid)
      !rxf_push || f_legal_push);
  p3_one_fifo_per_instruction: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(rxf_push && txf_pop));
  p4_push_clears_isr: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && rxf_push) || ((rxf_data == 8'd0) && (dut.isr_count == 4'd0)));
  p5_isr_holds_without_commit: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && !dut.commit)
      || ((rxf_data == $past(rxf_data)) && (dut.isr_count == $past(dut.isr_count))));
  p6_in_pins_shifts_isr: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && dut.commit && dut.is_in) || (rxf_data == $past(f_isr_after_in)));
  p7_full_push_stalls: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && enable && dut.tick && dut.on_instr && f_legal_push && rxf_full)
      || stalled);
  p8_push_when_space: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(rst_n && enable && dut.tick && dut.on_instr && f_legal_push && !rxf_full)
      || rxf_push);
  p9_wait_holds_on_mismatch: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(rst_n && f_wait_tick && (f_wait_level != f_wait_pol)) || !dut.commit);
  p10_wait_mismatch_stalls: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && f_wait_tick && (f_wait_level != f_wait_pol)) || stalled);
  p11_wait_commits_on_match: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(rst_n && f_wait_tick && (f_wait_level == f_wait_pol)) || dut.commit);
  p12_wait_writes_no_register: assert property (@(posedge clk) disable iff (!f_past_valid)
      !$past(rst_n && dut.commit && dut.is_wait)
      || ((rxf_data == $past(rxf_data)) && (dut.isr_count == $past(dut.isr_count))
          && (dut.osr == $past(dut.osr)) && (dut.osr_count == $past(dut.osr_count))
          && (dut.x == $past(dut.x)) && (dut.y == $past(dut.y))));
  p13_commit_only_legal_wait: assert property (@(posedge clk) disable iff (!f_past_valid)
      !(dut.commit && (imem_data[15:13] == 3'b001)) || f_legal_wait);

  // Cover statements: the solver must find a trace that reaches each one. A cover that cannot
  // be reached means the assumptions are too strict
  c1_push_nonzero_byte: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && rxf_push && (rxf_data != 8'd0));
  c2_push_stalled: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && stalled && f_legal_push);
  c3_push_after_stall: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && stalled && rxf_push);
  c4_in_window_crosses_missing_pins: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && dut.commit && dut.is_in && (dut.in_bits == 5'd8) && (in_base > 5'd16)
      && (f_in_data != 8'd0));
  c5_full_isr_pushed: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && rxf_push && (dut.isr_count == 4'd8));
  c6_wait_released_after_stall: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && stalled && f_legal_wait && dut.commit);
  c7_wait_1_pin_wraps: cover property (@(posedge clk) disable iff (!f_past_valid)
      rst_n && f_wait_tick && f_wait_pol && (f_wait_level == 1'b1)
      && ((int'(in_base) + int'(imem_data[4:0])) >= 32));

endmodule

`default_nettype wire
