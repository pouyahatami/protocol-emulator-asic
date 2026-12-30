# AI use

**Status: incomplete.** The team has not yet supplied its own account of how it used AI tools. This page
lists only what the repository records at commit
[`11a3229`](https://github.com/pouyahatami/protocol-emulator-asic/commit/11a3229c3dfc20e0ab974e378fb4c11c2440f626),
and how these documents were written.

## Recorded use

The commits below name a Claude model as co-author. Other commits may have used AI tools without
recording it, so this list is a minimum.

| Work | Tool recorded | Commit |
|---|---|---|
| `spi_slave` RTL and its testbench | Claude Opus 5.5 | [`e9101a8`](https://github.com/pouyahatami/protocol-emulator-asic/commit/e9101a8) |
| `bootloader` testbench | Claude Opus 5.5 | [`6f46400`](https://github.com/pouyahatami/protocol-emulator-asic/commit/6f46400) |
| `bootloader` test plan | Claude Opus 5.5 | [`5dbcdb2`](https://github.com/pouyahatami/protocol-emulator-asic/commit/5dbcdb2) |
| Renamed two `bootloader` states | Claude Opus 5.5 | [`348a6b4`](https://github.com/pouyahatami/protocol-emulator-asic/commit/348a6b4) |
| Converted the SRAM declaration to SystemVerilog | Claude Opus 5.5 | [`7c7f940`](https://github.com/pouyahatami/protocol-emulator-asic/commit/7c7f940) |
| Testbench style rules | Claude Opus 5.5 | [`f5889b2`](https://github.com/pouyahatami/protocol-emulator-asic/commit/f5889b2) |
| Simplified the `spi_slave` testbench connections | Claude Opus 5.5 | [`2576a0e`](https://github.com/pouyahatami/protocol-emulator-asic/commit/2576a0e) |
| Early placeholder top level and its tests | Claude Opus 5 | [`371640b`](https://github.com/pouyahatami/protocol-emulator-asic/commit/371640b) |

[AGENTS.md](../AGENTS.md) holds the rules that AI coding agents must follow in this repository. They
cover RTL style, test structure and how results may be reported.

## These documents

Claude Code, with Claude Opus 5.6, wrote these files:

- `README.md`
- `docs/architecture.md`, `docs/isa.md`, `docs/verification.md`, `docs/ai-use.md` and
  `docs/submission.md`
- the logs in `docs/evidence/`, except the layout, which CI built

It read the RTL, tests and CI results, ran the checks in [verification.md](verification.md) again, and
wrote the text from those results.

## Still to be supplied by the team

- [ ] Which tools each person used, and for which parts of the RTL, tests, formal checks and research.
- [ ] Which parts were done without AI.
