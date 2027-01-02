/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T receive clock recovery and Manchester decoding, sampling rd on both clk edges
module eth_rx_cdr #(
    parameter int WINDOW_UNITS    = 24,
    parameter int ACQUIRE_EDGES   = 16,
    parameter int CARRIER_EDGES   = 4,
    parameter int PULSE_MAX_EDGES = 3,
    parameter int MAX_GAIN_SHIFT  = 6,
    parameter int IDLE_CYCLES     = 14,
    parameter int HOLDOFF_CYCLES  = 24
) (
    input  logic clk,
    input  logic rst_n,

    // Receive comparator output, asynchronous to clk
    input  logic rd,

    output logic bit_valid,
    output logic bit_value,
    output logic carrier,
    output logic link_pulse
);

  // Phase units are 1/8 of a half-cycle tick: 16 per cycle, 96 per bit, 0 at the mid-bit edge
  localparam int FRAC_BITS = 6;
  localparam int PHASE_BITS = 13;

  localparam logic signed [15:0] CYCLE_FULL  = 16'sd16 <<< FRAC_BITS;
  localparam logic signed [15:0] BIT_FULL    = 16'sd96 <<< FRAC_BITS;
  localparam logic signed [15:0] HALF_FULL   = 16'sd48 <<< FRAC_BITS;
  localparam logic signed [15:0] WINDOW_FULL = 16'(WINDOW_UNITS) <<< FRAC_BITS;

  logic                  rd_falling_q;
  logic                  early_sample;
  logic                  late_sample;
  logic                  previous_late_q;

  logic [PHASE_BITS-1:0] phase_q;
  logic [4:0]            edge_count_q;
  logic [6:0]            track_count_q;
  logic [4:0]            idle_count_q;
  logic [4:0]            holdoff_count_q;
  logic                  armed_q;
  logic                  mid_seen_q;
  logic                  pending_valid_q;
  logic                  pending_bit_q;
  logic                  queued_valid_q;
  logic                  queued_bit_q;

  logic                  edge_seen;
  logic signed [15:0]    edge_phase;
  logic signed [15:0]    phase_error;
  logic                  acquiring;
  logic                  mid_edge;
  logic signed [15:0]    track_error;
  logic [2:0]            gain_shift;
  logic signed [15:0]    correction;
  logic signed [15:0]    next_phase_raw;
  logic [6:0]            phase_units;
  logic [6:0]            early_units;
  logic [6:0]            late_units;
  logic                  fire_early;
  logic                  armed_after_early;
  logic                  fire_late;
  logic                  sample_fire;
  logic                  sample_level;
  logic                  mid_confirmed;
  logic                  burst_end;

  // First stage of the falling-edge synchronizer. It has half a cycle to settle before the
  // rising-edge stages, which is the cost of the second sample per cycle
  always_ff @(negedge clk) rd_falling_q <= rd;

  // Both paths have the same latency, so in each cycle early_sample is rd half a cycle before
  // late_sample
  sync_2ff i_early_sync (.*, .async_i(rd_falling_q), .sync_o(early_sample));
  sync_2ff i_late_sync  (.*, .async_i(rd), .sync_o(late_sample));

  // phase_q is the phase of previous_late_q; an edge is timed at the midpoint of its two samples
  assign edge_seen  = (holdoff_count_q == '0) && (late_sample != previous_late_q);
  assign edge_phase = $signed({3'b0, phase_q}) +
                      ((early_sample != previous_late_q) ? (16'sd4 <<< FRAC_BITS)
                                                          : (16'sd12 <<< FRAC_BITS));

  // edge_phase is below 1.125 bit times, so one wrap brings the error into -48 to +48 units
  assign phase_error = (edge_phase >= HALF_FULL) ? edge_phase - BIT_FULL : edge_phase;

  // Outside the window after acquisition, an edge is a boundary edge, tracked against phase 48
  assign acquiring   = (edge_count_q < 5'(ACQUIRE_EDGES));
  assign mid_edge    = edge_seen &&
                       (acquiring || ((phase_error >= -WINDOW_FULL) &&
                                      (phase_error <= WINDOW_FULL)));
  assign track_error = mid_edge ? phase_error
                                : ((phase_error > 0) ? phase_error - HALF_FULL
                                                     : phase_error + HALF_FULL);

  // Halving the gain as edges accumulate approximates a running average of the edge errors
  always_comb begin
    if (track_count_q == 7'd0)      gain_shift = 3'd0;
    else if (track_count_q == 7'd1) gain_shift = 3'd1;
    else if (track_count_q < 7'd4)  gain_shift = 3'd2;
    else if (track_count_q < 7'd8)  gain_shift = 3'd3;
    else if (track_count_q < 7'd16) gain_shift = 3'd4;
    else if (track_count_q < 7'd32) gain_shift = 3'd5;
    else                            gain_shift = 3'd6;
    if (gain_shift > 3'(MAX_GAIN_SHIFT)) gain_shift = 3'(MAX_GAIN_SHIFT);
  end

  assign correction     = edge_seen ? (track_error >>> gain_shift) : 16'sd0;
  assign next_phase_raw = $signed({3'b0, phase_q}) + CYCLE_FULL - correction;

  // Each bit is sampled once at phase 20 to 47 units; the sampler re-arms past phase 60
  assign phase_units = 7'(phase_q >> FRAC_BITS);
  assign early_units = (phase_units + 7'd8 >= 7'd96) ? phase_units + 7'd8 - 7'd96
                                                      : phase_units + 7'd8;
  assign late_units  = (phase_units + 7'd16 >= 7'd96) ? phase_units + 7'd16 - 7'd96
                                                       : phase_units + 7'd16;

  assign fire_early        = armed_q && (early_units >= 7'd20) && (early_units < 7'd48);
  assign armed_after_early = (armed_q && !fire_early) || (early_units >= 7'd60);
  assign fire_late         = armed_after_early && (late_units >= 7'd20) && (late_units < 7'd48);
  assign sample_fire       = (fire_early || fire_late) && carrier;
  assign sample_level      = fire_early ? early_sample : late_sample;
  assign mid_confirmed     = mid_seen_q || mid_edge;

  assign burst_end = (edge_count_q != '0) && !mid_edge &&
                     (idle_count_q == 5'(IDLE_CYCLES - 1));
  assign carrier   = (edge_count_q >= 5'(CARRIER_EDGES));

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      previous_late_q <= 1'b0;
      phase_q         <= '0;
      edge_count_q    <= '0;
      track_count_q   <= '0;
      idle_count_q    <= '0;
      holdoff_count_q <= '0;
      armed_q         <= 1'b0;
      mid_seen_q      <= 1'b0;
      pending_valid_q <= 1'b0;
      pending_bit_q   <= 1'b0;
      queued_valid_q  <= 1'b0;
      queued_bit_q    <= 1'b0;
      bit_valid       <= 1'b0;
      bit_value       <= 1'b0;
      link_pulse      <= 1'b0;
    end else begin
      previous_late_q <= late_sample;
      link_pulse      <= 1'b0;
      if (holdoff_count_q != '0) holdoff_count_q <= holdoff_count_q - 1'b1;

      if (next_phase_raw < 0) begin
        phase_q <= PHASE_BITS'(next_phase_raw + BIT_FULL);
      end else if (next_phase_raw >= BIT_FULL) begin
        phase_q <= PHASE_BITS'(next_phase_raw - BIT_FULL);
      end else begin
        phase_q <= PHASE_BITS'(next_phase_raw);
      end

      armed_q <= (armed_after_early && !fire_late) || (late_units >= 7'd60);
      if (edge_seen && (track_count_q != 7'h7F)) track_count_q <= track_count_q + 1'b1;

      // A bit is released only once a mid-bit edge confirms it, so the idle hold adds no bits
      bit_valid      <= queued_valid_q;
      bit_value      <= queued_bit_q;
      queued_valid_q <= 1'b0;
      if (sample_fire) begin
        mid_seen_q <= 1'b0;
        if (mid_confirmed) begin
          pending_valid_q <= 1'b0;
          if (pending_valid_q) begin
            bit_valid      <= 1'b1;
            bit_value      <= pending_bit_q;
            queued_valid_q <= 1'b1;
            queued_bit_q   <= sample_level;
          end else begin
            bit_valid <= 1'b1;
            bit_value <= sample_level;
          end
        end else if (!pending_valid_q) begin
          pending_valid_q <= 1'b1;
          pending_bit_q   <= sample_level;
        end
      end else if (mid_edge) begin
        mid_seen_q <= 1'b1;
      end

      if (mid_edge) begin
        idle_count_q <= '0;
        if (edge_count_q != 5'h1F) edge_count_q <= edge_count_q + 1'b1;
      end else if (burst_end) begin
        // The holdoff keeps the end of a frame's idle hold from starting a new burst
        link_pulse      <= (edge_count_q <= 5'(PULSE_MAX_EDGES));
        edge_count_q    <= '0;
        track_count_q   <= '0;
        idle_count_q    <= '0;
        holdoff_count_q <= 5'(HOLDOFF_CYCLES);
        armed_q         <= 1'b0;
        mid_seen_q      <= 1'b0;
        pending_valid_q <= 1'b0;
      end else if (edge_count_q != '0) begin
        idle_count_q <= idle_count_q + 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
