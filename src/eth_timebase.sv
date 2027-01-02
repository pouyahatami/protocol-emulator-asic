/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Microsecond and millisecond tick pulses for the Ethernet timers
module eth_timebase #(
    parameter int CYCLES_PER_US = 60,
    parameter int US_PER_MS     = 1000
) (
    input  logic clk,
    input  logic rst_n,

    output logic tick_us,
    output logic tick_ms
);

  localparam int CYCLE_BITS = $clog2(CYCLES_PER_US);
  localparam int US_BITS    = $clog2(US_PER_MS);

  logic [CYCLE_BITS-1:0] cycle_count_q;
  logic [US_BITS-1:0]    us_count_q;
  logic                  last_cycle;
  logic                  last_us;

  assign last_cycle = (cycle_count_q == CYCLE_BITS'(CYCLES_PER_US - 1));
  assign last_us    = (us_count_q == US_BITS'(US_PER_MS - 1));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cycle_count_q <= '0;
      us_count_q    <= '0;
      tick_us       <= 1'b0;
      tick_ms       <= 1'b0;
    end else begin
      tick_us <= last_cycle;
      tick_ms <= last_cycle && last_us;
      if (last_cycle) begin
        cycle_count_q <= '0;
        us_count_q    <= last_us ? '0 : us_count_q + 1'b1;
      end else begin
        cycle_count_q <= cycle_count_q + 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
