/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Makes the 60 MHz chip clock from the 50 MHz board clock
module de1_soc_pll (
    input  logic refclk,
    input  logic rst,
    output logic clk,
    output logic locked
);

  altera_pll #(
      .fractional_vco_multiplier("false"),
      .reference_clock_frequency("50.0 MHz"),
      .operation_mode           ("direct"),
      .number_of_clocks         (1),
      .output_clock_frequency0  ("60.000000 MHz"),
      .phase_shift0             ("0 ps"),
      .duty_cycle0              (50),
      .pll_type                 ("General"),
      .pll_subtype              ("General")
  ) i_altera_pll (
      .refclk           (refclk),
      .rst              (rst),
      .outclk           (clk),
      .locked           (locked),
      .fboutclk         (),
      .fbclk            (1'b0)
  );

endmodule

`default_nettype wire
