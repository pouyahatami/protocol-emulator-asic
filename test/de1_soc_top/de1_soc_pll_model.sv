/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Simulation model of de1_soc_pll: a 60 MHz clock that starts late, and a lock output
module de1_soc_pll (
    input  logic refclk,
    input  logic rst,
    output logic clk,
    output logic locked
);

  // The testbench clears this to model a lost lock
  logic lock_allowed = 1'b1;
  logic running      = 1'b0;
  logic unused_refclk;

  assign unused_refclk = refclk;
  assign locked        = running && lock_allowed && !rst;

  initial begin
    clk = 1'b0;
    #1000 running = 1'b1;
  end

  always #8.333 clk = running && !clk;

endmodule

`default_nettype wire
