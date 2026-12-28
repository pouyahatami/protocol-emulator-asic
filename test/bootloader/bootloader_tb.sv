/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// Self-checking testbench for bootloader. The testbench plays the SPI slave, and the bootloader
// drives the four IHP 64x16 SRAM models from the PDK through imem_port, and host_regs, as in the
// top level
module bootloader_tb;

  // 60 MHz clk, rounded so that each half period is a whole number of 1 ps steps
  localparam realtime     CLK_PERIOD_NS        = 16.666;

  // Four RM_IHPSG13_1P_64x16_c2 macros joined by imem_port: 256 words of 16 bits. Reads have one
  // clock cycle of latency
  localparam int          ADDR_WIDTH           = 8;

  localparam int          DEPTH                = 1 << ADDR_WIDTH;
  localparam int          BANK_DEPTH           = 64;
  localparam int          BANKS                = DEPTH / BANK_DEPTH;

  localparam logic [15:0] OPCODE_WRITE         = 16'h0002;
  localparam logic [15:0] OPCODE_READ          = 16'h0003;

  // Idle cycles after each word_ready pulse. A real 16-bit SPI word takes many more cycles
  localparam int          CYCLES_BETWEEN_WORDS = 3;

  // SPI slave interface
  logic        clk;
  logic        rst_n;
  logic        cs_asserted;
  logic        word_ready;
  logic [15:0] rx_word;
  logic [15:0] tx_word;
  logic        tx_load;

  // Bootloader memory interface, the access port of imem_port
  logic                  sram_men;
  logic                  sram_wen;
  logic                  sram_ren;
  logic [ADDR_WIDTH-1:0] sram_addr;
  logic [15:0]           sram_din;
  logic [15:0]           sram_dout;

  // Register bus between the bootloader and host_regs
  logic [7:0]            reg_addr;
  logic                  reg_wen;
  logic [15:0]           reg_wdata;
  logic                  reg_load;
  logic                  reg_sent;
  logic [15:0]           reg_rdata;
  logic                  reg_addr_hold;

  // State machine side of the FIFOs
  logic [3:0]            rxf_push;
  logic [3:0][7:0]       rxf_data;

  // Macro side of imem_port
  logic                  mem0_men;
  logic                  mem1_men;
  logic                  mem2_men;
  logic                  mem3_men;
  logic                  mem_wen;
  logic                  mem_ren;
  logic [5:0]            mem_addr;
  logic [15:0]           mem_din;
  logic [15:0]           mem0_dout;
  logic [15:0]           mem1_dout;
  logic [15:0]           mem2_dout;
  logic [15:0]           mem3_dout;

  bootloader #(
      .ADDR_WIDTH(ADDR_WIDTH)
  ) bootloader_instance (
      .clk        (clk),
      .rst_n      (rst_n),
      .cs_asserted(cs_asserted),
      .word_ready (word_ready),
      .rx_word    (rx_word),
      .tx_word    (tx_word),
      .tx_load    (tx_load),
      .sram_men   (sram_men),
      .sram_wen   (sram_wen),
      .sram_ren   (sram_ren),
      .sram_addr  (sram_addr),
      .sram_din   (sram_din),
      .sram_dout  (sram_dout),
      .*
  );

  host_regs host_regs_instance (
      .*,
      .sm_enable         (),
      .sm_rst_n          (),
      .sm_clkdiv         (),
      .sm_wrap_bottom    (),
      .sm_wrap_top       (),
      .sm_sideset_base   (),
      .sm_sideset_count  (),
      .sm_sideset_opt    (),
      .sm_out_base       (),
      .sm_out_count      (),
      .sm_out_shift_right(),
      .sm_in_base        (),
      .sm_in_shift_right (),
      .sm_pc             (20'b0),
      .sm_stalled        (4'b0),
      .sm_unsupported    (4'b0),
      .txf_data          (),
      .txf_empty         (),
      .txf_pop           (4'b0),
      .rxf_full          ()
  );

  imem_port imem_port_instance (
      .clk      (clk),
      .rst_n    (rst_n),
      .men      (sram_men),
      .wen      (sram_wen),
      .ren      (sram_ren),
      .addr     (sram_addr),
      .din      (sram_din),
      .dout     (sram_dout),
      .mem0_men (mem0_men),
      .mem1_men (mem1_men),
      .mem2_men (mem2_men),
      .mem3_men (mem3_men),
      .mem_wen  (mem_wen),
      .mem_ren  (mem_ren),
      .mem_addr (mem_addr),
      .mem_din  (mem_din),
      .mem0_dout(mem0_dout),
      .mem1_dout(mem1_dout),
      .mem2_dout(mem2_dout),
      .mem3_dout(mem3_dout)
  );

  // A_DLY must be tied high per the datasheet; the PDK model stops the simulation otherwise
  RM_IHPSG13_1P_64x16_c2 imem0_instance (
      .A_CLK (clk),
      .A_MEN (mem0_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem0_dout)
  );

  RM_IHPSG13_1P_64x16_c2 imem1_instance (
      .A_CLK (clk),
      .A_MEN (mem1_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem1_dout)
  );

  RM_IHPSG13_1P_64x16_c2 imem2_instance (
      .A_CLK (clk),
      .A_MEN (mem2_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem2_dout)
  );

  RM_IHPSG13_1P_64x16_c2 imem3_instance (
      .A_CLK (clk),
      .A_MEN (mem3_men),
      .A_WEN (mem_wen),
      .A_REN (mem_ren),
      .A_ADDR(mem_addr),
      .A_DIN (mem_din),
      .A_DLY (1'b1),
      .A_DOUT(mem3_dout)
  );

  // CLK generation
  initial begin
    clk = 1'b0;
    forever begin
      #(CLK_PERIOD_NS / 2.0) clk = ~clk;
    end
  end

  // Golden SRAM contents: write_burst fills it, the monitor checks reads against it
  logic [15:0] expected_mem [DEPTH];

  // These variables are defined at the module level so each task can read/write them.
  int   errors;
  int   write_count;  // SRAM writes since reset
  int   tx_count;     // tx_load pulses since the last reset or read_burst
  int   read_addr;    // Address of the next word the host should receive
  int   reads_left;   // Words the host still expects in the current read burst
  logic monitor_en;
  int   sram_access_count;  // SRAM reads and writes since reset
  logic [15:0] received_words[$];  // Every word loaded into the slave since the last reg_read

  // Counts an error and reports it
  task automatic fail(input string msg);
    errors++;
    $error("%s", msg);
  endtask

  // Outputs are checked at the rising edge
  always @(posedge clk) begin
    if (monitor_en) begin
      if ($isunknown({sram_men, sram_wen, sram_ren, tx_load, reg_wen, reg_load, reg_sent}))
        fail("SRAM strobe, register strobe or tx_load is X");
      if (!sram_men && (sram_wen || sram_ren))
        fail($sformatf("wen=%b ren=%b while men is low", sram_wen, sram_ren));
      if (sram_men && sram_wen && sram_ren)
        fail("wen and ren both high in one access");

      // Monitoring a write even
      if (sram_men && sram_wen)
        write_count++;
      if (sram_men)
        sram_access_count++;

      if (tx_load) begin
        tx_count++;
        received_words.push_back(tx_word);
        if (reads_left > 0) begin
          if (tx_word !== expected_mem[read_addr])
            fail($sformatf("read addr %0d: got %h, expected %h", read_addr, tx_word,
                           expected_mem[read_addr]));
          read_addr  = (read_addr + 1) % DEPTH;
          reads_left--;
        end
      end
    end
  end

  // Holds rst_n low for two clock edges, clears the counters, then enables the monitor
  task automatic reset();
    monitor_en  = 1'b0;
    rst_n       = 1'b0;
    cs_asserted = 1'b0;
    word_ready  = 1'b0;
    rx_word     = '0;
    rxf_push    = '0;
    rxf_data    = '0;
    repeat (2) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    write_count = 0;
    tx_count    = 0;
    reads_left  = 0;
    sram_access_count = 0;
    // The monitor starts after reset, because the bootloader's outputs are unknown before it
    monitor_en = 1'b1;
  endtask

  // Presents one received word as a one-cycle word_ready pulse
  task automatic send_word(input logic [15:0] word);
    rx_word    = word;
    word_ready = 1'b1;
    @(negedge clk);
    word_ready = 1'b0;
    repeat (CYCLES_BETWEEN_WORDS) @(negedge clk);
  endtask

  // Writes data starting at addr and checks that each word caused exactly one SRAM write
  task automatic write_burst(input int addr, input logic [15:0] data[$]);
    int prev_write_count = write_count;
    int expected_writes  = data.size();
    int actual_writes;
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_WRITE);
    send_word(16'(addr));
    foreach (data[i]) begin
      send_word(data[i]);
      // updated golden reference 
      expected_mem[(addr + i) % DEPTH] = data[i];
    end
    cs_asserted = 1'b0;

    repeat (2) @(negedge clk);
    actual_writes = write_count - prev_write_count;
    if (actual_writes != expected_writes)
      fail($sformatf("expected %0d SRAM writes, got %0d", expected_writes, actual_writes));
  endtask

  // Reads BurstLen words starting at addr. The monitor checks each word against expected_mem
  task automatic read_burst(input int addr, input int BurstLen);
    read_addr  = addr;
    reads_left = BurstLen;
    tx_count   = 0;
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_READ);
    send_word(16'(addr));
    // SPI is full duplex, so the host only receives a word while it sends one
    repeat (BurstLen) send_word(16'h0000);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    if (reads_left != 0) fail($sformatf("%0d read words never arrived", reads_left));
    // The bootloader always loads one word ahead, so the last load is never sent back to the host
    if (tx_count != BurstLen + 1)
      fail($sformatf("expected %0d tx loads, got %0d", BurstLen + 1, tx_count));
  endtask

  // Writes 8 random words, then reads them back
  task automatic test_write_then_read_burst();
    logic [15:0] data[$];
    $display("[%0t] test_write_then_read_burst", $time);
    reset();
    repeat (8) data.push_back(16'($urandom));
    write_burst(5, data);
    read_burst(5, data.size());
  endtask

  // Checks that a one-word write and a one-word read work
  task automatic test_length_one_bursts();
    $display("[%0t] test_length_one_bursts", $time);
    reset();
    write_burst(17, {16'hBEEF});
    read_burst(17, 1);
  endtask

  // Checks that a burst past the last address wraps to address 0
  task automatic test_address_wraps_at_end_of_sram();
    $display("[%0t] test_address_wraps_at_end_of_sram", $time);
    reset();
    write_burst(DEPTH - 2, {16'h1111, 16'h2222, 16'h3333, 16'h4444});
    read_burst(DEPTH - 2, 4);
    // Address 0 must hold the third word, not an older value
    read_burst(0, 2);
  endtask

  // Checks that a burst runs from the last word of each macro into the next, at words 63/64,
  // 127/128 and 191/192. The read burst prefetches across the boundary, so the output select must
  // switch macros mid-burst
  task automatic test_burst_crosses_macro_boundary();
    int boundary;
    $display("[%0t] test_burst_crosses_macro_boundary", $time);
    reset();
    for (int b = 1; b < BANKS; b++) begin
      boundary = b * BANK_DEPTH;
      write_burst(boundary - 2, {16'(boundary - 2), 16'(boundary - 1), 16'(boundary),
                                 16'(boundary + 1)});
      read_burst(boundary - 2, 4);
      // The lower macro's words must not have been overwritten by the upper macro's
      read_burst(boundary - 2, 2);
    end
  endtask

  // Checks that an unknown opcode sends the bootloader to IGNORE
  task automatic test_unknown_opcode_is_ignored();
    $display("[%0t] test_unknown_opcode_is_ignored", $time);
    reset();

    cs_asserted = 1'b1;
    @(negedge clk);
    // Unknown opcode 
    send_word(16'h1234);
    // Write 
    send_word(OPCODE_WRITE);
    // Address 
    send_word(16'h0000);
    // Word 
    send_word(16'hDEAD);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    if (write_count != 0) fail("SRAM written during an unknown command");
    if (tx_count != 0) fail("tx_load pulsed during an unknown command");

    // The next transfer is decoded normally
    write_burst(3, {16'hCAFE});
    read_burst(3, 1);
  endtask

  // Checks that deasserting chip select ends a transfer and blocks words sent after it
  task automatic test_chip_select_ends_transfer();
    int prev_write_count;
    $display("[%0t] test_chip_select_ends_transfer", $time);
    reset();

    // The host stops after the address. The next transfer must start from a new opcode, not
    // continue the old burst
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_WRITE);
    send_word(16'h0008);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    write_burst(9, {16'hA5A5});
    read_burst(9, 1);

    // A word that arrives while chip select is deasserted never reaches the SRAM
    prev_write_count = write_count;
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_WRITE);
    send_word(16'h0020);
    cs_asserted = 1'b0;
    send_word(16'h5555);
    @(negedge clk);
    if (write_count != prev_write_count) fail("word written after chip select was deasserted");
  endtask

  // Sends a register write burst. address is the full 16-bit address word
  task automatic reg_write(input logic [15:0] address, input logic [15:0] data[$]);
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_WRITE);
    send_word(address);
    foreach (data[i]) send_word(data[i]);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
  endtask

  // Sends a register read burst and checks each word the host receives
  task automatic reg_read(input string test_name, input logic [15:0] address,
                          input logic [15:0] expected[$]);
    received_words.delete();
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_READ);
    send_word(address);
    repeat (expected.size()) send_word(16'h0000);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    // The load after the last word is never sent to the host
    if (received_words.size() != expected.size() + 1)
      fail($sformatf("%s: %0d loads, expected %0d", test_name, received_words.size(),
                     expected.size() + 1));
    foreach (expected[i]) begin
      if (received_words[i] !== expected[i])
        fail($sformatf("%s, word %0d: got %h, expected %h", test_name, i, received_words[i],
                       expected[i]));
    end
  endtask

  task automatic push_received_byte(input int sm, input logic [7:0] value);
    rxf_data[sm] = value;
    rxf_push[sm] = 1'b1;
    @(negedge clk);
    rxf_push[sm] = 1'b0;
  endtask

  // Checks that a register burst reaches consecutive registers and never the SRAM
  task automatic test_register_bursts();
    $display("[%0t] test_register_bursts", $time);
    reset();
    reg_write(16'h0120, {16'h1234, 16'h0302, 16'h1105, 16'h0807, 16'h1009});
    reg_read("configuration of SM 1", 16'h0120,
             {16'h1234, 16'h0302, 16'h1105, 16'h0807, 16'h1009, 16'h0000});
    reg_read("one register", 16'h0121, {16'h0302});
    reg_read("SM 0 is unchanged", 16'h0110, {16'h0001, 16'h1F00, 16'h0000, 16'h1000, 16'h1000});
    if (sram_access_count != 0) fail("a register transfer accessed the SRAM");
  endtask

  // Checks that a burst stays in its page: 0x01FF wraps to 0x0100, and 0x00FF to 0x0000
  task automatic test_bursts_stay_in_their_page();
    $display("[%0t] test_bursts_stay_in_their_page", $time);
    reset();
    write_burst(0, {16'h5151, 16'h5252});
    reg_write(16'h01FF, {16'hFFFF, 16'h0004});
    reg_read("CTRL after a wrapped write", 16'h01FF, {16'h0000, 16'h0004, 16'hF0F0});
    read_burst(0, 2);
    write_burst(DEPTH - 1, {16'h6161, 16'h000A});
    read_burst(DEPTH - 1, 2);
    reg_read("CTRL after a wrapped SRAM write", 16'h0100, {16'h0004});
  endtask

  // Checks that addresses from 0x0200 write nothing and load nothing
  task automatic test_reserved_addresses();
    logic [15:0] reserved_addresses[$] = {16'h0200, 16'h0300, 16'h0500, 16'h8100, 16'hFF00};
    $display("[%0t] test_reserved_addresses", $time);
    reset();
    write_burst(0, {16'h7171});
    foreach (reserved_addresses[i]) begin
      sram_access_count = 0;
      reg_write(reserved_addresses[i], {16'h000F, 16'h000F});
      received_words.delete();
      cs_asserted = 1'b1;
      @(negedge clk);
      send_word(OPCODE_READ);
      send_word(reserved_addresses[i]);
      repeat (2) send_word(16'h0000);
      cs_asserted = 1'b0;
      repeat (2) @(negedge clk);
      if (received_words.size() != 0)
        fail($sformatf("read of %h loaded a word", reserved_addresses[i]));
      if (sram_access_count != 0)
        fail($sformatf("address %h accessed the SRAM", reserved_addresses[i]));
      reg_read("CTRL", 16'h0100, {16'h0000});
    end
    read_burst(0, 1);
  endtask

  // Checks that a burst at a FIFO address stays there and that the RX read loses no byte
  task automatic test_fifo_bursts();
    $display("[%0t] test_fifo_bursts", $time);
    reset();
    reg_write(16'h0138, {16'h0011, 16'h0022, 16'h0033, 16'h0044});
    reg_read("SM 2 TX is full, no overflow", 16'h0101, {16'hF0B4});
    reg_read("SM 2 has no overflow", 16'h0135, {16'h0000});
    reg_write(16'h0138, {16'h0055});
    reg_read("SM 2 has a TX overflow", 16'h0135, {16'h0400});

    push_received_byte(2, 8'hA1);
    push_received_byte(2, 8'hA2);
    push_received_byte(2, 8'hA3);
    // Each burst loads one word more than the host receives. That byte must stay in the FIFO
    reg_read("first RX byte", 16'h0139, {16'h80A1});
    reg_read("remaining RX bytes, then empty", 16'h0139, {16'h80A2, 16'h80A3, 16'h0000, 16'h0000});

    // A byte that arrives while the host receives an empty word must stay in the FIFO
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_READ);
    send_word(16'h0139);
    push_received_byte(2, 8'hA4);
    repeat (4) @(negedge clk);
    send_word(16'h0000);
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    reg_read("byte that arrived during an empty word", 16'h0139, {16'h80A4});
  endtask

  // Checks that chip select rising during an RX word keeps the byte, for the first word of a
  // burst and for a later one
  task automatic test_chip_select_during_rx_word();
    $display("[%0t] test_chip_select_during_rx_word", $time);
    reset();
    push_received_byte(0, 8'hB1);
    push_received_byte(0, 8'hB2);
    for (int words_received = 0; words_received < 2; words_received++) begin
      cs_asserted = 1'b1;
      @(negedge clk);
      send_word(OPCODE_READ);
      send_word(16'h0119);
      repeat (words_received) send_word(16'h0000);
      cs_asserted = 1'b0;
      // The partial word never completes, and a late word_ready must not remove the byte
      send_word(16'h0000);
      repeat (2) @(negedge clk);
    end
    reg_read("only the received byte was removed", 16'h0119, {16'h80B2, 16'h0000});

    // Chip select deasserts in the one cycle that loads the word
    received_words.delete();
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_READ);
    rx_word    = 16'h0119;
    word_ready = 1'b1;
    @(negedge clk);
    word_ready  = 1'b0;
    cs_asserted = 1'b0;
    repeat (2) @(negedge clk);
    if (received_words.size() != 0) fail("a word was loaded after chip select was deasserted");
  endtask

  // Checks that words after chip select write no register, and that reset ends a register burst
  task automatic test_register_burst_interrupted();
    $display("[%0t] test_register_burst_interrupted", $time);
    reset();
    cs_asserted = 1'b1;
    @(negedge clk);
    send_word(OPCODE_WRITE);
    send_word(16'h0110);
    send_word(16'h2222);
    cs_asserted = 1'b0;
    send_word(16'h3333);
    reg_read("late word is not written", 16'h0110, {16'h2222, 16'h1F00});

    for (int is_read = 0; is_read < 2; is_read++) begin
      cs_asserted = 1'b1;
      @(negedge clk);
      send_word(is_read ? OPCODE_READ : OPCODE_WRITE);
      send_word(16'h0110);
      send_word(16'h4444);
      rst_n = 1'b0;
      @(negedge clk);
      rst_n = 1'b1;
      // Chip select is still asserted, so this word is a command after reset, and is unknown
      @(negedge clk);
      send_word(16'h5555);
      send_word(16'h5555);
      cs_asserted = 1'b0;
      repeat (2) @(negedge clk);
      // After a missed reset the late words would go to address 0x0100
      reg_read("CTRL after reset during a burst", 16'h0100, {16'h0000});
      reg_read("reset during a burst", 16'h0110, {16'h0001, 16'h1F00});
    end
  endtask

  initial begin
    errors     = 0;
    monitor_en = 1'b0;

    test_write_then_read_burst();
    test_length_one_bursts();
    test_address_wraps_at_end_of_sram();
    test_burst_crosses_macro_boundary();
    test_unknown_opcode_is_ignored();
    test_chip_select_ends_transfer();
    test_register_bursts();
    test_bursts_stay_in_their_page();
    test_reserved_addresses();
    test_fifo_bursts();
    test_chip_select_during_rx_word();
    test_register_burst_interrupted();

    if (errors == 0) $display("PASS: all bootloader tests passed");
    else             $display("FAIL: %0d error(s)", errors);
    $finish;
  end

  // Stops a hung test
  initial begin
    #1ms;
    $fatal(1, "Test hangs");
  end

endmodule

`default_nettype wire
