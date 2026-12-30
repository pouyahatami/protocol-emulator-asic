## How it works

This project is a programmable engine for deterministic pin input/output. Four state machines each run a small program that a host loads over SPI. The programs, not fixed hardware, implement the protocols.

A state machine executes a subset of the RP2040 PIO instructions: `JMP` (always and `X--`), `WAIT PIN`, `IN PINS`, `OUT PINS`, `PUSH`, `PULL`, and `SET X` or `SET Y`, with delays and side-set. Each one has its own instruction memory, clock divider, pin configuration, and a TX and an RX FIFO of 4 bytes. One tick lasts at least 2 clocks. The instruction set is in `docs/spec/control-fsm.md`, and the pin rules are in `docs/spec/pin-interface.md`.

The instruction memory is four IHP `RM_IHPSG13_1P_64x16_c2` macros, `i_imem0` to `i_imem3`, one per state machine. Each is a single-port static RAM of 64 words of 16 bits with a synchronous read. The loader sees them as one 256-word memory: address bits 7:6 select the macro and bits 5:0 the word in it. The memory contents are not reset, so a word is undefined until it has been written.

### Pins

| Pin | Function |
|---|---|
| `ui_in[0]` | SPI SCLK from the host |
| `ui_in[1]` | SPI chip select from the host, active low |
| `ui_in[2]` | SPI MOSI from the host |
| `uo_out[0]` | SPI MISO to the host. Low while chip select is high |
| `ui_in[7:3]` | State machine pins 3 to 7, inputs |
| `uo_out[7:1]` | State machine pins 9 to 15, outputs. High after reset |
| `uio[7:0]` | State machine pins 16 to 23. Inputs only, because no instruction controls the pin direction yet |

The pin assignment of the host interface follows ADR-004 in the research repository. SPI stays active while state machines are enabled. Any state machine can use any of the other pins. When two of them drive the same output, a 0 wins.

### SPI protocol

The interface is SPI mode 0: SCLK idles low, and both sides sample on the rising edge. Words are 16 bits, most significant bit first. SCLK must be at most `clk`/16, with equal high and low times. Chip select must stay high for at least 5 `clk` cycles between transfers, and must rise at least 3 `clk` cycles after the last rising SCLK edge.

Each transfer starts with an opcode word, then an address word. The upper byte of the address selects the target:

| Address | Target |
|---|---|
| `0x0000` to `0x00FF` | Instruction memory |
| `0x0100` to `0x01FF` | Registers and FIFOs |
| `0x0200` and above | Reserved. Writes are ignored and reads return 0 |

| Opcode | Transfer | Effect |
|---|---|---|
| `0x0002` | Opcode, address, then any number of data words | Writes the data words to consecutive addresses, starting at the address |
| `0x0003` | Opcode, address, then one word per word to read | Returns the word at the address while the host sends the first word after the address, then the following words in order. The words the host sends are ignored |

The low 8 address bits increase after each word and wrap from 255 to 0; the upper byte does not change. At a FIFO address the address stays the same. Raising chip select ends the transfer; a word that is not complete when chip select rises is discarded. An unknown opcode is ignored until chip select rises.

The registers, the FIFO rules and all timing limits are in `docs/spec/host-interface.md`.

### Reset

The reset is synchronous and active low. Reset ends any transfer, drives MISO low and `uo_out[7:1]` high, disables every state machine, empties the FIFOs and restores the default configuration. It does not change the memory contents.

## How to test

Run the cocotb tests in `test/` with `make test`. They play the host over SPI: they write all 256 words, check that each word is stored in the macro its address selects, read all 256 words back, run bursts across each boundary between macros and from word 255 to word 0, write and read the configuration registers, fill the TX FIFOs, and check the reset state. They then run UART transmit, UART receive and other programs on all four state machines at once and check the pins.

The modules have their own testbenches in `test/host_regs`, `test/imem_port`, `test/bootloader`, `test/spi_slave`, `test/sm_slot` and `test/pin_mux`. Run each from its folder with `vsim -do run.do`.

## External hardware

A host microcontroller with an SPI controller, such as the RP2350 on the demo board, connected to `ui_in[2:0]` and `uo_out[0]`. The UART example uses `uo_out[4]` to transmit and `ui_in[3]` to receive, which are the pins of the first Tiny Tapeout UART-to-USB pair.
