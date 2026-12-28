# Guide for judges

This page links each
[competition requirement](https://blog.janestreet.com/protocol-emulator-asic-competition/) to its
evidence. It describes `main` with
[PR #10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10) included, at commit
[`fd4024a`](https://github.com/pouyahatami/protocol-emulator-asic/commit/fd4024af6228017d2519889a27678a495ed548ba).

**In short:** a host can load programs, configure four state machines and queue data over SPI, and the
design passes layout and precheck. The state machine that runs the programs is written and simulated on
a separate branch, but it is not connected, so no protocol works on the chip yet.

## Requirements

| Requirement | Status | Evidence |
|---|---|---|
| Can be reprogrammed to support new protocols | **Not done** | Programs can be loaded, but nothing runs them. [Architecture](architecture.md#what-works-today) |
| UART, SPI and I2C | **Not done** | The SPI port on the chip is only for the host. UART programs pass in simulation of the unmerged [state machine](isa.md#verification) |
| Instruction set documentation | Written for the unmerged state machine | [Instruction set](isa.md) |
| Assembler and example programs | **Not done** | No assembler. [One explained program](isa.md#example-uart-transmit) |
| Architecture documentation | Done for `main` | [Architecture](architecture.md) |
| Documented way to load programs | Done | [Host interface](spec/host-interface.md) |
| Verification write-up | Done for `main` | [Verification](verification.md) |
| Description of AI use | Incomplete | [AI use](ai-use.md) |
| IHP CMOS5L, at most 8x4 tiles | Done | [`info.yaml`](../info.yaml), [layout extract](evidence/layout.txt) |
| Passing layout and precheck | Done | [CI run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974) |
| SRAM power connected, layout matches schematic | Done | [Layout extract](evidence/layout.txt) |
| Gate-level simulation (recommended) | Done, 8 of 8 tests | [CI job](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974/job/161586036555) |
| Public repository, open source | Done | [Apache-2.0 license](../LICENSE) |

Stretch goals: low-speed USB and 10 Mbit Ethernet are **not done**. A
[CRC checker](crc_unit.md) for USB and CAN is written and tested, but it is not part of the chip.

## Suggested reading order

1. [Architecture](architecture.md): what the chip does and how data moves.
2. [Instruction set](isa.md): the seven instructions, and a UART program explained step by step.
3. [Verification](verification.md): results, planted faults and known gaps.
4. [`src/project.v`](../src/project.v): the top level, which connects every block.

## Run the tests

With Python 3, Make and Icarus Verilog 12 installed:

```sh
python -m pip install -r test/requirements.txt
make test
```

Expect four results: `TESTS=8 PASS=8 FAIL=0`, `PASS: crc_unit_tb, all checks passed`,
`PASS: host_regs_tb, all checks passed` and `TESTS=9 PASS=9 FAIL=0`. The other checks need Questa or
SymbiYosys, and [verification.md](verification.md#results) gives their commands and logs.
