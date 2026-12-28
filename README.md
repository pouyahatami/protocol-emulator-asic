# Programmable Protocol Emulator ASIC

An open-source entry for [Jane Street's protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/).

The goal is a chip that emulates hardware protocols, such as UART, SPI and I2C, by running programs that a host loads after fabrication. It targets Tiny Tapeout's IHP 130 nm CMOS5L process and uses 8x4 tiles.

**Judges:** start with the [guide for judges](docs/submission.md).

## Status

| Part | Status on `main` |
|---|---|
| Program loader: a host writes and reads program memory over SPI | Done |
| Program memory: four SRAMs of 64 words by 16 bits | Done |
| Registers and data FIFOs for four state machines | Done |
| Layout and Tiny Tapeout precheck | Pass at [`fd4024a`](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52250214974) |
| CRC checker for USB and CAN | Tested, but not connected to the chip |
| State machines that run the programs | Not done. One is written and simulated on [`pio-sm-rx`](https://github.com/pouyahatami/protocol-emulator-asic/tree/pio-sm-rx), but not merged |
| UART, SPI and I2C on the chip, and an assembler | Not done |

A host can load a program, configure a state machine and queue data, but the chip cannot run a program yet.

## Documents

| Document | Contents |
|---|---|
| [Guide for judges](docs/submission.md) | Each competition requirement and its evidence |
| [Architecture](docs/architecture.md) | Blocks, data flow, pins and limits |
| [Instruction set](docs/isa.md) | Encoding, timing and stalls of the unmerged state machine, with a UART example |
| [Verification](docs/verification.md) | Tests, results and gaps |
| [AI use](docs/ai-use.md) | AI tools and what they were used for |
| [Host interface](docs/spec/host-interface.md) | SPI commands, register map and FIFO rules |
| [Tiny Tapeout datasheet](docs/info.md) | Pins and basic operation |

## Run the tests

With Python 3, Make and Icarus Verilog 12 installed, run from the repository root:

```sh
python -m pip install -r test/requirements.txt
make test
```

This runs the whole-chip, CRC, register and FIFO tests. [Verification](docs/verification.md#results) lists the other checks, which need Questa or SymbiYosys.

## Repository map

```text
docs/             documents and test evidence
src/              RTL and layout configuration
test/             whole-chip and FIFO cocotb tests, and one folder per other testbench
test/formal/      formal properties
info.yaml         Tiny Tapeout metadata and pinout
```

This repository is based on the `cmos5l` branch of the official [Tiny Tapeout IHP Verilog template](https://github.com/TinyTapeout/ttihp-verilog-template). Contributors should read [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md).

Research notes and design decisions are kept in a separate private repository.

## License

Apache-2.0. See [LICENSE](LICENSE).
