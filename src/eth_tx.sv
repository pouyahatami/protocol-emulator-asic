/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// 10BASE-T transmitter: preamble, SFD, data with padding, FCS, start of idle, gap, link pulses
module eth_tx #(
    parameter int END_HOLD_CYCLES = 18,
    parameter int GAP_CYCLES      = 576,
    parameter int MIN_DATA_BYTES  = 60,
    parameter int MAX_DATA_BYTES  = 1514,
    parameter int PULSE_CYCLES    = 6
) (
    input  logic       clk,
    input  logic       rst_n,

    // Link state
    input  logic       link_up,
    input  logic       full_duplex,
    input  logic       carrier,

    // TX FIFO read side: {last, byte}, first word fall-through
    input  logic       fifo_empty,
    input  logic [8:0] fifo_read_data,
    input  logic       frame_available,
    output logic       fifo_read,

    // One-cycle request for one link pulse, from eth_link or eth_autoneg
    input  logic       pulse_request,

    output logic       td_p,
    output logic       td_n,
    output logic       frame_end,
    output logic       tx_error
);

  localparam logic [2:0] IDLE   = 3'd0;
  localparam logic [2:0] PULSE  = 3'd1;
  localparam logic [2:0] HEADER = 3'd2;
  localparam logic [2:0] DATA   = 3'd3;
  localparam logic [2:0] FCS    = 3'd4;
  localparam logic [2:0] GAP    = 3'd5;

  localparam int GAP_BITS = $clog2(GAP_CYCLES);

  logic [2:0]          state_q;
  logic [2:0]          phase_q;
  logic [5:0]          bit_index_q;
  logic [7:0]          shift_q;
  logic [10:0]         byte_count_q;
  logic                last_seen_q;
  logic                abort_q;
  logic                pulse_pending_q;
  logic [GAP_BITS-1:0] gap_count_q;

  logic                current_bit;
  logic                line_level;
  logic                bit_end;
  logic                byte_end;
  logic                collision;
  logic                start_frame;
  logic [10:0]         bytes_done;
  logic                take_byte;
  logic                pad_byte;
  logic                to_fcs;
  logic                underrun;
  logic                too_long;

  logic                crc_start;
  logic                crc_bit_valid;
  logic                crc_ok_unused;
  logic [31:0]         crc_value;

  crc_unit #(.MAX_CRC_WIDTH(32)) i_crc (
      .clk,
      .rst_n,
      .crc_width         (6'd32),
      .generator_poly    (32'h04C11DB7),
      .crc_init_value    (32'hFFFFFFFF),
      .expected_remainder(32'hC704DD7B),
      .crc_start,
      .bit_valid         (crc_bit_valid),
      .bit_in            (shift_q[0]),
      .crc_ok            (crc_ok_unused),
      .crc_value
  );

  always_comb begin
    case (state_q)
      // Preamble 1010... and SFD 10101011: every even bit and the last bit are 1
      HEADER:  current_bit = ~bit_index_q[0] | (bit_index_q == 6'd63);
      DATA:    current_bit = shift_q[0];
      // An aborted frame sends the CRC uncomplemented so that receivers reject it
      FCS:     current_bit = abort_q ? crc_value[5'd31 - bit_index_q[4:0]]
                                     : ~crc_value[5'd31 - bit_index_q[4:0]];
      default: current_bit = 1'b0;
    endcase
  end

  // Manchester: the first half of each bit is the complement of the bit, the second half the bit
  assign line_level = (phase_q < 3'd3) ? ~current_bit : current_bit;
  assign bit_end    = (phase_q == 3'd5);
  assign byte_end   = bit_end && (bit_index_q[2:0] == 3'd7);
  assign collision  = !full_duplex && carrier;

  assign start_frame = (state_q == IDLE) && !pulse_pending_q && link_up && frame_available &&
                       !collision;

  // Byte selection at the end of the header and at the end of every data byte
  assign bytes_done = (state_q == DATA) ? byte_count_q + 1'b1 : '0;
  assign underrun   = !last_seen_q && fifo_empty;
  assign too_long   = !last_seen_q && (bytes_done == 11'(MAX_DATA_BYTES));
  assign take_byte  = !abort_q && !last_seen_q && !fifo_empty && !too_long;
  assign pad_byte   = !abort_q && last_seen_q && (bytes_done < 11'(MIN_DATA_BYTES));
  assign to_fcs     = !take_byte && !pad_byte;

  assign fifo_read = ((state_q == HEADER) && bit_end && (bit_index_q == 6'd63) ||
                      (state_q == DATA) && byte_end) && take_byte;

  assign crc_start     = start_frame;
  assign crc_bit_valid = (state_q == DATA) && (phase_q == 3'd0);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state_q         <= IDLE;
      phase_q         <= '0;
      bit_index_q     <= '0;
      shift_q         <= '0;
      byte_count_q    <= '0;
      last_seen_q     <= 1'b0;
      abort_q         <= 1'b0;
      pulse_pending_q <= 1'b0;
      gap_count_q     <= '0;
      td_p            <= 1'b0;
      td_n            <= 1'b0;
      frame_end       <= 1'b0;
      tx_error        <= 1'b0;
    end else begin
      frame_end <= 1'b0;
      if (pulse_request) pulse_pending_q <= 1'b1;

      // The pins are registered copies of the line level, so both change on the same edge
      case (state_q)
        HEADER, DATA, FCS: begin
          td_p <= line_level;
          td_n <= ~line_level;
        end
        PULSE: begin
          td_p <= 1'b1;
          td_n <= 1'b0;
        end
        GAP: begin
          td_p <= (gap_count_q < GAP_BITS'(END_HOLD_CYCLES));
          td_n <= 1'b0;
        end
        default: begin
          td_p <= 1'b0;
          td_n <= 1'b0;
        end
      endcase

      // A collision in half duplex aborts the frame at the next bit boundary
      if (((state_q == HEADER) || (state_q == DATA)) && collision) abort_q <= 1'b1;

      case (state_q)
        IDLE: begin
          phase_q <= '0;
          if (pulse_pending_q) begin
            state_q         <= PULSE;
            pulse_pending_q <= pulse_request;
          end else if (start_frame) begin
            state_q      <= HEADER;
            bit_index_q  <= '0;
            byte_count_q <= '0;
            last_seen_q  <= 1'b0;
            abort_q      <= 1'b0;
            tx_error     <= 1'b0;
          end
        end

        PULSE: begin
          if (phase_q == 3'(PULSE_CYCLES - 1)) begin
            state_q <= IDLE;
            phase_q <= '0;
          end else begin
            phase_q <= phase_q + 1'b1;
          end
        end

        HEADER: begin
          phase_q <= bit_end ? '0 : phase_q + 1'b1;
          if (bit_end) begin
            bit_index_q <= bit_index_q + 1'b1;
            if (abort_q) begin
              state_q     <= FCS;
              bit_index_q <= '0;
              tx_error    <= 1'b1;
            end else if (bit_index_q == 6'd63) begin
              state_q     <= DATA;
              bit_index_q <= '0;
              shift_q     <= fifo_read_data[7:0];
              last_seen_q <= fifo_read_data[8];
            end
          end
        end

        DATA: begin
          phase_q <= bit_end ? '0 : phase_q + 1'b1;
          if (bit_end) begin
            bit_index_q <= bit_index_q + 1'b1;
            shift_q     <= {1'b0, shift_q[7:1]};
            if (abort_q) begin
              state_q     <= FCS;
              bit_index_q <= '0;
              tx_error    <= 1'b1;
            end else if (byte_end) begin
              byte_count_q <= bytes_done;
              if (take_byte) begin
                shift_q     <= fifo_read_data[7:0];
                last_seen_q <= fifo_read_data[8];
              end else if (pad_byte) begin
                shift_q <= '0;
              end else begin
                state_q     <= FCS;
                bit_index_q <= '0;
                if (underrun || too_long) begin
                  abort_q  <= 1'b1;
                  tx_error <= 1'b1;
                end
              end
            end
          end
        end

        FCS: begin
          phase_q <= bit_end ? '0 : phase_q + 1'b1;
          if (bit_end) begin
            bit_index_q <= bit_index_q + 1'b1;
            if (bit_index_q == 6'd31) begin
              state_q     <= GAP;
              gap_count_q <= '0;
              frame_end   <= 1'b1;
            end
          end
        end

        GAP: begin
          if (gap_count_q == GAP_BITS'(GAP_CYCLES - 1)) begin
            state_q <= IDLE;
          end else begin
            gap_count_q <= gap_count_q + 1'b1;
          end
        end

        default: state_q <= IDLE;
      endcase
    end
  end

endmodule

`default_nettype wire
