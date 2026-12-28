/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Connects the 24 state machine pins to the chip pins; see docs/spec/pin-interface.md
module pin_mux (
    input  logic             clk,
    input  logic             rst_n,

    // Chip pins. State machine pins 0 to 7 are ui_in, 8 to 15 uo_out and 16 to 23 uio
    input  logic [7:0]       ui_in,
    output logic [7:0]       uo_out,
    input  logic [7:0]       uio_in,
    output logic [7:0]       uio_out,
    output logic [7:0]       uio_oe,

    // Always drives uo_out[0]
    input  logic             miso,

    // State machine side. Index n belongs to state machine n
    input  logic [3:0][23:0] sm_pins_out,
    input  logic [3:0][23:0] sm_pins_oe,
    output logic [23:0]      pins_in
);

  // Levels that each state machine asks for on uo_out and uio
  logic [3:0][7:0] sm_uo;
  logic [3:0][7:0] sm_uio;
  logic [7:0]      uo_level;
  logic [7:0]      uio_level;

  // uo_out has no output enable. On uio a state machine that releases a pin asks for 1
  for (genvar n = 0; n < 4; n++) begin : gen_levels
    assign sm_uo[n]  = sm_pins_out[n][15:8];
    assign sm_uio[n] = sm_pins_out[n][23:16] | ~sm_pins_oe[n][23:16];
  end

  // A state machine holds every pin it never writes at 1, so 0 wins on a shared pin
  assign uo_level  = sm_uo[0] & sm_uo[1] & sm_uo[2] & sm_uo[3];
  assign uio_level = sm_uio[0] & sm_uio[1] & sm_uio[2] & sm_uio[3];
  assign uio_oe    = sm_pins_oe[0][23:16] | sm_pins_oe[1][23:16] |
                     sm_pins_oe[2][23:16] | sm_pins_oe[3][23:16];

  assign uo_out = {uo_level[7:1], miso};

  // A released pin holds its output data at 0, so an open-drain program never drives it high
  assign uio_out = uio_level & uio_oe;

  logic [23:0] pin_levels;

  assign pin_levels = {uio_in, uo_out, ui_in};

  for (genvar pin = 0; pin < 24; pin++) begin : gen_sync
    sync_2ff i_sync (
        .clk    (clk),
        .rst_n  (rst_n),
        .async_i(pin_levels[pin]),
        .sync_o (pins_in[pin])
    );
  end

endmodule

`default_nettype wire
