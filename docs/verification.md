# Verification

The tests cover what is on `main` with
[PR #10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10) included: the SPI host
interface, the program memory, the registers and FIFOs, and the CRC checker. No state machine is
connected yet, so no emulated protocol has been tested on the chip.

The state machine on branch `pio-sm-rx` has its own tests. Their results are in
[isa.md](isa.md#verification) and are not counted here.

## Results

Every result is for commit
[`fd4024a`](https://github.com/pouyahatami/protocol-emulator-asic/commit/fd4024af6228017d2519889a27678a495ed548ba).
Run `make` commands from the repository root.

| Check | Command | Result | Evidence |
|---|---|---|---|
| Whole chip, RTL | `make test-cocotb` | 8 of 8 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250215120), [log](evidence/cocotb-rtl.txt) |
| Whole chip, gate-level netlist | CI job `gl_test` | 8 of 8 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974/job/161586036555) |
| `spi_slave` with the real loader and memory | `cd test/spi_slave && vsim -c -do "do run.do; quit -f"` | Pass with seeds 1, 2 and 7 | [seed 1](evidence/questa-spi_slave.txt), [seeds 2 and 7](evidence/questa-spi_slave-seeds.txt) |
| `bootloader` with the real registers and memory | Same command in `test/bootloader` | Pass, 12 tests | [log](evidence/questa-bootloader.txt) |
| `host_regs` | `make test-host-regs` | Pass, 12 tests | [Icarus](evidence/icarus-host_regs.txt), [Questa](evidence/questa-host_regs.txt) |
| `fifo` | `make test-fifo` | 9 of 9 tests pass | [log](evidence/cocotb-fifo.txt) |
| `imem_port` | The `vsim` command in `test/imem_port` | Pass, 316 reads checked | [log](evidence/questa-imem_port.txt) |
| `crc_unit` | `make test-crc-unit` | Pass, 9 tests | [Icarus](evidence/icarus-crc_unit.txt), [Questa](evidence/questa-crc_unit.txt) |
| `fifo`, formal | `cd test/formal && sby -f fifo.sby` | Proven for any number of cycles; 5 cover points reached | [log](evidence/formal-fifo.txt) |
| `spi_slave`, formal | `cd test/formal && sby -f spi_slave.sby` | 2 properties hold for 48 cycles; 2 cover points reached | [log](evidence/formal-spi_slave.txt) |
| Layout and Tiny Tapeout precheck | CI workflow `gds` | Pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974), [extract](evidence/layout.txt) |

CI runs only the two whole-chip tests and the layout. The module testbenches and the formal checks were
run by hand, and their logs are in [`evidence/`](evidence/).

## How each part is tested

### Whole chip

[`test/test.py`](../test/test.py) acts as the SPI host and uses the chip pins. It checks:

- **Program memory:** all 256 words, each in the correct SRAM, and transfers across every SRAM boundary.
- **Registers:** every reset value, and separate configuration for each state machine.
- **TX FIFOs:** fill, overflow and restart.
- **SPI timing:** memory and registers at the fastest allowed SCLK and the shortest chip select times.

The gate-level run repeats these tests on the netlist from the layout.

### SPI and loader

- [`spi_slave_tb.sv`](../test/spi_slave/spi_slave_tb.sv) drives the SPI pins. It covers SCLK from
  `clk`/16 to `clk`/200, random SCLK periods, the minimum chip select times, incomplete words, unknown
  opcodes and reset during a transfer. A monitor checks on every clock that MISO changes only when it is
  allowed to.
- [`bootloader_tb.sv`](../test/bootloader/bootloader_tb.sv) tests the command decoder directly,
  including transfers that are cut off while a FIFO byte is being read. Its
  [test plan](../test/bootloader/test_plan.md) lists the implemented and planned cases.
- [`imem_port_tb.sv`](../test/imem_port/imem_port_tb.sv) compares every read with a reference copy of the
  memory.

The testbenches use IHP's own simulation model of the SRAM.

### Registers and FIFOs

- [`host_regs_tb.sv`](../test/host_regs/host_regs_tb.sv) reads all 256 register addresses after each
  important step, so a change in the wrong place is also seen. It plays the state machine's side of the
  FIFOs, which the whole-chip test cannot do yet.
