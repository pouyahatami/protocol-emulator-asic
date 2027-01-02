# pio_sm formal properties

- Status: P1 to P13 proven by k-induction, with `clkdiv` at most 3.
- Module: [`src/pio/pio_sm.sv`](../../src/pio/pio_sm.sv) and every submodule it instantiates
- Harness: [`pio_sm_formal.sv`](pio_sm_formal.sv), [`pio_sm.sby`](pio_sm.sby)

The harness checks the whole state machine, not one submodule. The instruction word, the FIFO
flags, the input pins, and the configuration are free on every cycle, so the solver may run any
sequence of legal and illegal instructions. The properties cover the RX path: `WAIT PIN`,
`IN PINS`, the ISR, `PUSH`, and the RX FIFO ports, as specified in
[control-fsm.md](../../docs/spec/control-fsm.md).

The harness computes the `IN PINS` result and the `WAIT PIN` level from `pins_in`, `in_base`,
and the old ISR, without using `pio_sm_pins_in`. A mistake in the pin rotation or the ISR shift
therefore shows up as a difference from that reference.

The properties are concurrent SVA, read by the yosys-slang plugin. The open-source flow has no
`|->` or `|=>`, so each "if A then B" is written `!A || B`. Some properties read internal
signals by hierarchical name, such as `dut.commit` and `dut.isr_count`.

## Assumptions

| ID | Assumption | Reason |
|---|---|---|
| A1 | `rst_n = 0` on the first cycle. | Power-up starts in reset. |
| A2 | `clkdiv` is at most 3. | Keeps the covers within the 20-cycle search depth. No property depends on the tick period. |

The configuration may change while the SM is enabled, which the spec forbids. The properties
hold anyway, so the harness does not assume it away.

## Properties

These hold on every cycle after the first.

| ID | Required result |
|---|---|
| P1 | `rxf_push` and `rxf_full` are never 1 together. |
| P2 | `rxf_push` is 1 only when the instruction is a legal `PUSH`: opcode `100` and argument bits `0010_0000`. |
| P3 | `rxf_push` and `txf_pop` are never 1 together. |
| P4 | After a cycle with `rxf_push`, the ISR and its count are 0. |
| P5 | After a cycle without `commit`, the ISR and its count hold. |
| P6 | After a committed `IN`, the ISR equals the reference: the old ISR shifted by `in_bits`, with the bits read from pin `(in_base + i) mod 32` shifted in. Pins 24 to 31 read 0. |
| P7 | A tick in EXEC or STALL with a legal `PUSH` and `rxf_full` high leads to STALL. |
| P8 | A tick in EXEC or STALL with a legal `PUSH` and `rxf_full` low raises `rxf_push` in that cycle. |
| P9 | A tick in EXEC or STALL with a legal `WAIT` whose pin, `(in_base + index) mod 32`, differs from the polarity does not commit. |
| P10 | That tick leads to STALL. |
| P11 | A tick in EXEC or STALL with a legal `WAIT` whose pin matches the polarity commits. |
| P12 | After a committed `WAIT`, the ISR, OSR, their counts, X, and Y hold. |
| P13 | A `WAIT` commits only if its source is PIN. |

P7 and P8 together say a `PUSH` waits exactly while the RX FIFO is full, and pushes on the
first tick after it is not. P9 to P11 say the same for `WAIT` and its pin.

## Cover statements

| ID | Cover target | Purpose |
|---|---|---|
| C1 | `rxf_push` with a non-zero byte | Shows an `IN` followed by a `PUSH` delivers data. |
| C2 | STALL on a legal `PUSH` | Shows P7 is checked. |
| C3 | `rxf_push` while in STALL | Shows a stalled `PUSH` completes. |
| C4 | A committed 8-bit `IN` with `in_base` above 16 and a non-zero input | Shows P6 is checked on a window that reaches the missing pins and wraps. |
| C5 | `rxf_push` with an ISR count of 8 | Shows a full byte is pushed. |
| C6 | A `WAIT` committing from STALL | Shows a waiting `WAIT` is released. |
| C7 | A tick of `WAIT 1` on a matching pin with `in_base + index` at least 32 | Shows P11 is checked on a wrapped pin number. |

Run from `test/formal`, as described in [how-to-verify.md](how-to-verify.md):

```sh
sby -f pio_sm.sby
```

Result on 2026-11-29: `pio_sm_prove` passed basecase and induction, and `pio_sm_cover` reached
C1 to C7. Twelve copies of the RTL, each with one rule broken by hand, all failed
`pio_sm_prove`:

| Change | Caught by |
|---|---|
| No stall on a full RX FIFO | P1 |
| `rxf_push` from `tick` instead of `commit` | P1 |
| `in_data` read from `pins_in` without `in_base` | P6 |
| Pin rotation reversed | P6 |
| Pins 24 to 31 read 1 | P6 |
| `PUSH IfFull` accepted as legal | P2 |
| ISR shift direction flipped | P6 |
| No stall for a `WAIT` whose pin does not match | P9 |
| `WAIT` polarity inverted | P9 |
| `WAIT` index ignored | P9 |
| `WAIT` index cut to 4 bits | P9 |
| Reserved `WAIT` source `11` accepted as legal | P13 |
