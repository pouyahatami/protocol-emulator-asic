# Host interface

The host, normally the RP2350 on the demo board, uses SPI to load programs, configure the state
machines (SMs), start and stop them, and move data through their FIFOs. Decisions: ADR-001 to
ADR-004 and ADR-010 in the research repository.

The SMs are not connected yet. Their registers and FIFOs work, but no program runs, `PC`,
`STALLED` and `UNSUPPORTED` read 0, nothing empties a TX FIFO and nothing fills an RX FIFO.

## Pins

| Pin | Direction | Function |
|---|---|---|
| `ui_in[0]` | input | SCLK |
| `ui_in[1]` | input | CS_N, active low |
| `ui_in[2]` | input | MOSI |
| `uo_out[0]` | output | MISO. 0 while CS_N is high |

SPI stays active while SMs are enabled.

## SPI framing

- SPI mode 0: SCLK idles low, MOSI is sampled on the SCLK rising edge, and MISO changes after the
  SCLK falling edge.
- Words are 16 bits, most significant bit first.
- A transfer is the words sent while CS_N is low. CS_N rising ends it and discards a partly received
  word.
- The host must hold CS_N low for the whole transfer.

## Timing

The three inputs pass through two-flip-flop synchronizers, so every limit is in `clk` cycles.

| Parameter | Limit |
|---|---|
| SCLK period | At least 16 `clk` |
| SCLK high time and low time | At least 8 `clk` each |
| Last SCLK rising edge to CS_N rising | At least 3 `clk` |
| CS_N high between transfers | At least 5 `clk` |

There is no limit on the time between words while CS_N stays low.

## Commands

| Command | Words |
|---|---|
| Write | `0x0002`, address, then data words |
| Read | `0x0003`, address, then one dummy word for each word read |
| Any other value | Ignored until CS_N rises |

Read data is on MISO during the matching dummy word.

| Address | Target |
|---|---|
| `0x0000` to `0x00FF` | Instruction memory. Bits 7:6 select the SM, bits 5:0 the word |
| `0x0100` to `0x01FF` | Registers and FIFOs |
| `0x0200` and above | Reserved |

- The low 8 address bits increase after each word and wrap from 255 to 0. The upper byte does not
  change, so a burst never crosses from the memory into the registers.
- At `TXF` and `RXF` the address does not increase, so one burst moves many bytes.
- Unused register addresses and reserved addresses read 0. Writes to them are ignored.

## Global registers

| Address | Name | Access | Bits | Reset |
|---|---|---|---|---|
| `0x0100` | `CTRL` | R/W | `[3:0]` `SM_ENABLE`, one bit per SM. `[7:4]` `SM_RESTART`, write 1 to restart, reads 0 | `0x0000` |
| `0x0101` | `FSTAT` | R | `[3:0]` TX full, `[7:4]` TX empty, `[11:8]` RX full, `[15:12]` RX empty | `0xF0F0` |

- One `CTRL` write changes all enable bits on the same clock.
- `SM_RESTART` resets that SM and both its FIFOs for one clock. It does not change `SM_ENABLE`, the
  configuration or the instruction memory. One write can restart and enable an SM.

## State machine registers

SM *n*, 0 to 3, starts at `0x0110 + 0x10 × n`.

| Offset | Name | Access | Bits | Reset |
|---|---|---|---|---|
| 0 | `CLKDIV` | R/W | `[15:0]` clocks per tick. 0 and 1 both mean every clock | `0x0001` |
| 1 | `WRAP` | R/W | `[4:0]` wrap bottom, `[12:8]` wrap top | `0x1F00` |
| 2 | `SIDESET` | R/W | `[4:0]` first pin, `[10:8]` pin count, `[12]` side-set is optional | `0x0000` |
| 3 | `OUT` | R/W | `[4:0]` first pin, `[11:8]` pin count, `[12]` shift right | `0x1000` |
| 4 | `IN` | R/W | `[4:0]` first pin, `[12]` shift right | `0x1000` |
| 5 | `STATUS` | R | `[4:0]` `PC`, `[8]` `STALLED`, `[9]` `UNSUPPORTED`, `[10]` TX overflow | `0x0000` |
| 8 | `TXF` | W | `[7:0]` byte to send. Reads 0 | |
| 9 | `RXF` | R | `[15]` valid, `[7:0]` received byte | `0x0000` |

- Registers 0 to 4 are locked while the SM is enabled: writes are ignored, and reads work.
- Unused bits are ignored on a write and read 0. Values are not checked against the pin count.

## FIFOs

Each SM has a TX and an RX FIFO of 4 bytes. One SPI word carries one byte.

- **TX full:** the byte is dropped and `STATUS[10]` is set until the SM restarts or the chip resets.
  Write up to 4 bytes when TX is empty, or 1 byte when TX is not full.
- **RX empty:** `RXF` reads `0x0000`, and nothing is removed.
- **RX byte waiting:** `RXF` reads `0x8000` plus the byte. The byte is removed after the 16th SCLK
  rising edge of its word. If CS_N rises before that, the byte stays in the FIFO.
- **RX full:** the SM stalls until the host reads a byte. No flag records input that the SM misses
  while it is stalled.

## Reset

`rst_n` is active low. It ends any transfer, disables every SM, empties the FIFOs and restores the
reset values. It does not change the instruction memory.

`rst_n` passes through a two-flip-flop synchronizer, because it can change at any point in the `clk`
period. The chip enters and leaves reset 2 to 3 `clk` after the pin changes, and every register
changes on the same `clk` edge. Hold `rst_n` low for at least 2 `clk` while `clk` runs.

## Example: UART transmit on SM 0

`P` is the pin number. The values give 115,740 baud with a 50 MHz `clk`: 54 clocks per tick and 8
ticks per bit.

| Transfer (hex words) | Effect |
|---|---|
| `0002 0000 9FA0 F727 6001 0642` | Load the program |
| `0002 0110 0036 0300 1100+P 1100+P` | `CLKDIV`, `WRAP`, `SIDESET` and `OUT` |
| `0002 0100 0011` | Restart and enable SM 0 |
| `0002 0118 0055` | Send byte `0x55` |
