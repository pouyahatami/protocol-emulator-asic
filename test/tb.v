`default_nettype none
`timescale 1ns / 1ps

/* This testbench just instantiates the module and makes some convenient wires
   that can be driven / tested by the cocotb test.py.
*/
module tb ();

  // Wire up the inputs and outputs:
  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  reg [7:0] uio_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;

  // Pins that test/protocol_decode assigns to each protocol. sigrok reads single-bit wires only
  wire uart_rx  = ui_in[3];
  wire spi_miso = ui_in[4];
  wire spi_sclk = uo_out[1];
  wire spi_cs_n = uo_out[2];
  wire spi_mosi = uo_out[3];
  wire uart_tx  = uo_out[4];

  // +protocol_vcd=<file> dumps only the protocol wires below, for the sigrok decoders. The dump
  // starts when the test sets protocol_capture, because sigrok reads an X as a 0
  reg [8*256-1:0] protocol_vcd;
  reg protocol_capture = 1'b0;

  // Dump the signals to a FST file. You can view it with gtkwave or surfer.
  initial begin
    if ($value$plusargs("protocol_vcd=%s", protocol_vcd)) begin
      wait (protocol_capture);
      $dumpfile(protocol_vcd);
      $dumpvars(0, uart_tx, uart_rx, spi_sclk, spi_cs_n, spi_mosi, spi_miso);
    end else begin
      $dumpfile("tb.fst");
      $dumpvars(0, tb);
    end
    #1;
  end

  tt_um_pouyahatami_protocol_emulator user_project (
      .ui_in  (ui_in),    // Dedicated inputs
      .uo_out (uo_out),   // Dedicated outputs
      .uio_in (uio_in),   // IOs: Input path
      .uio_out(uio_out),  // IOs: Output path
      .uio_oe (uio_oe),   // IOs: Enable path (active high: 0=input, 1=output)
      .ena    (ena),      // enable - goes high when design is selected
      .clk    (clk),      // clock
      .rst_n  (rst_n)     // not reset
  );

endmodule
