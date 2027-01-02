# Instructions for coding agents

Read this file before changing the repository.

## Project

This repository implements a firmware-programmable protocol-emulator ASIC for the Jane Street competition. The target is Tiny Tapeout's IHP 130 nm CMOS5L flow with an 8x4 tile allocation.

The project is in Stage 0. The architecture and ISA are not final. UART, SPI, and I2C are required demonstration workloads, not fixed-function blocks.

## Source priority

When information conflicts, use this order:

1. Official competition rules and the checked-out Tiny Tapeout template.
2. RTL, tests, formal properties, and build configuration in this repository.
3. Accepted specifications under `docs/spec/`.
4. Accepted decision records in the research repository.
5. Proposals, estimates, and old notes.

Flag conflicts and update the lower-priority source.

## Non-negotiable rules

- Do not change the top-level module name or port list without an explicit interface decision and matching updates to `info.yaml`, the testbench, and documentation.
- Do not treat a research proposal as an accepted requirement.
- Preserve unrelated worktree changes.
- Change only files needed for the task.
- Write every document as a Markdown (`.md`) file in this repository.
- Add or update tests with behavioral changes.
- Specify cycle timing, clock domain, stalls, reset behavior, FIFO boundaries, and pin direction for externally visible behavior.
- Never present an estimate as a synthesis, timing, formal, FPGA, or silicon result.
- Do not commit generated build products, such as simulator builds, waveforms, and LibreLane run
  directories, unless the Tiny Tapeout template requires them.

## Diagrams

- Ask the user before generating any diagram. Say what it will show, and wait for approval.
- Make diagrams in documents as images in the Excalidraw hand-drawn style: the Excalidraw font,
  thin black lines, and a white background. Do not add new ASCII or Mermaid diagrams.
- Keep the diagrams of committed documents under `docs/images/`. Commit the `.png` that the document
  shows and the `.excalidraw` source with the same name, so the diagram can be edited later.

## RTL style

- Keep synthesizable design files under `src/`, as required by the template.
- Use `default_nettype none` and restore `default_nettype wire` at the end of compilation units.
- Use explicit widths and avoid implicit nets.
- Declare signals and ports as `logic`. Use `wire` only for a net with more than one driver,
  and keep the top-level port list as the Tiny Tapeout template defines it.
- Connect instance ports with `.*` when the connected signals have the same names as the ports.
  Name only the ports that differ, for example `.*, .tx_word(boot_tx_word)`. Use `.port(signal)`
  for every port only when no signal names match.
- Keep clocked and combinational logic clearly separated.
- The design has one clock domain, `clk`. Bring a signal that is asynchronous to `clk`, such as an
  input pin, in only through a named synchronizer module, for example `sync_2ff`. Never sample it
  with a bare flop.
- Use nonblocking assignments in sequential logic.
- Use the same file header in every source file.
- Keep the module comment to one line that states what the module does. Put the explanation,
  such as address decoding, latency, and key constraints, in a Markdown document under `docs/`,
  not in the source file.
- Avoid multi-line comments. Use one only when a short comment cannot capture a non-obvious
  constraint, such as a timing hazard, and move any longer explanation to the Markdown document.
- Give comments full sentences and explain intent or constraints, not obvious syntax.
- Do not end a code comment with a period. Periods between sentences inside a comment stay.
- Prefer lines at or below 100 characters.
- Use LF line endings and end every text file with a newline.

## Verification

Run the smallest relevant test first, then the complete available regression. Verification is expected to grow through directed simulation, protocol conformance, differential model checking, constrained-random testing, formal properties, gate-level simulation, and physical checks.

A feature is incomplete until intended timing and failure behavior are tested.

Test the corner cases, not only the normal path. Name the hard cases for the block before writing
its tests, such as reset or chip select deasserting in the middle of a transfer, a full or empty
FIFO, and unknown (X) values.

Prove that a testbench can fail. After changing a module or its testbench, break a private copy of
the RTL one line at a time and run the testbench on each copy. For each fault that survives, add a
check that catches it. If no test could ever notice it, list it with the reason in the pull request.
Never list a fault only to make the result look complete.

Do not report a test as passed unless it ran to completion. Read the simulator log, not just the
exit code. If a tool is missing or a flow cannot run, report that and the exact command attempted.

When reporting results, show the simulator log lines that prove them, list the checks that were not
run, and label every estimate as an estimate.

For a bug fix, first show the test failing on the unfixed RTL, explain the cause, and then fix it.
Do not weaken the test to make it pass.

When the RTL and a reference model disagree, fix the RTL unless the model is shown to be wrong; in
that case fix the model and say why.

Name each testbench after the module it tests with a `_tb` suffix, for example `sync_2ff_tb.sv`
for `sync_2ff`. The top-level `test/tb.v` keeps the name the Tiny Tapeout template gives it.

Give testbench tasks, functions, and their arguments clear names that state what they do or
hold, for example `expected_crc` or `test_name`. Do not use vague or abbreviated names such as
`what`, `exp`, or `tmp`.

Do not use banner comments in a testbench, such as a label between two lines of dashes
(`// ----`). Separate sections with a blank line.

Group a testbench's checks into numbered tests. `test/crc_unit/crc_unit_tb.sv` is the reference:

- Start each test with a one-line comment and a matching `$display` header that number the test
  and name the protocol or feature it covers, for example `CRC16 USB`, `CRC5 USB`, or
  `register control` for behavior not tied to a protocol:

  ```systemverilog
  // Test 2, CRC16 USB: the same data packet with bit 3 flipped is rejected
  $display("Test 2: CRC16 USB, data packet with one flipped bit is rejected");
  ```

- Let each test set its own configuration, so it can be read, moved, or removed alone. When a
  test depends on state that the previous test leaves, say so in its comment.
- Do every check in a check task that prints an indented `pass` or `FAIL` line with the check
  name, the actual values, and on failure the expected values. Do not check with inline `if`
  blocks.
- End with one summary line that reports `PASS` or `FAIL` and the number of failed checks.

In a testbench, drive the design's inputs on the falling edge of the clock and check its outputs
on the rising edge. Do not use `#` delays to move stimulus away from a clock edge.

## Open pull requests

Before starting work, review every open pull request that is not yet merged to `main`. Tell the
author of the current work:

- what each open pull request changes and why, in plain terms;
- which of its changes might interfere with the current work, such as edits to the same files,
  renamed or removed modules, ports, or signals, or changed tests and build configuration.

Report these findings and do not change another author's pull request unless asked.

## Repository boundary

Implementation and required submission documents belong here. Literature notes, alternatives, calculations, and unresolved decisions belong in [`pouyahatami/protocol-emulator-research`](https://github.com/pouyahatami/protocol-emulator-research).

## Current commands

From the repository root:

```sh
make test
make clean
```

Replace or extend these commands only when the new flow is checked into the repository and verified.

When running a testbench in Questa with its `run.do`:

- Stop if `vlog` reports an error. `vsim` could then run the last build that worked.
- The Questa Starter license runs one simulation at a time, so do not run simulations in parallel.
