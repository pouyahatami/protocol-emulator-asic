# Guide for judges

> [!NOTE]
> **This design is not on `main` yet.** It is in open pull requests
> [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10),
> [#11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11),
> [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12),
> [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) and
> [#15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15), and is described at commit
> [`e0ef3a7`](https://github.com/pouyahatami/protocol-emulator-asic/commit/e0ef3a7784f69be6d44d6e1645373ec1b1a7e023).

This page links each
[competition requirement](https://blog.janestreet.com/protocol-emulator-asic-competition/) to its
evidence.

**In short:** four programmable state machines run UART and SPI programs that a host loads after
fabrication. The programs work in simulation, on the RTL and on the netlist from the layout, and the
design passes layout and precheck at 60 MHz. I2C is not done, and nothing has been tested on hardware.

## Requirements

| Requirement | Status | Evidence |
|---|---|---|
| Can be reprogrammed to support new protocols | Done, in simulation | The same chip runs three protocol programs. [Protocol log](evidence/protocol-gate-level.txt) |
| UART | Done, in simulation | Transmit and receive. [Results](verification.md#protocol-results) |
| SPI | Done, in simulation | Controller, mode 0, messages of 1 to 5 bytes. [Results](verification.md#protocol-results) |
| I2C | **Not done** | It needs [control of pin direction](isa.md#not-supported) |
| Instruction set documentation | Done | [Instruction set](isa.md) |
| Assembler and example programs | Done, in simulation | [Assembler](../firmware/host/ASSEMBLER.md), [programs](../firmware/host/PROGRAMS.md) |
| Architecture documentation | Done | [Architecture](architecture.md) |
| Documented way to load programs | Done | [Host interface](spec/host-interface.md), [host software](../firmware/host/README.md) |
| Verification write-up | Done | [Verification](verification.md) |
| Description of AI use | Incomplete | [AI use](ai-use.md) |
| IHP CMOS5L, at most 8x4 tiles | Done | [`info.yaml`](../info.yaml), [layout extract](evidence/layout.txt) |
| Passing layout and precheck | Done | [CI run](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925) |
| SRAM power connected, layout matches schematic | Done | [Layout extract](evidence/layout.txt) |
| Gate-level simulation (recommended) | Done | 23 chip tests and 27 protocol tests pass. [Log](evidence/gate-level.txt) |
| Tests on an FPGA or demo board | **Not done** | |
| Public repository, open source | Done | [Apache-2.0 license](../LICENSE) |

Stretch goals: low-speed USB and 10 Mbit Ethernet are **not done**. A
[CRC checker](crc_unit.md) for USB and CAN is written and tested, but it is not part of the chip.

Four design choices are [provisional](architecture.md#provisional-choices) and may still change.

## Suggested reading order

1. [Architecture](architecture.md): what the chip does and how a host uses it.
2. [Instruction set](isa.md): the seven instructions, and a UART program explained step by step.
3. [Verification](verification.md): results, planted faults and known gaps.
4. [`src/project.v`](../src/project.v): the top level, which connects every block.

## Run the tests

On Ubuntu 24.04, from the repository root:

```sh
sudo apt-get install iverilog sigrok-cli make python3-venv
python3 -m venv .venv && . .venv/bin/activate
python3 -m pip install -r test/requirements.txt
make test
```

`make test` stops with an error if any test fails. To see only UART and SPI running on the full design,
use `make test-protocol-decode`. The other checks need Questa or SymbiYosys, and
[verification.md](verification.md#results) gives their commands and logs.
