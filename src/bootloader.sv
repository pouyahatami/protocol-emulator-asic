/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Turns host commands from the SPI slave into instruction SRAM and register accesses; see
// docs/spec/host-interface.md
module bootloader #(
    // 8 bits address the 256 words of imem_port
    parameter int ADDR_WIDTH = 8
) (
    input  logic              clk,
    input  logic              rst_n,       

    // SPI slave interface
    input  logic              cs_asserted,  
    input  logic              word_ready,   
    input  logic [15:0]       rx_word,      
    output logic [15:0]       tx_word,     
    output logic              tx_load,      

    // SRAM macro interface
    output logic              sram_men,
    output logic              sram_wen,
    output logic              sram_ren,
    output logic [ADDR_WIDTH-1:0] sram_addr,
    output logic [15:0]       sram_din,
    input  logic [15:0]       sram_dout,

    // Register bus to host_regs. reg_rdata and reg_addr_hold are combinational from reg_addr
    output logic [7:0]        reg_addr,
    output logic              reg_wen,
    output logic [15:0]       reg_wdata,
    output logic              reg_load,
    output logic              reg_sent,
    input  logic [15:0]       reg_rdata,
    input  logic              reg_addr_hold
);

  localparam logic [15:0]       OPCODE_WRITE = 16'h0002;
  localparam logic [15:0]       OPCODE_READ  = 16'h0003;

  // Upper byte of the address word
  localparam logic [7:0]        PAGE_SRAM      = 8'h00;
  localparam logic [7:0]        PAGE_REGISTERS = 8'h01;

  typedef enum logic [3:0] {
    IDLE,
    DECODE,
    WRITE_ADDRESS,
    WRITE_DATA,
    READ_ADDRESS,
    READ_FIRST,
    READ_STREAM,
    REG_WRITE_DATA,
    REG_READ_LOAD,
    REG_READ_SEND,
    IGNORE
  } state_t;

  state_t            state_q;
  state_t            state_d;
  
  // In a write burst, addr_q is the address of the next data word. In a read burst, it is the
  // address of the next word to fetch, one ahead of the word in sram_dout. In a register read, it
  // is the address of the word being sent
  logic [ADDR_WIDTH-1:0] addr_q;
  logic [ADDR_WIDTH-1:0] addr_d;

  // Words received after chip select deasserts are discarded and never reach the SRAM
  logic word_valid;
  assign word_valid = cs_asserted & word_ready;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state_q <= IDLE;
      addr_q  <= '0;
    end else begin
      state_q <= state_d;
      addr_q  <= addr_d;
    end
  end

  // The defaults are not tied to the clock. always_comb is a combinational block, and it is
  // evaluated again whenever any signal it reads changes 
  always_comb begin
    // Defaults: hold state and address, no SRAM access, no slave load
    state_d   = state_q;
    addr_d    = addr_q;
    sram_men  = 1'b0;
    sram_wen  = 1'b0;
    sram_ren  = 1'b0;
    sram_addr = addr_q;
    tx_load   = 1'b0;
    reg_wen   = 1'b0;
    reg_load  = 1'b0;
    reg_sent  = 1'b0;

    case (state_q)
      IDLE: begin
        if (cs_asserted) state_d = DECODE;
      end

      DECODE: begin
        if (word_valid) begin
          if (rx_word == OPCODE_WRITE)     state_d = WRITE_ADDRESS;
          else if (rx_word == OPCODE_READ) state_d = READ_ADDRESS;
          else                             state_d = IGNORE;
        end
      end

      WRITE_ADDRESS: begin
        if (word_valid) begin
          addr_d = rx_word[ADDR_WIDTH-1:0];
          if (rx_word[15:8] == PAGE_SRAM)           state_d = WRITE_DATA;
          else if (rx_word[15:8] == PAGE_REGISTERS) state_d = REG_WRITE_DATA;
          else                                      state_d = IGNORE;
        end
      end

      // The write is sampled at the edge that ends this cycle. The burst ends only when chip
      // select is deasserted; the address wraps at the end of the SRAM
      WRITE_DATA: begin
        if (word_valid) begin
          sram_men = 1'b1;
          sram_wen = 1'b1;
          addr_d   = addr_q + ADDR_WIDTH'(1);
        end
      end

      // addr_q is not loaded until the end of this cycle, so the first read takes its address
      // from rx_word directly. The first word is then in sram_dout during READ_FIRST
      READ_ADDRESS: begin
        if (word_valid) begin
          if (rx_word[15:8] == PAGE_SRAM) begin
            sram_men  = 1'b1;
            sram_ren  = 1'b1;
            sram_addr = rx_word[ADDR_WIDTH-1:0];
            addr_d    = rx_word[ADDR_WIDTH-1:0] + ADDR_WIDTH'(1);
            state_d   = READ_FIRST;
          end else if (rx_word[15:8] == PAGE_REGISTERS) begin
            addr_d  = rx_word[ADDR_WIDTH-1:0];
            state_d = REG_READ_LOAD;
          end else begin
            state_d = IGNORE;
          end
        end
      end

      // sram_dout holds the first word in this cycle. Hand it to the slave and prefetch the
      // next word; the slave samples tx_word before the SRAM output changes
      READ_FIRST: begin
        if (cs_asserted) begin
          tx_load  = 1'b1;
          sram_men = 1'b1;
          sram_ren = 1'b1;
          addr_d   = addr_q + ADDR_WIDTH'(1);
        end
        state_d = READ_STREAM;
      end

      // Each word_ready means the previous word has left the slave. The prefetched word is
      // handed over and the next one is fetched, which hides the SRAM's one-cycle latency
      READ_STREAM: begin
        if (word_valid) begin
          tx_load  = 1'b1;
          sram_men = 1'b1;
          sram_ren = 1'b1;
          addr_d   = addr_q + ADDR_WIDTH'(1);
        end
      end

      // The address stays on a FIFO, so one burst moves many bytes
      REG_WRITE_DATA: begin
        if (word_valid) begin
          reg_wen = 1'b1;
          if (!reg_addr_hold) addr_d = addr_q + ADDR_WIDTH'(1);
        end
      end

      // Register reads do not prefetch, because fetching a FIFO word that the host never reads
      // would lose a byte
      REG_READ_LOAD: begin
        if (cs_asserted) begin
          tx_load  = 1'b1;
          reg_load = 1'b1;
        end
        state_d = REG_READ_SEND;
      end

      REG_READ_SEND: begin
        if (word_valid) begin
          reg_sent = 1'b1;
          if (!reg_addr_hold) addr_d = addr_q + ADDR_WIDTH'(1);
          state_d  = REG_READ_LOAD;
        end
      end

      // An unknown opcode or address discards every word until chip select is deasserted
      IGNORE: begin
      end

      default: state_d = IDLE;
    endcase

    // Deasserting chip select ends any transfer, whatever the current state
    if (!cs_asserted) state_d = IDLE;
  end

  assign sram_din  = rx_word;
  assign reg_addr  = 8'(addr_q);
  assign reg_wdata = rx_word;
  assign tx_word   = (state_q == REG_READ_LOAD) ? reg_rdata : sram_dout;

endmodule

`default_nettype wire
