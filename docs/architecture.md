# Architecture

This document describes `main` with
[PR #10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10) included, at commit
[`fd4024a`](https://github.com/pouyahatami/protocol-emulator-asic/commit/fd4024af6228017d2519889a27678a495ed548ba).

## Purpose

The project goal is a chip that emulates hardware protocols, such as UART, SPI and I2C, by running
programs. A host loads a program after fabrication, so the same silicon can support a protocol it was
not designed for.

## What works today

| Part | Status on `main` |
|---|---|
| Load and read back programs over SPI | Done |
| Program memory, 256 words of 16 bits | Done |
| Configuration, control and status registers for four state machines | Done |
| Data FIFOs, one in each direction for each state machine | Done |
| CRC checker for USB and CAN frames | Written and tested, but not part of the chip |
| State machines that run the programs | **Not done.** One is written on a [separate branch](isa.md) |
| Assembler and protocol programs | **Not done** |

The host side of the chip is complete: a host can load a program, configure a state machine and queue
data. The state machines themselves are not connected, so no program runs and the chip does not emulate
any protocol yet.

## Blocks

| Block | Source | Function |
|---|---|---|
| Top level | [`project.v`](../src/project.v) | Connects the blocks to the Tiny Tapeout pins |
| `spi_slave` | [`spi_slave.sv`](../src/spi_slave.sv) | Converts SPI bits to 16-bit words, and words to bits |
| `sync_2ff` | [`sync_2ff.sv`](../src/sync_2ff.sv) | Brings one asynchronous input into the `clk` domain. Used for each SPI input |
| `bootloader` | [`bootloader.sv`](../src/bootloader.sv) | Decodes host commands into memory and register accesses |
| `imem_port` | [`imem_port.sv`](../src/imem_port.sv) | Presents the four memories as one 256-word memory. See [imem_port.md](imem_port.md) |
| `i_imem0` to `i_imem3` | IHP macro `RM_IHPSG13_1P_64x16_c2` | Four single-port SRAMs, each 64 words of 16 bits |
| `host_regs` | [`host_regs.sv`](../src/host_regs.sv) | Registers and FIFOs that the host reads and writes. See [host_regs.md](host_regs.md) |
| `fifo` | [`fifo.sv`](../src/fifo.sv) | A 4-byte queue. Two for each state machine. See [fifo.md](spec/fifo.md) |

There is one SRAM for each of four planned state machines. A single-port SRAM does one access per
clock, so separate memories let every state machine fetch an instruction on every clock.

[`crc_unit.sv`](../src/crc_unit.sv) is in the repository, but it is not in the `info.yaml` source list
and no other module uses it. See [crc_unit.md](crc_unit.md).

## How data moves

### Commands

A transfer is the group of 16-bit words sent while chip select is low, most significant bit first.

| Command | Words sent by the host | Result |
|---|---|---|
| Write | `0x0002`, address, data words | Each data word is stored, starting at the address |
| Read | `0x0003`, address, one dummy word per word to read | Each stored word is returned during its dummy word |
| Any other opcode | Any | Ignored until chip select rises |

The address selects the target:

| Address | Target |
|---|---|
| `0x0000` to `0x00FF` | Program memory. Bits 7:6 select the SRAM and bits 5:0 the word in it |
| `0x0100` to `0x01FF` | Registers and FIFOs |
| `0x0200` and above | Reserved. Writes are ignored and reads return 0 |

The low 8 address bits increase after each word and wrap from 255 to 0. The upper byte does not change,
so a transfer cannot run from the memory into the registers. At a FIFO the address does not increase, so
one transfer can move many bytes.

### Writing a word

1. The three SPI inputs pass through their synchronizers, which adds two `clk` edges of delay.
2. `spi_slave` samples MOSI on each SCLK rising edge. After 16 bits it drives `rx_word` and raises
   `word_ready` for one clock.
3. `bootloader` writes the word in that clock, to the memory or to `host_regs`, and moves its address.

### Reading a word

- **Program memory:** `bootloader` always fetches one word ahead of the one being sent. The one-clock
  SRAM delay therefore never appears on MISO.
- **Registers and FIFOs:** words are not fetched ahead, because that would remove a FIFO byte that the
  host never reads. A received byte leaves its FIFO only after the host has all 16 bits of the word. If
  chip select rises earlier, the byte stays.

## Registers and FIFOs

[host-interface.md](spec/host-interface.md) is the full register map.

| Register | Function |
|---|---|
| `CTRL` | Enables or restarts any set of state machines with one write |
| `FSTAT` | Full and empty flags of all eight FIFOs |
| `CLKDIV`, `WRAP`, `SIDESET`, `OUT`, `IN` | Configuration, one set for each state machine |
| `STATUS` | Program counter, stall, unsupported instruction and TX overflow |
| `TXF`, `RXF` | Send one byte to a state machine, or take one from it |

- **Configuration is locked while a state machine is enabled.** Writes to it are ignored, so a running
  program never sees a setting change.
- **A byte written to a full TX FIFO is dropped,** and `STATUS` records it until the next restart.
- **SPI stays active while state machines are enabled,** so the host can move data at any time.

Until a state machine is connected, its status bits read 0, nothing empties a TX FIFO and nothing fills
an RX FIFO.

## Clock and reset

- The whole design uses one clock, `clk`. The target is 50 MHz (`info.yaml`, `src/config.json`).
- SCLK is not used as a clock. It is sampled by `clk`, which is why its rate is limited.
- Reset is synchronous and active low. It ends any transfer, drives MISO low, disables every state
  machine, empties the FIFOs and restores the default configuration.
- Reset does not clear the SRAMs. A word is undefined until the host writes it.

## Pins

| Pin | Function |
|---|---|
| `ui_in[0]` | SCLK |
| `ui_in[1]` | Chip select, active low |
| `ui_in[2]` | MOSI |
| `uo_out[0]` | MISO |
| Other inputs | Not used. They drive a placeholder function on `uo_out[7:1]` so the layout tools keep them |
| `uio[7:0]` | Inputs only |

[info.md](info.md) is the pin reference.

## Limits

| Limit | Value |
|---|---|
| Program memory | 64 words per SRAM, 256 in total |
| FIFOs | 4 bytes each. One SPI word carries one byte |
| SCLK rate | At most `clk`/16, with equal high and low times. This is 3.125 MHz at 50 MHz |
| Chip select high between transfers | At least 5 `clk` cycles |
| Last SCLK rising edge to chip select rising | At least 3 `clk` cycles |
| SPI mode | Mode 0 only |
| MISO | Always driven, so it cannot share a bus with another device |
| Time to load all 256 words | About 1.3 ms at the maximum SCLK rate (calculated: 258 words × 16 bits ÷ 3.125 MHz) |

## Physical result

These numbers come from the layout build of `fd4024a`
([CI run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974),
[extract](evidence/layout.txt)).

| Item | Result |
|---|---|
| Tiles | 8x4, 1724.16 × 710.64 µm |
| Standard cells, without fill | 2,834, of which 327 are flip-flops |
| Area used by the SRAMs and standard cells | 8.5% of the core |
| Worst setup slack at 50 MHz | +11.38 ns (slow corner) |
| Worst hold slack | +0.12 ns (fast corner) |
| Layout versus schematic | Match |
| Tiny Tapeout precheck | Pass |

**These numbers will grow.** The tools removed FIFO and register logic that has no effect until a state
machine uses it.

**Open point:** the timing report lists 28 slew, 11 capacitance and 24 fanout violations. The worst slew
is 1.44 ns at an SRAM input, against a library limit of 0.60 ns. Setup and hold still pass, but the
timing at those SRAM pins is less certain until this is fixed.

## Not done

- State machines, instruction fetch and program control on `main`.
- Any emulated protocol, including UART, SPI and I2C.
- Protocol use of the 13 unused input pins, the 7 placeholder outputs and the 8 bidirectional pins.
- A connection from `crc_unit` to the rest of the design.
