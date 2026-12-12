/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T auto-negotiation (IEEE 802.3 Clause 28), base page only, with parallel detection
module eth_autoneg #(
    parameter int          CYCLES_PER_US        = 60,
    parameter logic [15:0] BASE_PAGE            = 16'h0061,
    parameter int          BREAK_LINK_MS        = 1300,
    parameter int          AUTONEG_WAIT_MS      = 750,
    parameter int          LINK_FAIL_INHIBIT_MS = 875,
    parameter int          BURST_INTERVAL_MS    = 14,
    parameter int          FLP_SILENCE_MS       = 100,
    parameter int          FLP_TEST_MIN_US      = 15,
    parameter int          FLP_TEST_MAX_US      = 175,
    parameter int          DATA_DETECT_MIN_US   = 31,
    parameter int          DATA_DETECT_MAX_US   = 89,
    parameter int          COMPLETE_ACK_BURSTS  = 6
) (
    input  logic clk,
    input  logic rst_n,
    input  logic tick_us,
    input  logic tick_ms,

    // From eth_rx_cdr and eth_link
    input  logic link_pulse,
    input  logic link_pass,

    // One-cycle requests for FLP pulses, to eth_tx
    output logic pulse_request,

    // To eth_link
    output logic link_restart,
    output logic nlp_enable,

    output logic link_up,
    output logic full_duplex
);

  localparam logic [2:0] TRANSMIT_DISABLE    = 3'd0;
  localparam logic [2:0] ABILITY_DETECT      = 3'd1;
  localparam logic [2:0] ACK_DETECT          = 3'd2;
  localparam logic [2:0] COMPLETE_ACK        = 3'd3;
  localparam logic [2:0] FLP_LINK_GOOD_CHECK = 3'd4;
  localparam logic [2:0] FLP_LINK_GOOD       = 3'd5;
  localparam logic [2:0] LINK_STATUS_CHECK   = 3'd6;

  localparam int          ACK_BIT          = 14;
  localparam logic [15:0] IGNORE_ACK       = ~(16'h1 << ACK_BIT);
  localparam int          SLOT_CYCLES      = CYCLES_PER_US * 125 / 2;
  localparam int          SLOT_BITS        = $clog2(SLOT_CYCLES);

  // State and timers
  logic [2:0]  state_q;
  logic [10:0] state_ms_q;
  logic [7:0]  ms_since_word_q;
  logic [7:0]  ms_since_burst_q;
  logic [3:0]  bursts_sent_q;

  // FLP transmit
  logic                 burst_active_q;
  logic [5:0]           slot_q;
  logic [SLOT_BITS-1:0] slot_cycle_q;
  logic [7:0]           ms_to_burst_q;
  logic [15:0]          tx_word;
  logic                 sending_flp;

  // FLP receive
  logic        rx_in_burst_q;
  logic        rx_last_was_clock_q;
  logic [7:0]  us_since_pulse_q;
  logic [15:0] rx_shift_q;
  logic [4:0]  rx_bit_count_q;
  logic [4:0]  rx_pulse_count_q;
  logic        word_valid;
  logic        burst_done;
  logic [15:0] received_word;

  // Word history, newest first
  logic [15:0] word0_q;
  logic [15:0] word1_q;
  logic [15:0] word2_q;
  logic [1:0]  word_count_q;
  logic [15:0] ability_word_q;
  logic        ability_match;
  logic        acknowledge_match;
  logic        consistent;

  logic [2:0]  next_state;
  logic        enter_state;

  assign tx_word     = (state_q == ABILITY_DETECT) ? BASE_PAGE : (BASE_PAGE | (16'h1 << ACK_BIT));
  assign sending_flp = (state_q == ABILITY_DETECT) || (state_q == ACK_DETECT) ||
                       (state_q == COMPLETE_ACK);

  // A burst is 33 slots of 62.5 us: even slots carry clock pulses, odd slot 2k+1 carries bit Dk
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      burst_active_q <= 1'b0;
      slot_q         <= '0;
      slot_cycle_q   <= '0;
      ms_to_burst_q  <= '0;
      pulse_request  <= 1'b0;
    end else begin
      pulse_request <= 1'b0;
      if (!sending_flp) begin
        burst_active_q <= 1'b0;
        ms_to_burst_q  <= '0;
      end else begin
        if (tick_ms) begin
          ms_to_burst_q <= (ms_to_burst_q == 8'(BURST_INTERVAL_MS - 1)) ? '0
                                                                        : ms_to_burst_q + 1'b1;
        end
        if (!burst_active_q && tick_ms && (ms_to_burst_q == '0)) begin
          burst_active_q <= 1'b1;
          slot_q         <= '0;
          slot_cycle_q   <= '0;
        end
        if (burst_active_q) begin
          if (slot_cycle_q == '0) begin
            pulse_request <= !slot_q[0] || tx_word[slot_q[5:1]];
          end
          if (slot_cycle_q == SLOT_BITS'(SLOT_CYCLES - 1)) begin
            slot_cycle_q <= '0;
            if (slot_q == 6'd32) burst_active_q <= 1'b0;
            else slot_q <= slot_q + 1'b1;
          end else begin
            slot_cycle_q <= slot_cycle_q + 1'b1;
          end
        end
      end
    end
  end

  // After a clock pulse, a pulse 31 to 89 us later is a data 1 and a later one the next clock
  assign burst_done    = rx_in_burst_q && tick_us &&
                         (us_since_pulse_q == 8'(FLP_TEST_MAX_US));
  assign word_valid    = burst_done && (rx_bit_count_q == 5'd16);
  assign received_word = rx_shift_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_in_burst_q       <= 1'b0;
      rx_last_was_clock_q <= 1'b0;
      us_since_pulse_q    <= 8'hFF;
      rx_shift_q          <= '0;
      rx_bit_count_q      <= '0;
      rx_pulse_count_q    <= '0;
    end else begin
      if (tick_us && (us_since_pulse_q != 8'hFF)) us_since_pulse_q <= us_since_pulse_q + 1'b1;
      if (burst_done) rx_in_burst_q <= 1'b0;

      if (link_pulse) begin
        if (!rx_in_burst_q) begin
          rx_in_burst_q       <= 1'b1;
          rx_last_was_clock_q <= 1'b1;
          rx_bit_count_q      <= '0;
          rx_pulse_count_q    <= 5'd1;
          us_since_pulse_q    <= '0;
        end else if (us_since_pulse_q >= 8'(FLP_TEST_MIN_US)) begin
          us_since_pulse_q <= '0;
          if (rx_pulse_count_q != 5'h1F) rx_pulse_count_q <= rx_pulse_count_q + 1'b1;
          if (rx_last_was_clock_q && (us_since_pulse_q >= 8'(DATA_DETECT_MIN_US)) &&
              (us_since_pulse_q <= 8'(DATA_DETECT_MAX_US))) begin
            rx_shift_q          <= {1'b1, rx_shift_q[15:1]};
            rx_bit_count_q      <= rx_bit_count_q + 1'b1;
            rx_last_was_clock_q <= 1'b0;
          end else if (rx_last_was_clock_q && (us_since_pulse_q > 8'(DATA_DETECT_MAX_US))) begin
            rx_shift_q     <= {1'b0, rx_shift_q[15:1]};
            rx_bit_count_q <= rx_bit_count_q + 1'b1;
          end else begin
            rx_last_was_clock_q <= 1'b1;
          end
        end
      end
    end
  end

  assign ability_match     = (word_count_q == 2'd3) &&
                             ((word0_q & IGNORE_ACK) == (word1_q & IGNORE_ACK)) &&
                             ((word1_q & IGNORE_ACK) == (word2_q & IGNORE_ACK));
  assign acknowledge_match = ability_match && word0_q[ACK_BIT] && word1_q[ACK_BIT] &&
                             word2_q[ACK_BIT];
  assign consistent        = ((word0_q & IGNORE_ACK) == (ability_word_q & IGNORE_ACK));

  always_comb begin
    next_state = state_q;
    case (state_q)
      TRANSMIT_DISABLE: begin
        if (state_ms_q >= 11'(BREAK_LINK_MS)) next_state = ABILITY_DETECT;
      end
      ABILITY_DETECT: begin
        if (ability_match) begin
          next_state = ACK_DETECT;
        end else if (link_pass && (ms_since_burst_q >= 8'(FLP_SILENCE_MS))) begin
          next_state = LINK_STATUS_CHECK;
        end
      end
      ACK_DETECT: begin
        if ((word_count_q != '0) && !consistent) begin
          next_state = TRANSMIT_DISABLE;
        end else if (acknowledge_match) begin
          next_state = COMPLETE_ACK;
        end else if (ms_since_word_q >= 8'(FLP_SILENCE_MS)) begin
          next_state = TRANSMIT_DISABLE;
        end
      end
      COMPLETE_ACK: begin
        if (bursts_sent_q >= 4'(COMPLETE_ACK_BURSTS) && !burst_active_q) begin
          next_state = (ability_word_q[6] && BASE_PAGE[6]) || (ability_word_q[5] && BASE_PAGE[5])
                       ? FLP_LINK_GOOD_CHECK : TRANSMIT_DISABLE;
        end
      end
      FLP_LINK_GOOD_CHECK: begin
        if (link_pass) begin
          next_state = FLP_LINK_GOOD;
        end else if (state_ms_q >= 11'(LINK_FAIL_INHIBIT_MS)) begin
          next_state = TRANSMIT_DISABLE;
        end
      end
      FLP_LINK_GOOD: begin
        if (!link_pass) next_state = TRANSMIT_DISABLE;
      end
      LINK_STATUS_CHECK: begin
        if (!link_pass || (ms_since_burst_q < 8'(FLP_SILENCE_MS))) begin
          next_state = ABILITY_DETECT;
        end else if (state_ms_q >= 11'(AUTONEG_WAIT_MS)) begin
          next_state = FLP_LINK_GOOD;
        end
      end
      default: next_state = TRANSMIT_DISABLE;
    endcase
  end

  assign enter_state  = (next_state != state_q);
  assign link_restart = enter_state && (next_state == TRANSMIT_DISABLE);
  assign nlp_enable   = (state_q == FLP_LINK_GOOD_CHECK) || (state_q == FLP_LINK_GOOD) ||
                        (state_q == LINK_STATUS_CHECK);
  assign link_up      = (state_q == FLP_LINK_GOOD);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state_q          <= TRANSMIT_DISABLE;
      state_ms_q       <= '0;
      ms_since_word_q  <= '0;
      ms_since_burst_q <= 8'hFF;
      bursts_sent_q    <= '0;
      word0_q          <= '0;
      word1_q          <= '0;
      word2_q          <= '0;
      word_count_q     <= '0;
      ability_word_q   <= '0;
      full_duplex      <= 1'b0;
    end else begin
      state_q <= next_state;

      if (enter_state) begin
        state_ms_q    <= '0;
        bursts_sent_q <= '0;
      end else if (tick_ms && (state_ms_q != 11'h7FF)) begin
        state_ms_q <= state_ms_q + 1'b1;
      end
      if (burst_active_q && (slot_q == 6'd32) && (slot_cycle_q == SLOT_BITS'(SLOT_CYCLES - 1)) &&
          (bursts_sent_q != 4'hF)) begin
        bursts_sent_q <= bursts_sent_q + 1'b1;
      end

      if (tick_ms && (ms_since_word_q != 8'hFF)) ms_since_word_q <= ms_since_word_q + 1'b1;
      if (tick_ms && (ms_since_burst_q != 8'hFF)) ms_since_burst_q <= ms_since_burst_q + 1'b1;
      if (burst_done && (rx_pulse_count_q > 5'd1)) ms_since_burst_q <= '0;

      if (word_valid) begin
        word0_q         <= received_word;
        word1_q         <= word0_q;
        word2_q         <= word1_q;
        ms_since_word_q <= '0;
        if (word_count_q != 2'd3) word_count_q <= word_count_q + 1'b1;
      end

      if (enter_state && (next_state == TRANSMIT_DISABLE)) word_count_q <= '0;
      if (enter_state && (next_state == ACK_DETECT)) begin
        ability_word_q  <= word0_q;
        ms_since_word_q <= '0;
      end

      // Full duplex needs A1 at both ends; parallel detection always gives half duplex
      if (enter_state && (next_state == FLP_LINK_GOOD_CHECK)) begin
        full_duplex <= ability_word_q[6] && BASE_PAGE[6];
      end
      if (enter_state && (next_state == LINK_STATUS_CHECK)) full_duplex <= 1'b0;
    end
  end

endmodule

`default_nettype wire
