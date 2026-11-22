# FIFO

- Status: Proposed. Written: 2026-11-21.
- Scope: one generic synchronous FIFO. The first user is the SM's TX FIFO.
- RTL: [`src/fifo.sv`](../../src/fifo.sv)
- Tests: [`test/fifo_tb.py`](../../test/fifo_tb.py) and
  [`test/formal/fifo_properties.md`](../../test/formal/fifo_properties.md)

## Conventions

- One clock domain. Every register updates on the rising edge of `clk`.
- Signals are active high, except `rst_n`.
- Every output depends only on registers, so it is stable for the whole cycle and does not
  depend on `push` or `pop` in the same cycle.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `DATA_WIDTH` | 8 | Bits per entry. |
| `DEPTH` | 4 | Number of entries. Must be at least 1. |

## Ports

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `clk` | in | 1 | Clock | System clock. |
| `rst_n` | in | 1 | Level, active low | Synchronous reset. While 0, every register takes its reset value. |
| `push` | in | 1 | Level, sampled at the clock edge | Add `push_data` at the back at this edge. |
| `push_data` | in | `DATA_WIDTH` | Sampled at the clock edge | Entry to add when `push = 1`. |
| `full` | out | 1 | From the count register | 1 when the FIFO holds `DEPTH` entries. |
| `pop` | in | 1 | Level, sampled at the clock edge | Remove the oldest entry at this edge. |
| `pop_data` | out | `DATA_WIDTH` | From registers | Oldest entry. 0 while `empty = 1`. |
| `empty` | out | 1 | From the count register | 1 when the FIFO holds no entries. |
| `overflow` | out | 1 | Sticky register | 1 after a push was dropped. Clears only on reset. |

## Storage

The FIFO is a shift queue of `DEPTH` slots and a count from 0 to `DEPTH`. The oldest entry is
always in slot 0, so `pop_data` reads slot 0 with no read pointer. A pop moves every entry down
one slot. A push writes the slot just above the last entry.

## Behavior at each clock edge

| State before the edge | `push` | `pop` | Result after the edge |
|---|---|---|---|
| Any | 0 | 0 | Unchanged. |
| Empty | 0 | 1 | Unchanged. A pop on an empty FIFO does nothing. |
| Empty | 1 | any | `push_data` is the only entry. The pop, if any, does nothing. |
| Neither empty nor full | 1 | 0 | `push_data` is added at the back. |
| Not empty | 0 | 1 | The oldest entry is removed. |
| Not empty | 1 | 1 | The oldest entry is removed and `push_data` is added at the back. The count is unchanged. |
| Full | 1 | 0 | `push_data` is dropped and `overflow` becomes 1. The entries are unchanged. |

A full FIFO accepts a push when a pop on the same edge frees a slot, so `overflow` stays 0
in that case.

## Timing

- A pushed entry appears on `pop_data`, and `empty` falls, on the cycle after the push.
- `pop_data` shows the oldest entry during the cycle in which `pop = 1`. The entry is removed
  at the end of that cycle, and the next entry appears on the following cycle.
- `full` and `empty` change on the edge where the count changes, never within a cycle.

## Reset

`rst_n = 0` at a clock edge clears the count, `overflow`, and every slot to 0. After reset,
`empty = 1`, `full = 0`, `overflow = 0`, and `pop_data = 0`.

## Use as the SM's TX FIFO

The SM ports in [`control-fsm.md`](control-fsm.md), "Ports: TX FIFO", connect as follows:

| SM port | FIFO port |
|---|---|
| `txf_data` | `pop_data` |
| `txf_empty` | `empty` |
| `txf_pop` | `pop` |

`txf_pop` is combinational within the SM. The FIFO's outputs depend only on registers, so the
connection forms no combinational loop. The host side drives `push` and `push_data`.
