/*
 * Copyright (c) 2026 Pouya Hatami
 * SPDX-License-Identifier: Apache-2.0
 */

`timescale 1ns/1ps
`default_nettype none

// DE1-SoC top level: the unchanged chip, its clock and reset, and a self-test; see README.md
module de1_soc_top #(
    parameter int RESET_HOLD_CYCLES = 65536
) (
    input  logic        CLOCK_50,
    input  logic [0:0]  KEY,
    input  logic [9:8]  SW,
    output logic [9:0]  LEDR,

    // [7:0] ui_in, [15:8] uo_out, [23:16] uio, [24] external reset, [25] 1 MHz clock
    inout  wire  [25:0] GPIO_0
);

  logic clk;
  logic pll_locked;
  logic rst_n;

  de1_soc_pll i_pll (
      .refclk(CLOCK_50),
      .rst   (!KEY[0]),
      .clk   (clk),
      .locked(pll_locked)
  );

  reset_sync #(
      .HOLD_CYCLES(RESET_HOLD_CYCLES)
  ) i_reset_sync (
      .clk        (clk),
      .async_rst_n(KEY[0] && GPIO_0[24] && pll_locked),
      .rst_n      (rst_n)
  );

  // The switches are read only during reset, so a bouncing switch cannot disturb a transfer
  logic self_test_switch;
  logic inject_error_switch;
  logic self_test_mode_q;
  logic inject_error_q;

  sync_2ff i_sync_self_test (
      .clk    (clk),
      .rst_n  (1'b1),
      .async_i(SW[9]),
      .sync_o (self_test_switch)
  );

  sync_2ff i_sync_inject_error (
      .clk    (clk),
      .rst_n  (1'b1),
      .async_i(SW[8]),
      .sync_o (inject_error_switch)
  );

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      self_test_mode_q <= self_test_switch;
      inject_error_q   <= inject_error_switch;
    end
  end

  logic [7:0] ui_in;
  logic [7:0] uo_out;
  logic [7:0] uio_out;
  logic [7:0] uio_oe;
  logic       test_sclk;
  logic       test_cs_n;
  logic       test_mosi;
  logic       test_running;
  logic       test_pass;
  logic       test_fail;
  logic [3:0] test_fail_group;

  // The self-test takes the three SPI inputs. The other chip pins stay on the header
  assign ui_in[7:3] = GPIO_0[7:3];
  assign ui_in[2:0] = self_test_mode_q ? {test_mosi, test_cs_n, test_sclk} : GPIO_0[2:0];

  tt_um_pouyahatami_protocol_emulator i_chip (
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (GPIO_0[23:16]),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (1'b1),
      .clk    (clk),
      .rst_n  (rst_n)
  );

  assign GPIO_0[15:8] = uo_out;

  // Quartus 18.1 requires the generate keyword and a separate genvar
  genvar n;
  generate
    for (n = 0; n < 8; n++) begin : gen_uio
      assign GPIO_0[16 + n] = uio_oe[n] ? uio_out[n] : 1'bz;
    end
  endgenerate

  loader_self_test i_self_test (
      .clk       (clk),
      .rst_n     (rst_n && self_test_mode_q),
      .sclk      (test_sclk),
      .cs_n      (test_cs_n),
      .mosi      (test_mosi),
      .miso      (uo_out[0] ^ inject_error_q),
      .running   (test_running),
      .pass      (test_pass),
      .fail      (test_fail),
      .fail_group(test_fail_group)
  );

  // 60 MHz / 60 = 1 MHz on the header, so that a meter can check the chip clock
  logic [4:0]  divider_q;
  logic        clock_1mhz_q;
  logic [24:0] heartbeat_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      divider_q    <= '0;
      clock_1mhz_q <= 1'b0;
      heartbeat_q  <= '0;
    end else begin
      heartbeat_q <= heartbeat_q + 1'b1;
      if (divider_q == 5'd29) begin
        divider_q    <= '0;
        clock_1mhz_q <= ~clock_1mhz_q;
      end else begin
        divider_q <= divider_q + 1'b1;
      end
    end
  end

  assign GPIO_0[25] = clock_1mhz_q;

  assign LEDR[0]   = pll_locked;
  assign LEDR[1]   = heartbeat_q[24];
  assign LEDR[2]   = self_test_mode_q;
  assign LEDR[3]   = self_test_mode_q && test_running;
  assign LEDR[4]   = test_pass;
  assign LEDR[5]   = test_fail;
  assign LEDR[9:6] = test_fail_group;

endmodule

`default_nettype wire
