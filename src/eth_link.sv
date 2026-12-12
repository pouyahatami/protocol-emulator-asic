/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T link integrity (IEEE 802.3 Clause 14): sends link pulses and decides link pass or fail
module eth_link #(
    parameter int LINK_TEST_MIN_MS = 4,
    parameter int LINK_TEST_MAX_MS = 100,
    parameter int LINK_LOSS_MS     = 100,
    parameter int LC_MAX           = 3,
    parameter int NLP_INTERVAL_MS  = 16
) (
    input  logic clk,
    input  logic rst_n,
    input  logic tick_ms,

    // Receive side
    input  logic link_pulse,
    input  logic frame_seen,

    // From eth_autoneg: restart forces link fail; nlp_enable turns on pulse transmission
    input  logic restart,
    input  logic nlp_enable,

    // Transmit side. The end of each transmitted frame restarts the pulse interval
    input  logic tx_frame_end,
    output logic pulse_request,

    output logic link_pass
);

  logic [7:0] ms_since_pulse_q;
  logic [7:0] ms_since_activity_q;
  logic [7:0] ms_to_pulse_q;
  logic [3:0] pulse_count_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ms_since_pulse_q    <= 8'hFF;
      ms_since_activity_q <= '0;
      ms_to_pulse_q       <= '0;
      pulse_count_q       <= '0;
      pulse_request       <= 1'b0;
      link_pass           <= 1'b0;
    end else begin
      pulse_request <= 1'b0;

      // Transmit a pulse every NLP_INTERVAL_MS while enabled
      if (!nlp_enable || tx_frame_end) begin
        ms_to_pulse_q <= '0;
      end else if (tick_ms) begin
        if (ms_to_pulse_q == 8'(NLP_INTERVAL_MS - 1)) begin
          ms_to_pulse_q <= '0;
          pulse_request <= 1'b1;
        end else begin
          ms_to_pulse_q <= ms_to_pulse_q + 1'b1;
        end
      end

      if (tick_ms) begin
        if (ms_since_pulse_q != 8'hFF) ms_since_pulse_q <= ms_since_pulse_q + 1'b1;
        if (ms_since_activity_q != 8'hFF) ms_since_activity_q <= ms_since_activity_q + 1'b1;
      end
      if (link_pulse) ms_since_pulse_q <= '0;
      if (link_pulse || frame_seen) ms_since_activity_q <= '0;

      if (restart) begin
        link_pass     <= 1'b0;
        pulse_count_q <= '0;
      end else if (!link_pass) begin
        // A pulse too soon after the previous one, as inside an FLP burst, restarts the count
        if (frame_seen) begin
          link_pass           <= 1'b1;
          ms_since_activity_q <= '0;
        end else if (link_pulse) begin
          if (ms_since_pulse_q < 8'(LINK_TEST_MIN_MS)) begin
            pulse_count_q <= '0;
          end else if (ms_since_pulse_q > 8'(LINK_TEST_MAX_MS)) begin
            pulse_count_q <= 4'd1;
          end else if (pulse_count_q == 4'(LC_MAX - 1)) begin
            pulse_count_q <= '0;
            link_pass     <= 1'b1;
          end else begin
            pulse_count_q <= pulse_count_q + 1'b1;
          end
        end
      end else if (ms_since_activity_q >= 8'(LINK_LOSS_MS)) begin
        link_pass     <= 1'b0;
        pulse_count_q <= '0;
      end
    end
  end

endmodule

`default_nettype wire
