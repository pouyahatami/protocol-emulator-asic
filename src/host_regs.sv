/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Host-visible registers and FIFOs of the four state machines; see docs/host_regs.md
module host_regs (
    input  logic             clk,
    input  logic             rst_n,

    // Register bus from the bootloader
    input  logic [7:0]       reg_addr,
    input  logic             reg_wen,
    input  logic [15:0]      reg_wdata,
    input  logic             reg_load,
    input  logic             reg_sent,
    output logic [15:0]      reg_rdata,
    output logic             reg_addr_hold,

    // Control and configuration. Index n belongs to state machine n
    output logic [3:0]       sm_enable,
    output logic [3:0]       sm_rst_n,
    output logic [3:0][15:0] sm_clkdiv,
    output logic [3:0][4:0]  sm_wrap_bottom,
    output logic [3:0][4:0]  sm_wrap_top,
    output logic [3:0][4:0]  sm_sideset_base,
    output logic [3:0][2:0]  sm_sideset_count,
    output logic [3:0]       sm_sideset_opt,
    output logic [3:0][4:0]  sm_out_base,
    output logic [3:0][3:0]  sm_out_count,
    output logic [3:0]       sm_out_shift_right,
    output logic [3:0][4:0]  sm_in_base,
    output logic [3:0]       sm_in_shift_right,

    // State machine status
    input  logic [3:0][4:0]  sm_pc,
    input  logic [3:0]       sm_stalled,
    input  logic [3:0]       sm_unsupported,

    // State machine side of the FIFOs
    output logic [3:0][7:0]  txf_data,
    output logic [3:0]       txf_empty,
    input  logic [3:0]       txf_pop,
    input  logic [3:0][7:0]  rxf_data,
    input  logic [3:0]       rxf_push,
    output logic [3:0]       rxf_full
);

  localparam logic [7:0] ADDR_CTRL      = 8'h00;
  localparam logic [7:0] ADDR_FSTAT     = 8'h01;

  // Offsets in the 16-word block of each state machine
  localparam logic [3:0] OFFSET_CLKDIV  = 4'h0;
  localparam logic [3:0] OFFSET_WRAP    = 4'h1;
  localparam logic [3:0] OFFSET_SIDESET = 4'h2;
  localparam logic [3:0] OFFSET_OUT     = 4'h3;
  localparam logic [3:0] OFFSET_IN      = 4'h4;
  localparam logic [3:0] OFFSET_STATUS  = 4'h5;
  localparam logic [3:0] OFFSET_TXF     = 4'h8;
  localparam logic [3:0] OFFSET_RXF     = 4'h9;

  // State machine n has the addresses 0x10 * (n + 1) and up
  logic [3:0] offset;
  logic [3:0] sm_select;

  assign offset = reg_addr[3:0];

  always_comb begin
    case (reg_addr[7:4])
      4'h1:    sm_select = 4'b0001;
      4'h2:    sm_select = 4'b0010;
      4'h3:    sm_select = 4'b0100;
      4'h4:    sm_select = 4'b1000;
      default: sm_select = 4'b0000;
    endcase
  end

  assign reg_addr_hold = (sm_select != 4'b0000) &&
                         ((offset == OFFSET_TXF) || (offset == OFFSET_RXF));

  // A restart lasts one clock and does not depend on the enable bit
  logic       ctrl_write;
  logic [3:0] restart_q;

  assign ctrl_write = reg_wen && (reg_addr == ADDR_CTRL);
  assign sm_rst_n   = {4{rst_n}} & ~restart_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      sm_enable <= 4'b0000;
      restart_q <= 4'b0000;
    end else begin
      restart_q <= ctrl_write ? reg_wdata[7:4] : 4'b0000;
      if (ctrl_write) sm_enable <= reg_wdata[3:0];
    end
  end

  // Remembers whether the word being sent carries a received byte. A byte that arrives while an
  // invalid word is sent must stay in the FIFO
  logic rx_byte_loaded_q;

  logic [3:0]       txf_full;
  logic [3:0]       txf_overflow;
  logic [3:0]       rxf_empty;
  logic [3:0][7:0]  rxf_oldest;
  logic [3:0][15:0] sm_rdata;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_byte_loaded_q <= 1'b0;
    end else if (reg_load) begin
      rx_byte_loaded_q <= (offset == OFFSET_RXF) && ((sm_select & ~rxf_empty) != 4'b0000);
    end
  end

  for (genvar n = 0; n < 4; n++) begin : gen_sm
    logic config_write;
    logic txf_push;
    logic rxf_pop;

    assign config_write = reg_wen && sm_select[n] && !sm_enable[n];
    assign txf_push     = reg_wen && sm_select[n] && (offset == OFFSET_TXF);
    assign rxf_pop      = reg_sent && rx_byte_loaded_q && sm_select[n] && (offset == OFFSET_RXF);

    always_ff @(posedge clk) begin
      if (!rst_n) begin
        sm_clkdiv[n]          <= 16'd1;
        sm_wrap_bottom[n]     <= 5'd0;
        sm_wrap_top[n]        <= 5'd31;
        sm_sideset_base[n]    <= 5'd0;
        sm_sideset_count[n]   <= 3'd0;
        sm_sideset_opt[n]     <= 1'b0;
        sm_out_base[n]        <= 5'd0;
        sm_out_count[n]       <= 4'd0;
        sm_out_shift_right[n] <= 1'b1;
        sm_in_base[n]         <= 5'd0;
        sm_in_shift_right[n]  <= 1'b1;
      end else if (config_write) begin
        case (offset)
          OFFSET_CLKDIV: sm_clkdiv[n] <= reg_wdata;
          OFFSET_WRAP: begin
            sm_wrap_bottom[n] <= reg_wdata[4:0];
            sm_wrap_top[n]    <= reg_wdata[12:8];
          end
          OFFSET_SIDESET: begin
            sm_sideset_base[n]  <= reg_wdata[4:0];
            sm_sideset_count[n] <= reg_wdata[10:8];
            sm_sideset_opt[n]   <= reg_wdata[12];
          end
          OFFSET_OUT: begin
            sm_out_base[n]        <= reg_wdata[4:0];
            sm_out_count[n]       <= reg_wdata[11:8];
            sm_out_shift_right[n] <= reg_wdata[12];
          end
          OFFSET_IN: begin
            sm_in_base[n]        <= reg_wdata[4:0];
            sm_in_shift_right[n] <= reg_wdata[12];
          end
          default: ;
        endcase
      end
    end

    fifo i_tx_fifo (
        .clk      (clk),
        .rst_n    (sm_rst_n[n]),
        .push     (txf_push),
        .push_data(reg_wdata[7:0]),
        .full     (txf_full[n]),
        .pop      (txf_pop[n]),
        .pop_data (txf_data[n]),
        .empty    (txf_empty[n]),
        .overflow (txf_overflow[n])
    );

    // The state machine stalls on a full RX FIFO, so its overflow flag can never be set
    fifo i_rx_fifo (
        .clk      (clk),
        .rst_n    (sm_rst_n[n]),
        .push     (rxf_push[n]),
        .push_data(rxf_data[n]),
        .full     (rxf_full[n]),
        .pop      (rxf_pop),
        .pop_data (rxf_oldest[n]),
        .empty    (rxf_empty[n]),
        .overflow ()
    );

    // Register words as the host reads them
    logic [15:0] clkdiv_word;
    logic [15:0] wrap_word;
    logic [15:0] sideset_word;
    logic [15:0] out_word;
    logic [15:0] in_word;
    logic [15:0] status_word;
    logic [15:0] rxf_word;
    logic [15:0] read_word;

    assign clkdiv_word  = sm_clkdiv[n];
    assign wrap_word    = {3'b0, sm_wrap_top[n], 3'b0, sm_wrap_bottom[n]};
    assign sideset_word = {3'b0, sm_sideset_opt[n], 1'b0, sm_sideset_count[n], 3'b0,
                           sm_sideset_base[n]};
    assign out_word     = {3'b0, sm_out_shift_right[n], sm_out_count[n], 3'b0, sm_out_base[n]};
    assign in_word      = {3'b0, sm_in_shift_right[n], 7'b0, sm_in_base[n]};
    assign status_word  = {5'b0, txf_overflow[n], sm_unsupported[n], sm_stalled[n], 3'b0,
                           sm_pc[n]};
    assign rxf_word     = {!rxf_empty[n], 7'b0, rxf_oldest[n]};

    always_comb begin
      case (offset)
        OFFSET_CLKDIV:  read_word = clkdiv_word;
        OFFSET_WRAP:    read_word = wrap_word;
        OFFSET_SIDESET: read_word = sideset_word;
        OFFSET_OUT:     read_word = out_word;
        OFFSET_IN:      read_word = in_word;
        OFFSET_STATUS:  read_word = status_word;
        OFFSET_RXF:     read_word = rxf_word;
        default:        read_word = 16'h0000;
      endcase
    end

    assign sm_rdata[n] = read_word;
  end

  always_comb begin
    case (sm_select)
      4'b0001: reg_rdata = sm_rdata[0];
      4'b0010: reg_rdata = sm_rdata[1];
      4'b0100: reg_rdata = sm_rdata[2];
      4'b1000: reg_rdata = sm_rdata[3];
      default: begin
        case (reg_addr)
          ADDR_CTRL:  reg_rdata = {12'b0, sm_enable};
          ADDR_FSTAT: reg_rdata = {rxf_empty, rxf_full, txf_empty, txf_full};
          default:    reg_rdata = 16'h0000;
        endcase
      end
    endcase
  end

endmodule

`default_nettype wire
