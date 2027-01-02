# fifo formal properties

- Status: P1 to P7 and H1 to H3 proven by k-induction, at the default size of 8 bits by 4
  entries.
- Module: [`src/fifo.sv`](../../src/fifo.sv)
- Harness: [`fifo_formal.sv`](fifo_formal.sv), [`fifo.sby`](fifo.sby)

The harness keeps a reference queue next to the FIFO. The reference is a ring buffer: a head
pointer, a count, and four entries that never move. The FIFO is a shift queue, so the two hold
the same entries in different layouts, and a mistake in the shift logic cannot also appear in
the reference.

The reference follows the agreed behavior:

- A pop on an empty queue does nothing.
- A push fits when the queue is not full, or when a pop on the same clock frees a slot.
- A push that does not fit is dropped and sets overflow, which stays set until reset.
- A push on an empty queue becomes visible on the next cycle.

The properties are concurrent SVA, read by the yosys-slang plugin. The open-source flow has no
`|->` or `|=>`, so each "if A then B" is written `!A || B`. An assertion cannot index an array
in this flow, so the harness first reads array entries into nets.

## Assumptions

| ID | Assumption | Reason |
|---|---|---|
| A1 | `rst_n = 0` on the first cycle. | Power-up starts in reset. |

## Outputs

These hold on every cycle after the first.

| ID | Required result |
|---|---|
| P1 | `empty` is 1 exactly when the reference holds no entries. |
| P2 | `full` is 1 exactly when the reference holds four entries. |
| P3 | `overflow` equals the reference's overflow flag. |
| P4 | When not empty, `pop_data` is the reference's oldest entry. |
| P5 | When empty, `pop_data` is 0. |
| P6 | Once `overflow` is 1, it stays 1 until reset. |
| P7 | After a reset cycle, the FIFO is empty, not full, and has no overflow. |

P1 to P5 compare the outputs with the reference, so together they check order, loss, and
duplication of entries. P6 and P7 state the overflow and reset rules on their own, even though
they also follow from P3.

## Induction helpers

These read the FIFO's internal registers. k-induction may start from any state that passes the
assertions for 20 cycles, including states reset never produces. Without these helpers, it
can start from a state where an entry not yet popped already differs from the reference.

| ID | Required result |
|---|---|
| H1 | The internal `count` equals the reference count. |
| H2 | For each slot `i` below the count, `slot[i]` equals reference entry `head + i`, wrapping at 4. |
| H3 | The reference count is at most 4. The count register is 3 bits wide, so 5 to 7 must be ruled out. |

## Cover statements

| ID | Cover target | Purpose |
|---|---|---|
| C1 | `full` | Shows P2 is checked on a full FIFO. |
| C2 | `overflow` | Shows P3 and P6 are checked after a dropped push. |
| C3 | A push and a pop on a full FIFO, then full with no overflow | Shows the freed slot takes the push. |
| C4 | A push and a pop on an empty FIFO, then not empty | Shows the pop is ignored and the push kept. |
| C5 | Full with the reference head not at entry 0 | Shows the ring wraps, so P4 is checked after shifts. |

Run from `test/formal`, as described in [how-to-verify.md](how-to-verify.md):

```sh
sby -f fifo.sby
```

Result on 2026-11-21: `fifo_prove` passed basecase and induction, and `fifo_cover` reached C1
to C5. Ten copies of the module, each with one rule broken by hand, all failed `fifo_prove`.
