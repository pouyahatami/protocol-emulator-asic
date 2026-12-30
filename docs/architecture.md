# Architecture

> [!NOTE]
> **This design is not on `main` yet.** It is in open pull requests
> [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10),
> [#11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11),
> [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12),
> [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) and
> [#15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15), and is described at commit
> [`e0ef3a7`](https://github.com/pouyahatami/protocol-emulator-asic/commit/e0ef3a7784f69be6d44d6e1645373ec1b1a7e023).
> `main` contains only the SPI program loader, the program memory and an unconnected CRC checker.

## Purpose

The chip emulates hardware protocols, such as UART and SPI, by running programs. A host loads the
programs after fabrication, so the same silicon can support a protocol it was not designed for.

## Overview

The chip has four **state machines**. Each one is a small processor that controls pins with exact
timing. A host, normally the RP2350 microcontroller on the demo board, does everything else over SPI:

1. It loads a program into a state machine's memory.
2. It writes the configuration, such as the speed and the pins to use.
3. It starts the state machine.
4. It sends and receives data through two small queues (FIFOs) while the program runs.

The state machines are independent. Each has its own memory, speed, configuration and FIFOs, and one can
be reloaded while the others run.

| Part | Status |
|---|---|
| Program loading, configuration and data transfer over SPI | Done, in simulation |
| Four state machines that run programs on the chip pins | Done, in simulation |
| UART transmit, UART receive and SPI controller programs | Done, in simulation |
| Control of pin direction, which I2C needs | **Not done** |
| Tests on an FPGA or on silicon | **Not done** |

## Blocks

| Block | Source | Function |
|---|---|---|
| Top level | [`project.v`](../src/project.v) | Connects the blocks to the Tiny Tapeout pins |
| `spi_slave` | [`spi_slave.sv`](../src/spi_slave.sv) | Converts SPI bits to 16-bit words, and words to bits |
| `bootloader` | [`bootloader.sv`](../src/bootloader.sv) | Decodes host commands into memory and register accesses |
| `imem_port` | [`imem_port.sv`](../src/imem_port.sv) | Presents the four memories to the host as one 256-word memory. See [imem_port.md](imem_port.md) |
| `host_regs` | [`host_regs.sv`](../src/host_regs.sv) | Registers and FIFOs that the host reads and writes. See [host_regs.md](host_regs.md) |
| `fifo` | [`fifo.sv`](../src/fifo.sv) | A 4-byte queue. Two for each state machine. See [fifo.md](spec/fifo.md) |
| `sm_slot`, 4 copies | [`sm_slot.sv`](../src/sm_slot.sv) | One state machine, and the switch that gives its memory to the host or to the program. See [sm_slot.md](sm_slot.md) |
| `pio_sm`, 4 copies | [`src/pio/`](../src/pio/pio_sm.sv) | The state machine. See [isa.md](isa.md) |
| `i_imem0` to `i_imem3` | IHP macro `RM_IHPSG13_1P_64x16_c2` | Four single-port SRAMs, each 64 words of 16 bits |
| `pin_mux` | [`pin_mux.sv`](../src/pin_mux.sv) | Connects the state machines to the chip pins |
| `sync_2ff` | [`sync_2ff.sv`](../src/sync_2ff.sv) | Brings one asynchronous input into the `clk` domain. Used for every input |

A single-port SRAM does one access per clock. Each state machine has its own SRAM, so one never waits
for another to fetch an instruction.

[`crc_unit.sv`](../src/crc_unit.sv) is in the repository, but it is not in the `info.yaml` source list
and no other module uses it. See [crc_unit.md](crc_unit.md).

## Host interface

A transfer is the group of 16-bit words sent while chip select is low, most significant bit first.

| Command | Words sent by the host | Result |
|---|---|---|
| Write | `0x0002`, address, data words | Each data word is stored, starting at the address |
| Read | `0x0003`, address, one dummy word per word to read | Each stored word is returned during its dummy word |
| Any other opcode | Any | Ignored until chip select rises |

| Address | Target |
|---|---|
| `0x0000` to `0x00FF` | Program memory. Bits 7:6 select the state machine and bits 5:0 the word |
| `0x0100` to `0x01FF` | Registers and FIFOs |
| `0x0200` and above | Reserved. Writes are ignored and reads return 0 |

The low 8 address bits increase after each word and wrap from 255 to 0. The upper byte does not change.
At a FIFO the address does not increase, so one transfer can move many bytes.

### Registers

State machine *n* has its registers at `0x0110 + 0x10 × n`. The bit fields and reset values are in
[host-interface.md](spec/host-interface.md).

| Address | Register | Function |
|---|---|---|
| `0x0100` | `CTRL` | Enables or restarts any set of state machines with one write |
| `0x0101` | `FSTAT` | Full and empty flags of all eight FIFOs |
| Base + 0 | `CLKDIV` | Speed: clocks per program step |
| Base + 1 | `WRAP` | First and last address of the repeated part of the program |
| Base + 2 to + 4 | `SIDESET`, `OUT`, `IN` | Which pins the program uses, and the bit order |
| Base + 5 | `STATUS` | Program counter, stall, unsupported instruction and TX overflow |
| Base + 8, + 9 | `TXF`, `RXF` | Send one byte to the state machine, or take one from it |

- **Configuration is locked while a state machine is enabled.** Writes to it are ignored.
- **A byte written to a full TX FIFO is dropped,** and `STATUS` records it until the next restart.
- **A received byte leaves its FIFO only after the host has all 16 bits of the word.** If chip select
  rises earlier, the byte stays.

## Pins

| Chip pin | State machine pin | Function |
|---|---|---|
| `ui_in[0]` | 0, read only | SPI clock (SCLK) from the host |
| `ui_in[1]` | 1, read only | SPI chip select from the host, active low |
| `ui_in[2]` | 2, read only | SPI data from the host (MOSI) |
| `ui_in[7:3]` | 3 to 7 | Five protocol inputs |
| `uo_out[0]` | 8, read only | SPI data to the host (MISO). Always driven |
| `uo_out[7:1]` | 9 to 15 | Seven protocol outputs. 1 after reset |
| `uio[7:0]` | 16 to 23 | Eight protocol inputs. They cannot be outputs yet |

Any state machine can use any protocol pin.

### Provisional choices

These four choices are implemented and tested, but the project owner has not approved them. They may
change. [pin-interface.md](spec/pin-interface.md) gives the reasons and the alternatives.

| Question | Current behavior |
|---|---|
| How fast can a program run? | One instruction every 2 clocks at most, because the SRAM answers one clock late. `CLKDIV` 0 and 1 run as 2 |
| Which number does each pin have? | The table above |
| What if two state machines drive one pin? | A 0 wins. A stopped state machine keeps its pins at their last level until it is restarted |
| Can the host access the memory of a running state machine? | No. Writes are ignored and reads return 0 |

## Clock and reset

- The whole design uses one clock, `clk`, at 60 MHz (`info.yaml`, `src/config.json`).
- SCLK is not used as a clock. It is sampled by `clk`, which is why its rate is limited.
- Every input passes through a two-flip-flop synchronizer, so a program sees a level 2 clocks late.
- Reset is synchronous and active low. It ends any transfer, drives MISO to 0 and `uo_out[7:1]` to 1,
  disables every state machine, empties the FIFOs and restores the default configuration.
- Reset does not clear the SRAMs. A word is undefined until the host writes it.

## Limits

| Limit | Value |
|---|---|
| Program length | 32 words. Each memory has 64, but the program counter has 5 bits |
| FIFOs | 4 bytes each. One SPI word carries one byte |
| Program speed | 30 million instructions per second for each state machine (calculated: 60 MHz ÷ 2) |
| Host SCLK rate | At most `clk`/16, which is 3.75 MHz, with equal high and low times |
| Chip select high between transfers | At least 5 `clk` cycles |
| Last SCLK rising edge to chip select rising | At least 3 `clk` cycles |
| Host SPI mode | Mode 0 only |
| Time to load all 256 words | About 1.1 ms at the maximum SCLK rate (calculated: 258 words × 16 bits ÷ 3.75 MHz) |

**Receive overrun:** if the host reads too slowly, the RX FIFO fills and the program stalls. Input that
arrives during the stall is lost, and no flag records this.

## Physical result

These numbers come from the layout build of `e0ef3a7` at 60 MHz
([CI run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925),
[extract](evidence/layout.txt)).

| Item | Result |
|---|---|
| Tiles | 8x4, 1724.16 × 710.64 µm |
| Standard cells, without fill | 11,196, of which 860 are flip-flops |
| Area used by the SRAMs and standard cells | 17.5% of the core |
| Worst setup slack at 60 MHz | +2.02 ns (slow corner) |
| Worst hold slack | +0.09 ns (fast corner) |
| Layout versus schematic | Match |
| Tiny Tapeout precheck | Pass |

**Open point:** the timing report lists up to 25 slew, 14 capacitance and 79 fanout violations. The worst
slew is 0.98 ns at an SRAM input, against a library limit of 0.60 ns. Setup and hold still pass, but the
timing at those SRAM pins is less certain until this is fixed.

## Not done

- Control of pin direction. Without it, `uio` pins cannot be outputs and I2C is not possible.
- An I2C program.
- 10 Mbit Ethernet and low-speed USB.
- A connection from `crc_unit` to the rest of the design.
- A flag for a receive overrun.
- Any test on an FPGA, a demo board or silicon.
