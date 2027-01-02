# Pin interface

This document defines which chip pins the state machines (SMs) reach, what happens when SMs share a
pin, how an SM fetches its instructions, and what the host may do to the memory of a running SM.

- Status: Accepted.
- Decisions: [ADR-011](https://github.com/pouyahatami/protocol-emulator-research/blob/main/decisions/011-sram-fetch-min-tick.md),
  [ADR-012](https://github.com/pouyahatami/protocol-emulator-research/blob/main/decisions/012-sm-pin-numbers.md),
  [ADR-013](https://github.com/pouyahatami/protocol-emulator-research/blob/main/decisions/013-shared-pin-zero-wins.md),
  [ADR-014](https://github.com/pouyahatami/protocol-emulator-research/blob/main/decisions/014-running-sm-memory-access.md).

RTL: [`src/pin_mux.sv`](../../src/pin_mux.sv) and [`src/sm_slot.sv`](../../src/sm_slot.sv).

## 1. Instruction fetch

Accepted in ADR-011.

Each SM reads its own 64x16 SRAM. `pio_sm` expects the instruction in the same cycle as the address,
and the SRAM returns it one clock later. The PC therefore addresses the SRAM directly, and a tick
lasts at least 2 clocks:

| `CLKDIV` | Clocks per tick |
|---|---|
| 0, 1 or 2 | 2 |
| 3 to 65535 | `CLKDIV` |

- **Effect on timing:** none at `CLKDIV` 2 and above. Every instruction, delay, stall, jump and wrap
  takes the number of ticks in [`control-fsm.md`](control-fsm.md). The new instruction arrives in the
  second clock of its tick or earlier, and an instruction executes only on the last clock of a tick.
- **Limit:** at most one instruction every 2 clocks, 30 million per second at 60 MHz.
- `CLKDIV` reads back the value that the host wrote.
- **Start:** the first instruction executes `max(CLKDIV, 2)` + 1 clocks after the enable bit changes,
  or + 2 clocks when the same write also restarts the SM. The extra clocks read the SRAM.
- **Program size:** the PC has 5 bits, so an SM executes only words 0 to 31 of its 64 words.

| Alternative | Why it was not chosen |
|---|---|
| Address the SRAM with the next PC | One instruction per clock, but `pio_sm` must output its next PC. This is a proposal for `src/pio`, see below |
| Leave `CLKDIV` 0 and 1 unchanged and forbid them | The reset value of `CLKDIV` is 1. A host that forgets to set it would run every instruction one tick late, with no error |
| Copy the program into flip-flops | About 2,048 flip-flops for four SMs (ADR-007 estimate) |

**Proposal for `src/pio`, not implemented:** add an output `imem_addr_next = pc_advance ? next_pc : pc`
to `pio_sm`. The slot would address the SRAM with it and drop the limit. The path from the SRAM output
through the decoder and the jump condition back to the SRAM address must then fit in one clock.

## 2. Pin numbers

Accepted in ADR-012.

| SM pin | Chip pin | An SM can read | An SM can drive |
|---|---|---|---|
| 0 to 2 | `ui_in[2:0]`: SCLK, CS_N, MOSI | Yes | No, input only |
| 3 to 7 | `ui_in[7:3]` | Yes | No, input only |
| 8 | `uo_out[0]`: MISO | Yes | No, belongs to the host |
| 9 to 15 | `uo_out[7:1]` | Yes, the level the chip drives | Yes, always an output |
| 16 to 23 | `uio[7:0]` | Yes, the level on the pin | Yes, with an output enable |
| 24 to 31 | None | Reads 0 | No |

- A write to a pin that an SM cannot drive has no effect.
- Every pin passes through a two-flip-flop synchronizer (`sync_2ff`), so an SM sees a level 2 clocks
  late. This includes `uo_out`, so one SM can wait for an output of another.
- `uo_out[7:1]` is 1 after reset. An SM output changes on the clock edge of its tick.
- `uio_oe[i]` is 1 while an SM drives pin 16 + *i*. **`pio_sm` keeps `pins_oe` at 0 today, so every
  `uio` pin is an input.** The pins work without a change here once `pio_sm` controls the direction.
- `uio_out[i]` is 0 while no SM drives the pin. An open-drain program that writes 0 and switches only
  the direction therefore never drives the line high.

| Alternative | Why it was not chosen |
|---|---|
| Number only the 20 usable pins | The numbers would change if the SPI pins are handed to the SMs later (ADR-010) |
| Read pins 0 to 2 and 8 as 0 | Costs logic and prevents nothing, because reading a pin cannot disturb the host |

## 3. Two state machines on one pin

Accepted in ADR-013.

**A 0 wins.** The level is the AND of all SMs, and no SM has priority:

- `uo_out`: every SM takes part. An SM holds a pin it has never written at 1, so it does not disturb
  the SM that uses the pin.
- `uio`: only the SMs that drive the pin take part. The output enable is the OR of all SMs.

A stopped SM holds its last levels, as `control-fsm.md` requires. If it stopped with a pin at 0, that
pin stays 0 for every SM until `SM_RESTART` sets it back to 1. Restart an SM before another one takes
over its pins.

| Alternative | Why it was not chosen |
|---|---|
| The lowest or highest SM number wins | Needs to know which SM claims a pin, from 4 x 24 range comparisons. An SM with a wrong pin number could still take over a pin |
| The last write wins, as on RP2040 | Needs shared output registers in place of the ones inside `pio_sm` |
| One owner register for each pin | Best protection, but adds registers, area and a step for the host |

## 4. Host access to the memory of a running SM

Accepted in ADR-014.

`SM_ENABLE` selects the owner of each SRAM. While an SM is enabled:

- a host write to its memory is ignored,
- a host read of its memory returns `0x0000`,
- the SM never waits, so its timing does not change.

The memories of the stopped SMs stay accessible. No flag reports the ignored access. Stop an SM before
loading its program.

| Alternative | Why it was not chosen |
|---|---|
| The host wins and the SM waits | The program loses its exact timing |
| The host wins and the SM continues | The SM would execute the word the host reads or writes |
| Report an error flag | Useful, but needs a new register bit in the host interface |

## Verification

| Test | Covers |
|---|---|
| `test/sm_slot/sm_slot_tb.sv` | Clock-exact start, restart and tick length at `CLKDIV` 0, 1, 2, 3 and 258, and host accesses on every clock of a running program |
| `test/pin_mux/pin_mux_tb.sv` | All 256 combinations of levels and output enables of four SMs on each pin, input latency and MISO |
| `test/test_state_machines.py` | UART on SM 0, transmit and receive at `CLKDIV` 0, 1 and 2, four programs at once, reloading one SM while three run, two SMs on one pin, one SM reading another, a separate configuration for each SM, a full RX FIFO, and reset while programs run |

`pio_sm` cannot drive a `uio` pin yet. The test of that path through the top level forces the output
enable and runs in RTL simulation only.
