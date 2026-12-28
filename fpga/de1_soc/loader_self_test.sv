/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// SPI host that checks the instruction memory, registers and TX FIFOs of the chip; see README.md
module loader_self_test #(
    // The limits in docs/spec/host-interface.md: SCLK is clk/16
    parameter int HALF_CYCLES = 8,
    parameter int GAP_CYCLES  = 8
) (
    input  logic       clk,
    input  logic       rst_n,

    output logic       sclk,
    output logic       cs_n,
    output logic       mosi,
    input  logic       miso,

    output logic       running,
    output logic       pass,
    output logic       fail,
    // Group of the first wrong word: 1 memory, 2 reset values, 3 configuration, 4 TX FIFOs
    output logic [3:0] fail_group
);

  localparam logic [15:0] OPCODE_WRITE = 16'h0002;
  localparam logic [15:0] OPCODE_READ  = 16'h0003;
  localparam logic [4:0]  LAST_STEP    = 5'd22;

  typedef enum logic [2:0] {
    GAP,
    SCLK_LOW,
    SCLK_HIGH,
    HOLD,
    DONE
  } state_t;

  typedef enum logic [2:0] {
    MEMORY_WORD,
    MEMORY_INVERTED,
    CONFIG_WORD,
    FIFO_BYTE,
    LISTED_WORDS
  } data_t;

  // One step is one SPI transfer
  logic [4:0]  step_q;
  logic        step_reads;
  logic [15:0] step_address;
  logic [7:0]  step_last_index;
  data_t       step_data;
  logic [15:0] listed_word0;
  logic [15:0] listed_word1;
  logic [3:0]  step_group;
  logic [1:0]  step_sm;

  always_comb begin
    step_reads      = 1'b1;
    step_address    = 16'h0000;
    step_last_index = 8'd0;
    step_data       = LISTED_WORDS;
    listed_word0    = 16'h0000;
    listed_word1    = 16'h0000;
    step_group      = 4'd1;
    step_sm         = 2'd0;

    case (step_q)
      // Every memory word, then every word inverted, so each bit holds both values
      5'd0, 5'd1: begin
        step_reads      = step_q[0];
        step_last_index = 8'd255;
        step_data       = MEMORY_WORD;
      end
      5'd2, 5'd3: begin
        step_reads      = step_q[0];
        step_last_index = 8'd255;
        step_data       = MEMORY_INVERTED;
      end

      // CTRL and FSTAT after reset
      5'd4: begin
        step_address    = 16'h0100;
        step_last_index = 8'd1;
        listed_word1    = 16'hF0F0;
        step_group      = 4'd2;
      end

      // All four configurations are written before the first is read, so aliasing is detected
      5'd5, 5'd6, 5'd7, 5'd8: begin
        step_reads      = 1'b0;
        step_sm         = 2'(step_q - 5'd5);
        step_address    = 16'h0110 + {10'b0, step_sm, 4'b0};
        step_last_index = 8'd4;
        step_data       = CONFIG_WORD;
        step_group      = 4'd3;
      end
      5'd9, 5'd10, 5'd11, 5'd12: begin
        step_sm         = 2'(step_q - 5'd9);
        step_address    = 16'h0110 + {10'b0, step_sm, 4'b0};
        step_last_index = 8'd4;
        step_data       = CONFIG_WORD;
        step_group      = 4'd3;
      end

      // Fill the TX FIFO of SM 0, then write one byte too many to SM 3
      5'd13: begin
        step_reads      = 1'b0;
        step_address    = 16'h0118;
        step_last_index = 8'd3;
        step_data       = FIFO_BYTE;
        step_group      = 4'd4;
      end
      5'd14: begin
        step_address    = 16'h0101;
        listed_word0    = 16'hF0E1;
        step_group      = 4'd4;
      end
      5'd15: begin
        step_reads      = 1'b0;
        step_address    = 16'h0148;
        step_last_index = 8'd4;
        step_data       = FIFO_BYTE;
        step_group      = 4'd4;
      end
      5'd16: begin
        step_address    = 16'h0101;
        listed_word0    = 16'hF069;
        step_group      = 4'd4;
      end
      5'd17: begin
        step_address    = 16'h0145;
        listed_word0    = 16'h0400;
        step_group      = 4'd4;
      end

      // Restart every SM without enabling one. This empties the FIFOs and clears the overflow
      5'd18: begin
        step_reads      = 1'b0;
        step_address    = 16'h0100;
        listed_word0    = 16'h00F0;
        step_group      = 4'd4;
      end
      5'd19: begin
        step_address    = 16'h0100;
        step_last_index = 8'd1;
        listed_word1    = 16'hF0F0;
        step_group      = 4'd4;
      end
      5'd20: begin
        step_address    = 16'h0145;
        step_group      = 4'd4;
      end

      // A restart keeps the configuration, and register traffic does not reach the memory
      5'd21: begin
        step_sm         = 2'd3;
        step_address    = 16'h0140;
        step_last_index = 8'd4;
        step_data       = CONFIG_WORD;
        step_group      = 4'd3;
      end
      default: begin
        step_last_index = 8'd255;
        step_data       = MEMORY_INVERTED;
      end
    endcase
  end

  // word_q counts the words of a transfer: the opcode, the address, then the data
  logic [8:0]  word_q;
  logic [7:0]  data_index;
  logic [7:0]  next_index;
  logic [15:0] next_data;
  logic [15:0] expected_data;

  assign data_index = 8'(word_q - 9'd2);
  assign next_index = 8'(word_q - 9'd1);

  function automatic logic [15:0] config_word(input logic [1:0] sm, input logic [7:0] index);
    // Only bits that exist in the register are set
    case (index)
      8'd0:    config_word = {12'hA5C, 2'b01, sm};
      8'd1:    config_word = {3'b0, 5'd8 + 5'(sm), 3'b0, 5'd17 + 5'(sm)};
      8'd2:    config_word = {3'b0, sm[0], 1'b0, 3'd1 + 3'(sm), 3'b0, 5'd5 + 5'(sm)};
      8'd3:    config_word = {3'b0, ~sm[0], 4'd2 + 4'(sm), 3'b0, 5'd10 + 5'(sm)};
      default: config_word = {3'b0, sm[1], 7'b0, 5'd20 + 5'(sm)};
    endcase
  endfunction

  function automatic logic [15:0] data_word(input data_t kind, input logic [1:0] sm,
                                            input logic [7:0] index, input logic [15:0] word0,
                                            input logic [15:0] word1);
    case (kind)
      MEMORY_WORD:     data_word = {~index, index};
      MEMORY_INVERTED: data_word = {index, ~index};
      CONFIG_WORD:     data_word = config_word(sm, index);
      FIFO_BYTE:       data_word = {8'h00, 8'h30 + index};
      default:         data_word = (index == 8'd0) ? word0 : word1;
    endcase
  endfunction

  assign next_data     = data_word(step_data, step_sm, next_index, listed_word0, listed_word1);
  assign expected_data = data_word(step_data, step_sm, data_index, listed_word0, listed_word1);

  state_t      state_q;
  logic [7:0]  cycle_q;
  logic [3:0]  bit_q;
  logic [15:0] tx_shift_q;
  logic [15:0] rx_shift_q;
  logic        phase_done;
  logic        last_word;
  logic        word_wrong;

  assign mosi       = tx_shift_q[15];
  assign running    = (state_q != DONE);
  assign phase_done = (cycle_q == ((state_q == GAP) ? 8'(GAP_CYCLES - 1) : 8'(HALF_CYCLES - 1)));
  assign last_word  = (word_q == {1'b0, step_last_index} + 9'd2);
  assign word_wrong = step_reads && (word_q >= 9'd2) && (rx_shift_q != expected_data);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state_q    <= GAP;
      cycle_q    <= '0;
      step_q     <= '0;
      word_q     <= '0;
      bit_q      <= '0;
      tx_shift_q <= '0;
      rx_shift_q <= '0;
      sclk       <= 1'b0;
      cs_n       <= 1'b1;
      pass       <= 1'b0;
      fail       <= 1'b0;
      fail_group <= '0;
    end else begin
      cycle_q <= phase_done ? 8'd0 : cycle_q + 8'd1;

      case (state_q)
        GAP: begin
          if (phase_done) begin
            state_q    <= SCLK_LOW;
            cs_n       <= 1'b0;
            word_q     <= '0;
            bit_q      <= '0;
            tx_shift_q <= step_reads ? OPCODE_READ : OPCODE_WRITE;
          end
        end

        // In SPI mode 0 both sides sample on the rising edge that ends this phase
        SCLK_LOW: begin
          if (phase_done) begin
            state_q    <= SCLK_HIGH;
            sclk       <= 1'b1;
            rx_shift_q <= {rx_shift_q[14:0], miso};
          end
        end

        SCLK_HIGH: begin
          if (phase_done) begin
            sclk       <= 1'b0;
            bit_q      <= bit_q + 4'd1;
            tx_shift_q <= {tx_shift_q[14:0], 1'b0};
            state_q    <= SCLK_LOW;

            if (bit_q == 4'd15) begin
              if (word_wrong) begin
                state_q    <= DONE;
                cs_n       <= 1'b1;
                fail       <= 1'b1;
                fail_group <= step_group;
              end else if (last_word) begin
                state_q <= HOLD;
              end else begin
                word_q     <= word_q + 9'd1;
                // The host sends 0 in the dummy words of a read
                if (word_q == 9'd0)   tx_shift_q <= step_address;
                else if (!step_reads) tx_shift_q <= next_data;
                else                  tx_shift_q <= 16'h0000;
              end
            end
          end
        end

        HOLD: begin
          if (phase_done) begin
            cs_n <= 1'b1;
            if (step_q == LAST_STEP) begin
              state_q <= DONE;
              pass    <= 1'b1;
            end else begin
              state_q <= GAP;
              step_q  <= step_q + 5'd1;
            end
          end
        end

        default: ;
      endcase
    end
  end

endmodule

`default_nettype wire
