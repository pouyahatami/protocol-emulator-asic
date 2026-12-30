# Verification

> [!NOTE]
> **This design is not on `main` yet.** It is in open pull requests
> [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10),
> [#11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11),
> [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12),
> [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) and
> [#15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15).

The full design runs UART transmit, UART receive and SPI controller programs correctly in simulation,
both as RTL and as the gate-level netlist from the layout. Nothing has been tested on hardware, and I2C
is not implemented.

## Results

`make` commands run from the repository root.

### Checks that CI runs

Every result in this table is for commit
[`e0ef3a7`](https://github.com/pouyahatami/protocol-emulator-asic/commit/e0ef3a7784f69be6d44d6e1645373ec1b1a7e023),
at 60 MHz.

| Check | Command | Result | Evidence |
|---|---|---|---|
| Whole chip, RTL | `make test-top` | 24 of 24 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937928), [log](evidence/cocotb-rtl.txt) |
| Whole chip, netlist after layout | CI job `gl_test` | 23 tests pass, 1 is skipped | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925/job/162133948812), [log](evidence/gate-level.txt) |
| UART and SPI decoded by sigrok, RTL | `make test-protocol-decode` | 27 of 27 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937928), [log](evidence/protocol-rtl.txt) |
| UART and SPI decoded by sigrok, netlist after layout | CI job `gl_test` | 27 of 27 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925/job/162133948812), [log](evidence/protocol-gate-level.txt) |
| State machine, its 10 submodules and the FIFO | `make test-units` | 113 of 113 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937928), [log](evidence/cocotb-units.txt) |
| Assembler and host loader | `make test-host` | 146 pass, 8 are skipped. Loader on the RTL: 5 of 5 | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937928), [log](evidence/host-software.txt) |
| Formal, state machine, control and FIFO | `make formal` | Proven for any number of cycles | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937889), [log](evidence/formal.txt) |
| Formal, output shift register | `make formal` | Holds for 20 cycles | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937889), [log](evidence/formal.txt) |
| Layout and Tiny Tapeout precheck | CI workflow `gds` | Pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925), [extract](evidence/layout.txt) |