- [`fifo_tb.py`](../test/fifo_tb.py) checks the full and empty cases, then compares random traffic with
  a reference queue on every clock.

### Formal checks

A formal tool searches every possible input sequence, instead of running chosen examples.

- **`fifo`** is proven for any number of cycles: bytes come out in order, none is lost without the
  overflow flag, and the full and empty flags are correct. See
  [fifo_properties.md](../test/formal/fifo_properties.md).
- **`spi_slave`** is checked for 48 cycles. A word is reported only after 16 SCLK rising edges, and MISO
  is 0 one clock after chip select is released. The check places no limit on the SPI inputs. See
  [spi_slave_properties.md](../test/formal/spi_slave_properties.md).

### CRC checker

[`crc_unit_tb.sv`](../test/crc_unit/crc_unit_tb.sv) checks USB CRC5, USB CRC16 and CAN CRC15. For each
one, a correct frame is accepted and a frame with one flipped bit is rejected.

## What the tests caught

### Faults planted on purpose

A test is useful only if it fails when the design is wrong. Each fault below was added to a copy of the
design at `fd4024a` ([log](evidence/planted-faults.txt)).

| Planted fault | Caught by | Result |
|---|---|---|
| The first read uses an old address | `bootloader_tb` | 15 errors |
| A write moves the address by 2 instead of 1 | `bootloader_tb` | 26 errors |
| A received byte is removed before the host has it | `host_regs_tb` | 1 failed check |
| A byte that arrives during an empty read is lost | `host_regs_tb` | 3 failed checks |
| Configuration can change while a state machine is enabled | `host_regs_tb` | 4 failed checks |
| An incomplete word is not discarded | Formal check | Fails at step 34 |
| MISO is not cleared after a transfer | Formal check | Fails at step 3 |

The pull requests report larger sets, which were not run again for this document:

- [PR #10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10): 105 of 105 faults in
  `host_regs` were caught, and 89 of 93 in `bootloader`. Two of the four missed faults showed real gaps
  in the tests, and checks were added for them. The other two cannot change the behavior.
- [PR #4](https://github.com/pouyahatami/protocol-emulator-asic/pull/4): `spi_slave_tb` caught five
  faults, which are not listed there.

### Problems in the real design

- **The layout build failed when the SRAMs were added.** The layout tool had no description of the SRAM
  macro and stopped with error `ORD-2013`
  ([failed run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/43171476258)). Commit
  [`01b2ddf`](https://github.com/pouyahatami/protocol-emulator-asic/commit/01b2ddf) added the macro
  files, placement and power connections.
- **A timing limit was tightened.** MISO changes 3 to 4 `clk` cycles after SCLK falls. A short SCLK low
  time therefore leaves the host little margin. The interface now requires equal high and low times
  ([`2c24bac`](https://github.com/pouyahatami/protocol-emulator-asic/commit/2c24bac)).

The repository has no record of a test finding a functional bug in the merged RTL.

## Power connections

Tiny Tapeout projects with an SRAM need an extra step to connect its power. After that step, the final
report states that all shapes on `VPWR` and `VGND` are connected, and the layout matches the schematic
([extract](evidence/layout.txt)). The build log also contains many "unconnected shape" warnings. They
come from the step before the connections are made.

## What is not covered

**Missing features**

- State machines and protocol programs. They are not on `main`.
- RX FIFOs through the chip pins. Nothing can fill them until a state machine is connected.

**Gaps in the current tests**

- The testbenches change the SPI inputs in step with `clk`. A real host is not synchronized to the chip.
- The formal checks cover only `spi_slave` and `fifo`.
- The gate-level test does not include wire and cell delays.
- Several `bootloader` cases are planned but not written. See the
  [test plan](../test/bootloader/test_plan.md).
- Code coverage was not measured.
- `crc_unit` is tested alone. It is not connected to the chip.

**Physical checks**

- The timing report lists slew, capacitance and fanout violations. See
  [architecture.md](architecture.md#physical-result).
- Nothing was tested on an FPGA or on silicon.
