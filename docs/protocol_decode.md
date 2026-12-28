# Protocol checks with sigrok

`test/protocol_decode/` runs the UART and SPI programs on the full design in simulation and decodes
the protocol pins with [sigrok](https://sigrok.org), whose decoders this project did not write. The
decoded bytes must equal the bytes the test sent. A testbench written by the author of the program
can share a misreading of the protocol, for example the wrong bit order. An outside decoder does
not.

I2C is not covered. It needs state machine control of the pin direction, which does not exist yet.

## What a run does

Everything goes through the chip's pins:

1. Load the program over SPI on `ui_in[2:0]` and `uo_out[0]`, and read it back.
2. Write and read back the five configuration registers, then start the state machine.
3. Write the bytes to send to the TX FIFO, and read the received bytes from the RX FIFO.
4. Decode the waveform with sigrok and compare.

| Protocol | Pins | Far end | Compared with what was sent |
|---|---|---|---|
| UART TX | `uart_tx` = `uo_out[4]` | None | Bytes that sigrok decodes |
| UART RX | `uart_rx` = `ui_in[3]` | A sender with its own bit clock | Bytes that sigrok decodes, and bytes from the RX FIFO |
| SPI controller | `spi_sclk` = `uo_out[1]`, `spi_cs_n` = `uo_out[2]`, `spi_mosi` = `uo_out[3]`, `spi_miso` = `ui_in[4]` | A model of an SPI flash memory: identification (`0x9F`) and read (`0x03`) commands | Messages that sigrok decodes in both directions, and bytes from the RX FIFO |

`test/tb.v` gives these pins names as single-bit wires, because sigrok does not read bits of a
vector. The programs come from `firmware/host/program_library.py`, the same source that the board
uses.

Every case also checks for sigrok warnings such as a framing error, unknown (X) levels, the
`UNSUPPORTED` flag and TX overflow. SPI cases check the number of SCK pulses in each message as
well, because sigrok drops the bits of an incomplete byte without a warning.

## Files

| File | Function |
|---|---|
| `run_protocol_checks.py` | Runs the simulations, decodes, compares and prints the result |
| `protocol_cases.py` | The cases and the planted program faults |
| `protocol_tb.py` | The cocotb test that runs one case. It judges only the load. The comparison is in `run_protocol_checks.py` |
| `far_end_models.py` | The UART sender and the SPI memory |
| `sigrok_decode.py` | Calls `sigrok-cli` |
| `waveform.py` | Reads VCD files, measures timing and corrupts copies |
| `measure_protocols.py` | Measures timing errors and the highest rates |

## How to run

```sh
make test-protocol-decode   # part of make test
make measure-protocols      # the tables below, takes much longer
```

`--gates` runs the same checks on `test/gate_level_netlist.v`. `--state-machine N` puts every case
on state machine N. `--clk-hz` overrides the clock, which otherwise comes from `info.yaml`.

The script exits with status 1 and prints `FAIL` on any mismatch, when a simulation does not
complete, and when sigrok is missing or reports an error.

### Tools

- `sigrok-cli`: `sudo apt-get install sigrok-cli`. Set `SIGROK_CLI` to use another path.
- Icarus Verilog 12 or later for RTL. **Gate-level simulation needs version 13 or later.** The IHP
  flip-flop models take their inputs from the delayed outputs of `$setuphold`, which version 12
  leaves undriven, so every flip-flop reads X.

### Two limits of the sigrok VCD reader

libsigrok 0.5.2 returns no samples, with exit status 0, for a VCD file as Icarus writes it, and
reads every wire as 0 before the first timestamp. `sigrok_decode.py` therefore gives it a copy
without the sections before the first timestamp and with time counted from that timestamp. The value
changes and the times between them stay the same.

## Proof that the checks can fail

Each run repeats the comparison on faults and fails if one is missed:

- **Waveform faults:** a copy of a good waveform is changed, for example one inverted bit, a low
  stop bit, a missing or extra SCK pulse, a chip select glitch, an unknown level or a cut capture.
- **Program faults:** one instruction or configuration field is changed before the load, for example
  the bit count, a delay or a shift direction.

## Results

> **These results are for uncommitted designs.** The connected state machines were not committed on
> 2026-12-28, so the tests ran on two copies of the working files, both based on commit `fd4024a`.
> Run everything again on the committed design and replace this section.

| Snapshot | Design | SHA-256 of `src/project.v` starts with |
|---|---|---|
| 1 | The full chip with only state machine 0 connected | `0f96daa60988` |
| 2 | The full chip with all four state machines connected | `bb8de0d1dd04` |

Everything ran at `clk` = 60 MHz with sigrok-cli 0.7.2, libsigrok 0.5.2 and libsigrokdecode 0.5.3.
RTL ran in Icarus Verilog 12 and gate level in version 13.

### Checks

Each run is 27 tests: 7 of the programs, 11 waveform faults and 9 program faults.

| Snapshot | Design level | State machine | Result |
|---|---|---|---|
| 2 | RTL | The one that each case names, which covers all four | PASS, 27 tests |
| 2 | RTL | 1, 2 and 3, each running every case | PASS, 27 tests each |
| 2 | Gate level | The one that each case names | PASS, 27 tests |
| 1 | RTL | 0, running every case | PASS, 27 tests |
| 1 | Gate level | 0, running every case | PASS, 27 tests |
| 1 | RTL | The one that each case names | FAIL, as expected: 16 checks fail because 1 to 3 do not exist |

One state machine runs at a time. No test runs two protocols at once.

### Capability

Measured on RTL with state machine 0. Snapshots 1 and 2 gave identical values.

| Protocol | Instructions | Highest working rate | Timing error | Decoder |
|---|---|---|---|---|
| UART TX, 8N1 | 4 | 3.75 Mbaud, 16 `clk` per bit | -0.16% at 115,200 baud. Worst standard rate: 1.70% | sigrok `uart` |
| UART RX, 8N1 | 5 | 3.75 Mbaud for up to 4 bytes. 1.875 Mbaud without a pause | Accepts a sender bit length error of -3% to +6% | sigrok `uart` |
| SPI controller, mode 0 | 6 for each byte of a message, 30 for 5 bytes | 7.5 MHz, 8 `clk` per bit | None at 1 MHz: every SCK period is 1000.0 ns | sigrok `spi` |

- The highest rates are at 2 `clk` per tick. The instruction SRAM answers one clock after its
  address, so the chip runs `CLKDIV` 0 and 1 at 2 `clk` per tick. All three programs work at those
  settings, but at half the rate that `CLKDIV` = 1 asks for.
- UART RX without a pause is limited by the host, which needs 256 `clk` for each byte at
  SCLK = `clk`/16. With 96 bytes, 2 and 3 `clk` per tick lose bytes, and 4 and 5 do not.
- When the host reads too slowly, the RX FIFO fills and the state machine stalls until there is
  room. It then samples the rest of a frame at the wrong time, so the host receives wrong or
  missing bytes, and no sticky flag records this. With 7 bytes at SCLK = `clk`/16, `CLKDIV` 0, 1
  and 2 give the same wrong last byte, and 3 and 4 give the correct bytes.
- The UART RX error range was measured with 4 bytes back to back, in 1% steps, with one start time
  of the sender, at 16 and 64 `clk` per bit.
- At 7.5 MHz the SPI device must drive MISO within 30 ns of the falling SCK edge, measured in 5 ns
  steps.
- These are cycle-accurate simulations. They contain no gate or pad delay.

### UART TX bit timing

| Baud rate | `clk` per bit | Bit period error | Worst edge error in a frame |
|---|---|---|---|
| 9,600 | 6,248 | -0.03% | 0.3% of a bit |
| 115,200 | 520 | -0.16% | 1.5% of a bit |
| 230,400 | 264 | +1.38% | 12.4% of a bit |
| 460,800 | 128 | -1.70% | 15.3% of a bit |
| 921,600 | 64 | -1.70% | 15.3% of a bit |

The error comes from the divider, which is a whole number of `clk` per tick with 8 ticks per bit.

### SPI controller timing

| Setting | SCK period | Shortest SCK high time | MOSI setup | MOSI hold |
|---|---|---|---|---|
| 1 MHz | 1000.0 ns | 500.0 ns | 500.0 ns | 500.0 ns |
| 2 `clk` per tick | 133.3 ns | 66.7 ns | 66.7 ns | 66.7 ns |

### Gate level

The netlist is the full chip, synthesized by Yosys with the slang reader into IHP SG13CMOS5L cells,
with the behavioral SRAM model. It is before placement and the cell models have no delay, so this
checks the logic and not the timing. The netlist after layout has not been tested.
