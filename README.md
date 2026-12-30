# Programmable Protocol Emulator ASIC

An open-source entry for [Jane Street's protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/).

The chip emulates hardware protocols, such as UART and SPI, by running small programs that a host loads after fabrication. It has four independent state machines and an instruction set based on the RP2040's programmable I/O. It targets Tiny Tapeout's IHP 130 nm CMOS5L process and uses 8x4 tiles.

**Judges:** start with the [guide for judges](docs/submission.md).

## Status

> [!NOTE]
> **Most of this design is not on `main` yet.** It is in open pull requests [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10), [#11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11), [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12), [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) and [#15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15).

| Part | Status | Where |
|---|---|---|
| Program loader over SPI, and program memory | Done | `main` |
| Registers and data FIFOs for the host | Done, in simulation | #10 |
| Four state machines on the chip pins | Done, in simulation | #13 |
| UART and SPI controller programs, and an assembler | Done, in simulation | #12, checked in #15 |
| Layout and Tiny Tapeout precheck at 60 MHz | [Pass](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/52406937925) | #15 |
| I2C and control of pin direction | Not done | |
| Low-speed USB and 10 Mbit Ethernet | Not done | |
| Tests on an FPGA, a demo board or silicon | Not done | |

## Documents

| Document | Contents |
|---|---|
| [Guide for judges](docs/submission.md) | Each competition requirement and its evidence |
| [Architecture](docs/architecture.md) | Blocks, host interface, pins and limits |
| [Instruction set](docs/isa.md) | Encoding, timing and stalls, with explained programs |
| [Verification](docs/verification.md) | Tests, results and gaps |
| [AI use](docs/ai-use.md) | AI tools and what they were used for |
| [Host interface](docs/spec/host-interface.md) | SPI commands, register map and FIFO rules |
| [Host software](firmware/host/README.md) | Loader, [assembler](firmware/host/ASSEMBLER.md) and [example programs](firmware/host/PROGRAMS.md) |
| [Tiny Tapeout datasheet](docs/info.md) | Pins and basic operation |

## Run the tests

On Ubuntu 24.04, from the repository root:

```sh
sudo apt-get install iverilog sigrok-cli make python3-venv
python3 -m venv .venv && . .venv/bin/activate
python3 -m pip install -r test/requirements.txt
make test
```

`make help` lists the smaller targets. [Verification](docs/verification.md#results) lists the checks that need Questa or SymbiYosys.

## Repository map

```text
docs/                   documents and test evidence
docs/spec/              detailed specifications
firmware/host/          loader, assembler and example programs
src/                    RTL and layout configuration
src/pio/                the state machine
test/                   tests of the whole chip and of each module
test/formal/            formal properties
test/protocol_decode/   UART and SPI checks with sigrok
info.yaml               Tiny Tapeout metadata and pinout
```

This repository is based on the `cmos5l` branch of the official [Tiny Tapeout IHP Verilog template](https://github.com/TinyTapeout/ttihp-verilog-template). Contributors should read [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md).

Research notes and design decisions are kept in a separate private repository.

## License

Apache-2.0. See [LICENSE](LICENSE). The UART programs come from Raspberry Pi's pico-examples and are under the [BSD 3-Clause license](firmware/host/LICENSES/BSD-3-Clause-pico-examples.txt).
