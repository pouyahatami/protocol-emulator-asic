# DE1-SoC prototype

This project runs the RTL of the chip on a Terasic DE1-SoC board (Cyclone V 5CSEMA5F31C6) at 60 MHz.
The chip top level, `tt_um_pouyahatami_protocol_emulator`, is the one that is fabricated. Only the
SRAM macros, the clock and the reset are different.

Status: simulated and built, with positive timing slack. **Not yet run on a board.**

The state machines are not connected to the top level yet, so no protocol runs. The prototype loads
and reads back programs, registers and TX FIFOs over SPI. When the state machines are merged, add
their source files to `de1_soc.qsf` and build again.

## Files

| File | Function |
|---|---|
| `de1_soc_top.sv` | Board top level: pins, switches, LEDs |
| `de1_soc_pll.sv` | 50 MHz to 60 MHz PLL |
| `reset_sync.sv` | Reset from KEY0, the header and the PLL lock |
| `sram_64x16_fpga.sv` | Block RAM with the behavior of the IHP macro |
| `sram_macro_fpga.sv` | Gives that RAM the name and ports of the macro, so `project.v` is unchanged |
| `loader_self_test.sv` | SPI host that checks the chip without external hardware |
| `de1_soc.qsf`, `de1_soc.sdc` | Pin assignments and clock constraints |
| `build.tcl` | Builds the bitstream and checks the result |

## Build

Quartus Prime Lite 18.1 is needed. Give the full path, because another version may be first on the
`PATH`. From this folder, in PowerShell:

```powershell
C:\intelFPGA_lite\18.1\quartus\bin64\quartus_sh.exe -t build.tcl
```

The build takes about 2 minutes and ends with `PASS: de1_soc build, all checks passed`. The
bitstream is `output_files/de1_soc.sof`. Run the script once before you open the project in the
Quartus GUI, because the script makes `generated/host_regs.sv`.

The script fails when:

- the Quartus version is not 18.1
- the four instruction memories are not in block RAM
- any setup, hold, recovery, removal or pulse-width slack is negative

Two properties of Quartus 18.1 need care:

- `src/sram_64x16_bb.sv` must stay out of the project. Quartus takes it as an empty memory, removes
  the loader, and reports no error.
- Quartus accepts a generate loop only between `generate` and `endgenerate` and with a separate
  `genvar` declaration. SystemVerilog makes both optional, and `src/host_regs.sv` omits them. The
  script writes a copy of the file with these lines added and changes nothing else.

## Program the board

Connect the USB-Blaster II port and switch the board on. In this folder:

```powershell
C:\intelFPGA_lite\18.1\quartus\bin64\quartus_pgm.exe -m jtag -o "p;output_files/de1_soc.sof@2"
```

`@2` is the position of the FPGA in the JTAG chain, after the ARM processor. Check it with
`jtagconfig.exe` from the same folder. The configuration is lost when the board is switched off.

## Controls and LEDs

| Control | Function |
|---|---|
| `KEY0` | Reset. Also resets the PLL |
| `SW9` | Up: the self-test drives SPI. Down: the header drives SPI |
| `SW8` | Up: inverts MISO, so that the self-test must fail |

The switches are read only during reset. Set them, then press `KEY0`.

| LED | Function |
|---|---|
| `LEDR0` | PLL locked |
| `LEDR1` | Heartbeat, on and off for 0.28 s each |
| `LEDR2` | Self-test mode |
| `LEDR3` | Self-test running. It takes 6 ms, so this is not visible |
| `LEDR4` | Self-test passed |
| `LEDR5` | Self-test failed |
| `LEDR9` to `LEDR6` | Group of the first wrong word, in binary |

| Group | Check |
|---|---|
| 1 | All 256 memory words, with a different value in each word, and then all bits inverted |
| 2 | `CTRL` and `FSTAT` after reset |
| 3 | Configuration registers of all four state machines |
| 4 | TX FIFO full, overflow and restart |

The self-test writes over the program in the instruction memory. It runs SCLK at `clk`/16, the
fastest legal rate. It is inside the FPGA, so it does not test the header pins.

## Header

> [!WARNING]
> The header pins are 3.3 V only. The header also carries a 5 V supply pin. Connect that pin to
> nothing.

The chip uses `GPIO_0`. The signals are numbered from 0, and the pins of the connector from 1.

| `GPIO_0` signal | Connector pin | Chip pin | Direction |
|---|---|---|---|
| 0 | 1 | `ui_in[0]`, SCLK | input |
| 1 | 2 | `ui_in[1]`, CS_N | input |
| 2 | 3 | `ui_in[2]`, MOSI | input |
| 3 to 7 | 4 to 8 | `ui_in[3]` to `ui_in[7]` | input |
| 8 | 9 | `uo_out[0]`, MISO | output |
| 9 | 10 | `uo_out[1]` | output |
| 10 to 15 | 13 to 18 | `uo_out[2]` to `uo_out[7]` | output |
| 16 to 23 | 19 to 26 | `uio[0]` to `uio[7]` | set by `uio_oe` |
| 24 | 27 | External reset, active low | input |
| 25 | 28 | 1 MHz clock, `clk`/60 | output |

- Connector pins 11 and 29 are expected to carry 5 V and 3.3 V, and pins 12 and 30 ground. This is
  the usual Terasic layout. The manual shows it only in a figure that was not checked, so **measure
  these four pins before you connect anything**.
- The inputs have weak pull-ups. An open CS_N or external reset is inactive.
- `uo_out` drives the header in both modes. Do not connect another output to it.
- With `clk` at 60 MHz, SCLK can be at most 3.75 MHz. The protocol is in
  [host-interface.md](../../docs/spec/host-interface.md).

## Differences from the chip

| Item | Chip | FPGA |
|---|---|---|
| Memory after power-up | Undefined | A fixed non-zero pattern, `0xA5C3 ^ (257 × word)` in each macro |
| Reset | `rst_n` pin | `rst_n` stays low for about 1 ms after the last reset source is released |
| `ena` | From the Tiny Tapeout multiplexer | Always 1 |

The FPGA does not test the IHP SRAM, the timing of the chip or the electrical behavior of its pins.

## Timing constraints

`de1_soc.sdc` constrains the 50 MHz input clock and the PLL output. There are no false paths or
multicycle paths. The switches, `KEY0` and the header have no input or output delays, so Quartus
lists them as unconstrained. The SPI inputs, the switches and the reset are asynchronous and pass
through synchronizers. `ui_in[7:3]` and `uio_in` reach a register without one in the present
placeholder logic of `project.v`.

## Tests

`test/run_de1_soc_tests.sh` runs in WSL with Icarus Verilog and cocotb:

- `test/sram_64x16_fpga` compares the block RAM with the IHP model of the macro on every clock.
- `test/de1_soc_top` runs the board top level around the real chip RTL, with a model of the PLL.
- `test/test.py`, the top-level test of the chip, runs with the block RAM in place of the IHP model.
