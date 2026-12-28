# Implementation specifications

This directory will contain accepted, implementation-facing specifications.

Accepted documents:

- [`host-interface.md`](host-interface.md) — program loading, configuration, FIFO access, and status.
- [`control-fsm.md`](control-fsm.md) — one SM's ports, internal signals, and control FSM.

Proposed documents:

- [`fifo.md`](fifo.md) — the synchronous FIFO used by the state machines.
- [`pin-interface.md`](pin-interface.md) — pin numbers, shared pins, instruction fetch, and memory ownership.

Planned documents:

- `architecture.md` — block boundaries, state, clocks, and reset behavior.
- `isa.md` — instruction encodings, semantics, and exact cycle timing.

Research proposals are not specifications. A document belongs here only after the corresponding decision is accepted and the behavior can be tested.
