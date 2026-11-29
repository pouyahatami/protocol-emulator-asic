/*
 * Copyright (c) 2026 Bruce Liu
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Input pin view for one state machine. Purely combinational. Rotates the pins so that bit i
// is pin (in_base + i) mod 32, which IN reads from bit 0 up. Pins 24 to 31 do not exist and
// read 0. See docs/spec/control-fsm.md
module pio_sm_pins_in (
    // Already synchronized at the top level
    input  logic [23:0] pins_in,
    // Must not change while the SM is enabled
    input  logic [4:0]  in_base,

    output logic [31:0] pins_rel
);

  localparam int NumPins = 24;

  logic [31:0] pins_all;
  logic [4:0]  pin_index;

  assign pins_all = {{(32 - NumPins){1'b0}}, pins_in};

  // The 5-bit sum wraps modulo 32. The index is a per-bit temporary
  always_comb begin
    pins_rel  = '0;
    pin_index = 5'd0;
    for (int i = 0; i < 32; i++) begin
      pin_index   = in_base + 5'(i);
      pins_rel[i] = pins_all[pin_index];
    end
  end

endmodule

`default_nettype wire