- The skipped gate-level test forces a signal inside the RTL, which does not exist in the netlist.
- The 8 skipped assembler tests compare it with Raspberry Pi's `pioasm`, which CI does not install.
  [PR #12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12) reports that they pass locally.

### Checks run by hand

These ran at commit
[`fd4024a`](https://github.com/pouyahatami/protocol-emulator-asic/commit/fd4024af6228017d2519889a27678a495ed548ba)
with a 50 MHz clock. The RTL files they test are the same at `e0ef3a7`, and
[PR #11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11) reports that the five
testbenches also pass with a 60 MHz clock.

| Check | Command | Result | Evidence |
|---|---|---|---|
| `spi_slave` with the real loader and memory | `cd test/spi_slave && vsim -c -do "do run.do; quit -f"` | Pass with seeds 1, 2 and 7 | [seed 1](evidence/questa-spi_slave.txt), [seeds 2 and 7](evidence/questa-spi_slave-seeds.txt) |
| `bootloader` with the real registers and memory | Same command in `test/bootloader` | Pass, 12 tests | [log](evidence/questa-bootloader.txt) |
| `imem_port` | Same command in `test/imem_port` | Pass, 316 reads checked | [log](evidence/questa-imem_port.txt) |
| `host_regs` | `make test-host-regs` | Pass, 12 tests | [Icarus](evidence/icarus-host_regs.txt), [Questa](evidence/questa-host_regs.txt) |
| `crc_unit` | `make test-crc-unit` | Pass, 9 tests | [Icarus](evidence/icarus-crc_unit.txt), [Questa](evidence/questa-crc_unit.txt) |
| `spi_slave`, formal | `cd test/formal && sby -f spi_slave.sby` | 2 properties hold for 48 cycles | [log](evidence/formal-spi_slave.txt) |

[PR #15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15) reports that `make test-sm-slot`
and `make test-pin-mux` pass at commit `63d90e2`, which has the same RTL. There is no saved log of those
two.

## Protocol results

These are the measured limits of the three programs, at 60 MHz on the RTL of commit `63d90e2`. They are
from [protocol_decode.md](protocol_decode.md#capability), which gives the method and the full tables. The
command is `make measure-protocols`. It is not part of CI.

| Protocol | Highest working rate | Timing error |
|---|---|---|
| UART transmit, 8 data bits, no parity | 3.75 Mbaud | 0.16% at 115,200 baud. At most 1.70% at the standard rates from 9,600 to 921,600 |
| UART receive, same format | 3.75 Mbaud for up to 4 bytes, 1.875 Mbaud without a pause | Accepts a sender whose bits are 3% short to 6% long |
| SPI controller, mode 0 | 7.5 MHz | None at 1 MHz |

I2C is not implemented. SPI modes 1 to 3 and an SPI peripheral program do not exist.

## How each part is tested

### Protocols

[`test/protocol_decode/`](../test/protocol_decode/protocol_tb.py) runs each program on the full design,
using only the chip pins. The waveforms are decoded by [sigrok](https://sigrok.org), a separate
open-source logic analyzer, and every decoded byte must equal the byte that was sent. A decoder that this
project did not write cannot repeat this project's mistakes about a protocol.

The seven passing cases cover all four state machines, and each program both at a normal rate and at the
fastest divider.

### Four state machines together

[`test_state_machines.py`](../test/test_state_machines.py) checks what can go wrong when programs share a
chip:

- Four different programs run at the same time, each with its own speed and pin.
- One state machine is reloaded while the other three run.
- Two state machines drive one pin, and one reads the output of another.
- The host accesses the memory of a running program, which must not disturb it.
- The chip is reset while programs run.

[`sm_slot_tb.sv`](../test/sm_slot/sm_slot_tb.sv) checks the exact clock of the first instruction and the
tick length. [`pin_mux_tb.sv`](../test/pin_mux/pin_mux_tb.sv) checks all 256 combinations of level and
output enable on each pin.

### Instructions

Each part of the state machine has a testbench that compares it with a Python reference, including
random input. The decoder test tries all 65,536 instruction words. The UART transmit test compares every
tick of one byte with an expected trace.

### Host interface

- [`spi_slave_tb.sv`](../test/spi_slave/spi_slave_tb.sv) covers SCLK from `clk`/16 to `clk`/200, random
  SCLK periods, the minimum chip select times, incomplete words and reset during a transfer.
- [`bootloader_tb.sv`](../test/bootloader/bootloader_tb.sv) tests the command decoder, including transfers
  that are cut off while a FIFO byte is being read. See its
  [test plan](../test/bootloader/test_plan.md).
- [`host_regs_tb.sv`](../test/host_regs/host_regs_tb.sv) reads all 256 register addresses after each
  important step, so a change in the wrong place is also seen.
- [`test/test.py`](../test/test.py) checks all 256 memory words, the registers and the FIFOs through the
  chip pins.

### Formal checks

A formal tool searches every possible input sequence, instead of running chosen examples.

| Module | What is shown | Properties |
|---|---|---|
| `pio_sm` | `wait`, `in` and `push` behave as specified, with `CLKDIV` at most 3 | [list](../test/formal/pio_sm_properties.md) |
| `pio_sm_ctrl` | Every state change of the control logic | [list](../test/formal/pio_sm_ctrl_properties.md) |
| `fifo` | Bytes stay in order, and none is lost without the overflow flag | [list](../test/formal/fifo_properties.md) |
| `pio_sm_osr` | The output shift register, for 20 cycles | [harness](../test/formal/pio_sm_osr_formal.sv) |
| `spi_slave` | No incomplete word is delivered, and MISO is 0 after a transfer, for 48 cycles | [list](../test/formal/spi_slave_properties.md) |

## What the tests caught

### Faults planted on purpose

A test is useful only if it fails when the design is wrong.

**In CI:** 20 of the 27 protocol tests damage a waveform or change one field of a program, and pass only
if the check notices ([log](evidence/protocol-rtl.txt)). All 20 are caught.

**By hand:** each fault below was added to a copy of the design. The `spi_slave`, `bootloader` and
`host_regs` faults ran at `fd4024a` ([log](evidence/planted-faults.txt)), and the state machine faults at
`7fafd09` ([log](evidence/planted-faults-pio_sm.txt)). The RTL of these modules has not changed since.

| Planted fault | Caught by | Result |
|---|---|---|
| The first read uses an old address | `bootloader_tb` | 15 errors |
| A write moves the address by 2 instead of 1 | `bootloader_tb` | 26 errors |
| A received byte is removed before the host has it | `host_regs_tb` | 1 failed check |
| A byte that arrives during an empty read is lost | `host_regs_tb` | 3 failed checks |
| Configuration can change while a state machine is enabled | `host_regs_tb` | 4 failed checks |
| An incomplete word is not discarded | Formal, `spi_slave` | Fails at step 34 |
| MISO is not cleared after a transfer | Formal, `spi_slave` | Fails at step 3 |
| A delay has the wrong length | `pio_sm_tb` | 7 failed tests |
| Side-set is missing during a stall | `pio_sm_tb` | 3 failed tests |
| `jmp x--` stops one loop early | `pio_sm_tb` | 10 failed tests |

The pull requests report larger sets, which were not run again for this document:

| Pull request | Part | Caught |
|---|---|---|
| [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10) | `host_regs` | 105 of 105 |
| [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10) | `bootloader` | 89 of 93. Two missed faults showed gaps, and checks were added. The other two cannot change the behavior |
| [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) | State machine connection | 92 of 93, after checks were added for eight faults that were missed at first. The last one does not change the logic |
| [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12) | Host software | 25 of 26. A check was added for the last one |

### Problems in the real design

- **The layout build failed when the SRAMs were added.** The layout tool had no description of the SRAM
  macro and stopped with error `ORD-2013`
  ([failed run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/43171476258)). Commit
  [`01b2ddf`](https://github.com/pouyahatami/protocol-emulator-asic/commit/01b2ddf) added the macro
  files, placement and power connections.
- **At the fastest setting, the state machine would have executed the wrong instruction.** A review found
  this before the state machine was connected. It expects an instruction in the same clock as its address,
  and the SRAM answers one clock later. A tick now lasts at least 2 clocks
  ([pin-interface.md](spec/pin-interface.md#1-instruction-fetch)).
- **A slow host loses received data without a warning.** The protocol measurements showed that the program
  stalls in the middle of a frame when the RX FIFO is full, and later bytes are wrong. This is documented
  and not fixed ([protocol_decode.md](protocol_decode.md#capability)).
- **A timing limit was tightened.** MISO changes 3 to 4 `clk` cycles after SCLK falls, so a short SCLK low
  time leaves the host little margin. The interface now requires equal high and low times
  ([`2c24bac`](https://github.com/pouyahatami/protocol-emulator-asic/commit/2c24bac)).

## Power connections

Tiny Tapeout projects with an SRAM need an extra step to connect its power. After that step, the final
report states that all shapes on `VPWR` and `VGND` are connected, and the layout matches the schematic
([extract](evidence/layout.txt)). The build log also contains many "unconnected shape" warnings. They
come from the step before the connections are made.

## What is not covered

**Missing features**

- I2C and control of pin direction.
- 10 Mbit Ethernet and low-speed USB. `crc_unit` is tested alone and is not connected to the chip.

**Gaps in the current tests**

- The gate-level tests do not include wire and cell delays.
- The protocol tests run one program at a time. The test with four programs uses this project's own
  checks, not sigrok.
- The `spi_slave`, `bootloader`, `imem_port`, `host_regs`, `crc_unit`, `sm_slot` and `pin_mux` testbenches
  do not run in CI. The whole-chip tests in CI use all of these modules except `crc_unit`.
- All testbenches change the SPI inputs in step with `clk`. A real host is not synchronized to the
  chip.
- There is no formal check of `bootloader`, `host_regs`, `sm_slot` or `pin_mux`, nor of the transmit
  instructions in the complete state machine.
- Several `bootloader` cases are planned but not written. See the
  [test plan](../test/bootloader/test_plan.md).
- Code coverage was not measured.

**Physical checks**

- The timing report lists slew, capacitance and fanout violations. See
  [architecture.md](architecture.md#physical-result).
- Nothing was tested on an FPGA, a demo board or silicon.
