# SM module and control FSM

- Status: Accepted.
- Written: 2026-10-24. Accepted: 2026-10-25.
- Scope: one SM, the subset needed for UART TX, plus `WAIT PIN`, `IN PINS`, and `PUSH` for
  UART RX.
- Related: the UART TX program, SM requirements, ADR-001 (SM count), and the RP2040 PIO note in
  [`protocol-emulator-research`](https://github.com/pouyahatami/protocol-emulator-research).
  The SM module and control FSM diagrams live there too.
- RTL: [`src/pio/pio_sm_ctrl.sv`](../../src/pio/pio_sm_ctrl.sv) implements the control FSM,
  [`src/pio/pio_sm_clkdiv.sv`](../../src/pio/pio_sm_clkdiv.sv) the clock divider,
  [`src/pio/pio_sm_pc.sv`](../../src/pio/pio_sm_pc.sv) the PC and `next_pc`,
  [`src/pio/pio_sm_decode.sv`](../../src/pio/pio_sm_decode.sv) the decoder,
  [`src/pio/pio_sm_delay.sv`](../../src/pio/pio_sm_delay.sv) the delay counter,
  [`src/pio/pio_sm_scratch.sv`](../../src/pio/pio_sm_scratch.sv) the X and Y registers,
  [`src/pio/pio_sm_osr.sv`](../../src/pio/pio_sm_osr.sv) the OSR,
  [`src/pio/pio_sm_isr.sv`](../../src/pio/pio_sm_isr.sv) the ISR,
  [`src/pio/pio_sm_pins.sv`](../../src/pio/pio_sm_pins.sv) the pin outputs,
  [`src/pio/pio_sm_pins_in.sv`](../../src/pio/pio_sm_pins_in.sv) the input pin view, and
  [`src/pio/pio_sm.sv`](../../src/pio/pio_sm.sv) the SM wrapper.
  [`src/pio/pio_pkg.sv`](../../src/pio/pio_pkg.sv) holds the opcode and field encodings they
  share.

Raspberry Pi does not publish PIO's internal FSM. This design reconstructs the behavior the
datasheet describes: one instruction per tick, stalls, delays, side-set, and wrap.

## Conventions

- One clock domain. Every register updates on the rising edge of `clk`.
- Signals are active high, except `rst_n`.
- **Registered** means the signal is a flop output and is stable for the whole cycle.
  **Combinational** means it is computed from registers and inputs within the same cycle.
- Configuration inputs must not change while `enable = 1`. Behavior is undefined if they do.
- A **tick** is one SM step. With `clkdiv = 54`, one tick happens every 54 clocks.

## SM module

The SM module (`pio_sm`) contains the clock divider, decoder, stall check, control FSM, delay
counter, PC logic, and datapath. The instruction memory, FIFOs, and pin mux sit outside the
module and connect through its ports.

### Ports: clock, reset, control

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `clk` | in | 1 | Clock | System clock, 60 MHz. |
| `rst_n` | in | 1 | Level, active low | Reset. Already synchronized at the top level. While 0, every register takes its reset value. |
| `enable` | in | 1 | Level | 1 = run, 0 = stop. Takes effect on the next clock, not the next tick. |

### Ports: configuration

All static while `enable = 1`.

| Port | Dir | Width | Range | Meaning |
|---|---|---|---|---|
| `clkdiv` | in | 16 | 0–65535 | Clocks per tick. In `pio_sm`, 0 and 1 both mean a tick every clock. On the chip, `sm_slot` raises 0 and 1 to 2, so a tick lasts at least 2 clocks (ADR-011). |
| `wrap_top` | in | 5 | 0–31 | After the instruction at this address, PC goes to `wrap_bottom` unless a jump is taken. |
| `wrap_bottom` | in | 5 | 0–31 | Wrap target. |
| `sideset_count` | in | 3 | 0–5 | Number of side-set pins. |
| `sideset_opt` | in | 1 | 0–1 | 1 = side-set is optional. The top bit of the delay/side field then says whether this instruction uses it. |
| `sideset_base` | in | 5 | 0–23 | First side-set pin. Side-set pin i is `sideset_base + i`. |
| `out_base` | in | 5 | 0–23 | First OUT pin. |
| `out_count` | in | 4 | 0–8 | Number of OUT pins. |
| `shift_right` | in | 1 | 0–1 | 1 = OSR shifts right, so `OUT` sends the LSB first. |
| `in_base` | in | 5 | 0–31 | First IN pin. IN bit i reads pin `in_base + i`, modulo 32. |
| `in_shift_right` | in | 1 | 0–1 | 1 = ISR shifts right, so new bits enter at the top and `IN` captures an LSB-first byte. Separate from `shift_right`, as on RP2040. |

`sideset_count + sideset_opt` must be at most 5.

### Ports: instruction memory

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `imem_addr` | out | 5 | Registered (= PC) | Address of the current instruction. |
| `imem_data` | in | 16 | Combinational | Instruction at `imem_addr`, valid in the same cycle. |

This interface assumes `imem_data` is valid in the same cycle as `imem_addr`. The SRAM returns
data one clock later. ADR-011 keeps that delay: the PC addresses the SRAM directly, and a chip
tick lasts at least 2 clocks. `sm_slot` raises `CLKDIV` 0 and 1 to 2 before they reach `pio_sm`.
The new instruction is valid before the last clock of the tick, when the instruction executes.

### Ports: TX FIFO

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `txf_data` | in | 8 | From the FIFO | Oldest byte in the FIFO. Valid only when `txf_empty = 0`. |
| `txf_empty` | in | 1 | From the FIFO | 1 = nothing to send. |
| `txf_pop` | out | 1 | Combinational, one-cycle pulse | Remove the oldest byte at this clock edge. `txf_pop = commit && is_pull`. |

### Ports: RX FIFO

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `rxf_data` | out | 8 | Registered (= `isr`) | Byte to add to the FIFO. Sampled by the FIFO only when `rxf_push = 1`. |
| `rxf_push` | out | 1 | Combinational, one-cycle pulse | Add `rxf_data` at this clock edge. `rxf_push = commit && is_push`. |
| `rxf_full` | in | 1 | From the FIFO | 1 = no room. A blocking `PUSH` stalls while it is 1. |

`rxf_push` is never 1 while `rxf_full = 1`, because the stall check holds the `PUSH` instead,
so the FIFO's overflow flag cannot be set by this SM.

### Ports: pins and status

| Port | Dir | Width | Type | Meaning |
|---|---|---|---|---|
| `pins_in` | in | 24 | Synchronized | Pin levels after the top level's 2-flop synchronizers, so 2 clocks old. Read by `IN PINS` and `WAIT PIN`. |
| `pins_out` | out | 24 | Registered | Value this SM wants on each pin. Reset: all 1, so UART TX idles high. |
| `pins_oe` | out | 24 | Registered | 1 = this SM drives the pin. Reset: all 0. Only matters on the 8 bidirectional pins. |
| `stalled` | out | 1 | From state register | 1 while the FSM is in STALL. |
| `pc` | out | 5 | Registered | Current PC, for the host and tests. Same as `imem_addr`. |
| `unsupported` | out | 1 | Sticky register | 1 after EXEC or STALL sees a v0-illegal instruction. Clears only on reset. |

The pin buses cover all 24 Tiny Tapeout pins. SM pin 0 to 7 are `ui_in`, 8 to 15 are `uo_out`,
and 16 to 23 are `uio` (ADR-012). The top-level pin mux lets a 0 win when two SMs share a pin
(ADR-013). A stopped SM holds its pins until restart.

### Internal signals

**Clock divider**

| Signal | Width | Type | Meaning |
|---|---|---|---|
| `div_cnt` | 16 | Register | Counts clocks within a tick. Held at 0 while `enable = 0` or `active = 0`. |
| `tick` | 1 | Combinational | `enable && active && (clkdiv <= 1 \|\| div_cnt == clkdiv - 1)`. `div_cnt` returns to 0 on a tick. |

`active` comes from the control FSM and is 0 only in DISABLED, so the divider starts counting
on the first clock in EXEC. In `pio_sm`, the first tick therefore falls on the `max(clkdiv, 1)`-th
clock in EXEC, for every value of `clkdiv`. On the chip, `sm_slot` raises `clkdiv` 0 and 1 to 2
before they reach `pio_sm` (ADR-011).

**Decoder.** Combinational from `imem_data`. `op`, `ds_field`, and `args` stay inside the
decoder. Every other module sees an instruction only through its `is_*` flag and the
argument fields, and at most one flag is 1.

| Signal | Width | Bits | Meaning |
|---|---|---|---|
| `op` | 3 | `[15:13]` | Opcode: `000` JMP, `001` WAIT, `010` IN, `011` OUT, `100` PUSH/PULL, `111` SET. |
| `is_jmp` | 1 | `op == 000` | Instruction is `JMP`. |
| `is_wait` | 1 | `op == 001` | Instruction is `WAIT`. |
| `is_in` | 1 | `op == 010` | Instruction is `IN`. |
| `is_out` | 1 | `op == 011` | Instruction is `OUT`. |
| `is_push` | 1 | `op == 100 && !args[7]` | Instruction is `PUSH`. |
| `is_pull` | 1 | `op == 100 && args[7]` | Instruction is `PULL`. |
| `is_set` | 1 | `op == 111` | Instruction is `SET`. |
| `ds_field` | 5 | `[12:8]` | Delay/side-set field. |
| `args` | 8 | `[7:0]` | Opcode-specific arguments. |
| `side_en` | 1 | From `ds_field` | This instruction drives side-set. `ds_field[4]` if `sideset_opt`, else `sideset_count > 0`. |
| `side_val` | 0–5 | From `ds_field` | Side-set value: the `sideset_count` bits below the opt bit. |
| `delay_val` | 0–5 | From `ds_field` | The low `5 − sideset_count − sideset_opt` bits. |
| `jmp_cond` | 3 | `args[7:5]` | `000` always, `010` X-- (jump if X ≠ 0). |
| `jmp_addr` | 5 | `args[4:0]` | Jump target. |
| `wait_pol` | 1 | `args[7]` | `WAIT` polarity: the level to wait for. |
| `wait_src` | 2 | `args[6:5]` | `WAIT` source. `00` GPIO, `01` PIN, `10` IRQ. Only PIN is supported. |
| `wait_index` | 5 | `args[4:0]` | `WAIT PIN` index, relative to `in_base`. |
| `set_dest` | 3 | `args[7:5]` | `001` X, `010` Y, `000` pins. |
| `set_data` | 5 | `args[4:0]` | Immediate value. |
| `out_dest` | 3 | `args[7:5]` | `000` pins. |
| `out_bits` | 5 | `args[4:0]` | Bits to shift out, 1–8. 0 and values above 8 are unsupported in v0. On RP2040, 0 encodes the full width; that meaning is deferred to the OSR-width parameter. |
| `in_src` | 3 | `args[7:5]` | `IN` source. `000` pins. |
| `in_bits` | 5 | `args[4:0]` | Bits to shift in, 1–8. 0 and values above 8 are unsupported in v0, as for `out_bits`. |
| `block` | 1 | `op == 100 && args[5]` | Blocking `PUSH` or `PULL`. 0 for every other opcode. Non-blocking is not in v0. |
| `unsup_instr` | 1 | All fields | 1 when the instruction is outside the v0 subset in the table below. |

With UART TX settings (`sideset_opt = 1`, `sideset_count = 1`): `ds_field[4]` is `side_en`,
`ds_field[3]` is `side_val`, and `ds_field[2:0]` is `delay_val`.

**Stall check, delay counter, PC**

| Signal | Width | Type | Meaning |
|---|---|---|---|
| `stall` | 1 | Combinational | `(is_pull && block && txf_empty) \|\| (is_push && block && rxf_full) \|\| (is_wait && !wait_cond)`. |
| `wait_cond` | 1 | Combinational | `pins_rel[wait_index] == wait_pol`. The `WAIT` may complete this tick. |
| `delay_cnt` | 5 | Register | Delay ticks left. Reset 0. |
| `delay_last` | 1 | Combinational | `delay_cnt == 1`. |
| `pc` | 5 | Register | Reset 0. ← `next_pc` when `pc_advance = 1`, else holds. |
| `jump_taken` | 1 | Combinational | `is_jmp` and the condition holds, tested on X before decrementing. |
| `next_pc` | 5 | Combinational | `jmp_addr` if `jump_taken`. Else `wrap_bottom` if `pc == wrap_top`. Else `pc + 1`. |

**Unsupported instructions (v0).** Anything not in this list is `unsup_instr`:

| Instruction | Legal when |
|---|---|
| JMP | `jmp_cond` is always (`000`) or X-- (`010`) |
| WAIT | source is PIN (`01`), with either polarity and any index 0–31 |
| IN | source is pins (`000`) and `in_bits` is 1–8 |
| OUT | dest is pins (`000`) and `out_bits` is 1–8 |
| PUSH | `args == 0010_0000`: blocking, IfFull (`args[6]`) clear, reserved `args[4:0]` zero |
| PULL | `args == 1010_0000`: blocking, IfEmpty (`args[6]`) clear, reserved `args[4:0]` zero |
| SET | dest is X (`001`) or Y (`010`) |

WAIT GPIO, WAIT IRQ, the reserved WAIT source `11`, MOV, IRQ, IN from any source but pins, non-blocking PUSH or PULL, PUSH IfFull, PULL
IfEmpty, PUSH or PULL with reserved bits set, SET PINS, other JMP conditions, and IN or OUT bit
counts outside 1–8 are illegal in v0. The decoder computes
`unsup_instr`. The FSM holds PC in EXEC with no strobes, so side-set does not
apply. `unsupported` sets on the next clock while `enable && on_instr && unsup_instr`, even
before the first tick, and stays 1 until reset. Disable does not clear it. A host write-1-to-clear
is not defined yet.

**Datapath registers.** Written only when `commit = 1`, except side-set.

| Register | Width | Reset | Written by |
|---|---|---|---|
| `osr` | 8 | 0 | `PULL`: ← `txf_data`. `OUT`, any destination: shifted by `out_bits` in the `shift_right` direction, filling with zeros. |
| `osr_count` | 4 | 0 | `PULL`: ← 0. `OUT`: += `out_bits`, saturating at 8. |
| `isr` | 8 | 0 | `IN`: shifted by `in_bits` in the `in_shift_right` direction, taking the new bits from `in_data`. `PUSH`: ← 0. |
| `isr_count` | 4 | 0 | `IN`: += `in_bits`, saturating at 8. `PUSH`: ← 0. |
| `x` | 8 | 0 | `SET X`: ← `set_data`. `JMP X--`: ← `x − 1`, every time it commits. |
| `y` | 8 | 0 | `SET Y`. Unused by UART TX. |
| `pins_out` | 24 | All 1 | `OUT PINS`: pin `out_base + i` ← `out_data[i]`. Side-set: pin `sideset_base + i` ← `side_val[i]` when `sideset_en && side_en`. Side-set wins if both hit one pin. |

`out_data` is the `out_bits` bits an `OUT` shifts out, taken from the OSR before the shift and
right-aligned: the low bits when `shift_right = 1`, the high bits when `shift_right = 0`. This
matches RP2040, where a left shift sends the MSB first.

Pin rules, following RP2040:

- `OUT PINS` always writes `out_count` pins. `out_data` is 0 above `out_bits`, so pins past
  `out_bits` are driven low.
- Pin numbers `out_base + i` and `sideset_base + i` wrap modulo 32. Pins 24 to 31 do not exist,
  so writes to them are dropped.
- Side-set needs only `sideset_en && side_en`, not `commit`, so it also applies on stalled ticks.
- `pins_oe` stays 0, because no v0 instruction writes pin directions.
- `SET PINS` is not supported yet. It needs its own base and count configuration, which this
  spec does not define.

### Input shift register and input pins

`IN` with `n = in_bits` follows RP2040:

- `in_shift_right = 1`: `isr ← (isr >> n) | (in_data[n-1:0] << (8 − n))`. New bits enter at the
  top, so eight `IN PINS, 1` capture an LSB-first byte, as UART sends it.
- `in_shift_right = 0`: `isr ← (isr << n) | in_data[n-1:0]`. New bits enter at the bottom.

`in_data` is 8 bits, right-aligned. Bits at and above `in_bits` are ignored. `in_bits` is 1–8.
0 and values above 8 are illegal, as for `OUT`. `PUSH` sends `isr` to the RX FIFO as
`rxf_data` and clears `isr` and `isr_count` on the same edge. `IN` and `PUSH` are both written
only on `commit`, and never commit on the same edge, because they are different opcodes.

There is no autopush. A program empties the ISR with an explicit `PUSH`.

The input pin view is combinational from `pins_in` and `in_base`:

| Signal | Width | Meaning |
|---|---|---|
| `pins_rel` | 32 | `pins_rel[i]` = pin `(in_base + i) mod 32`. Pins 24 to 31 do not exist and read 0. |
| `in_data` | 8 | `pins_rel[7:0]`. |

`pins_in` is 2 clocks old, so `IN PINS` on a tick samples the pin levels from 2 clocks before
that tick's edge.

`WAIT PIN` reads the same view. `WAIT pol PIN n` stalls on every tick where pin
`(in_base + n) mod 32` differs from `pol`, and commits on the first tick where it matches:

- It writes no register. Its commit only advances PC and starts its delay, so the delay counts
  from the tick the condition is met, as on RP2040.
- Side-set applies on every waiting tick, as for any stall.
- The condition is checked only on ticks. A pulse on the pin between two ticks is missed.
- Pins 24 to 31 read 0, so `WAIT 0` on them completes on the first tick and `WAIT 1` on them
  never completes.

## Control FSM

A Mealy machine: outputs depend on the current state and inputs in the same cycle, and
registers update on the next rising edge.

The two `enable` transitions act on the next clock. Every other transition needs `tick = 1`.
Without a tick, the FSM and all registers hold.

### States

| State | Encoding | Meaning |
|---|---|---|
| DISABLED | `2'b00` | Reset state. PC, registers, and pins hold. |
| EXEC | `2'b01` | Executing the instruction at PC. |
| STALL | `2'b10` | Waiting for a stall condition to clear. PC held. |
| DELAY | `2'b11` | Idling after an instruction. PC already points at the next one. |

`state` is a 2-bit register with reset DISABLED. EXEC and STALL have identical transitions and
outputs, and STALL exists only to drive `stalled`. In RTL they can merge into one state plus a
flag.

### Inputs

| Signal | Width | From | Type | Meaning |
|---|---|---|---|---|
| `enable` | 1 | Host control register | Level | 1 = run. 0 forces DISABLED on the next clock, from any state. |
| `tick` | 1 | Clock divider | Combinational, one-cycle pulse | The SM may take one step this cycle. |
| `stall` | 1 | Stall check | Combinational | The instruction at PC can't complete this tick. Only read in EXEC and STALL. |
| `unsup_instr` | 1 | Legality check | Combinational | The instruction at PC is not in the v0 subset. Only read in EXEC and STALL, and before `stall`. |
| `delay_val` | 5 | Decoder | Combinational | Delay ticks to add after this instruction. 0 = none. Only read in EXEC and STALL. |
| `delay_last` | 1 | Delay counter | Combinational | This is the last delay tick. Only read in DELAY. |

`side_en` goes from the decoder straight to the pin logic, gated by `sideset_en`. The FSM
doesn't read it.

Terms added to `stall` later:

| Term | Needed by |
|---|---|
| `is_out && autopull && osr_empty && txf_empty` | Autopull, if adopted |

### Outputs

The five strobes are combinational, last one cycle, and are 0 unless `tick = 1`. `stalled` and
`active` decode the state register and are not gated by `tick`.

| Signal | Width | To | Meaning |
|---|---|---|---|
| `commit` | 1 | Datapath, FIFO | The instruction executes at this edge: OSR, ISR, X, Y, and pins written, TX FIFO popped for `PULL`, RX FIFO pushed for `PUSH`. |
| `pc_advance` | 1 | PC register | PC ← `next_pc` at this edge. |
| `sideset_en` | 1 | Pin output | Side-set may be applied at this edge, if the instruction has it (`side_en`). Also 1 while stalled. |
| `delay_load` | 1 | Delay counter | `delay_cnt` ← `delay_val`. |
| `delay_dec` | 1 | Delay counter | `delay_cnt` ← `delay_cnt − 1`. |
| `stalled` | 1 | Port `stalled` | `state == STALL`. |
| `active` | 1 | Clock divider | `state != DISABLED`. Gates the divider, so no tick is generated in DISABLED. |
| `on_instr` | 1 | Sticky `unsupported` | `state == EXEC \|\| state == STALL`. |

### Transitions

Rows are in priority order. The first match wins.

| From | Condition | To | Outputs |
|---|---|---|---|
| any | `!enable` | DISABLED | none |
| DISABLED | `enable` | EXEC | none |
| any | `!tick` | same | none |
| EXEC or STALL | `unsup_instr` | EXEC | none |
| EXEC or STALL | `stall` | STALL | `sideset_en` |
| EXEC or STALL | `!stall && delay_val == 0` | EXEC | `commit`, `pc_advance`, `sideset_en` |
| EXEC or STALL | `!stall && delay_val > 0` | DELAY | `commit`, `pc_advance`, `sideset_en`, `delay_load` |
| DELAY | `!delay_last` | DELAY | `delay_dec` |
| DELAY | `delay_last` | EXEC | `delay_dec` |

## Decisions

These all affect the golden trace.

1. **PC advances on commit, not when the delay ends.** No register is needed for a pending jump
   target. During a delay, PC already shows the next instruction.
2. **Disabling during a delay drops the rest of the delay.** Re-enable starts in EXEC at the
   current PC. Resuming the delay would need the counter preserved and a flag.
3. **Host forced instruction or start-PC register.** Undecided. A forced instruction adds one
   input path into EXEC.
4. **`enable` acts on the next clock, not the next tick.** The divider is held in DISABLED, so
   the FSM would otherwise never get a tick to leave it. The divider starts counting on the first
   clock in EXEC. In `pio_sm`, the first instruction executes on the `max(clkdiv, 1)`-th clock
   in EXEC. On the chip, `sm_slot` first raises `clkdiv` to at least 2 (ADR-011).
5. **All `pins_out` reset to 1.** Simplest choice that keeps UART idle high. SPI and I2C programs
   set their own levels on the first tick.
6. **An illegal instruction freezes in EXEC, not STALL.** `stalled` stays 0 so a FIFO wait is
   distinct from bad firmware. Side-set does not apply. `unsupported` is sticky until reset.
