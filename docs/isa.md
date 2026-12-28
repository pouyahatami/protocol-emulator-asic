# Instruction set

> **Status: not on `main`.** This document describes the state machine on branch
> [`pio-sm-rx`](https://github.com/pouyahatami/protocol-emulator-asic/tree/7fafd098c59895d5de0a4c4bcd4216690bb7beb7)
> at commit `7fafd09`. It passes its own simulations, but it is not merged and not connected to the
> chip, so the chip cannot run these programs yet.

A state machine is a small processor that controls pins. It has seven instructions, and each one takes
a fixed, configurable time. The encoding follows the programmable I/O (PIO) block of the RP2040
microcontroller.

This document follows the RTL:
[`pio_sm_decode.sv`](https://github.com/pouyahatami/protocol-emulator-asic/blob/7fafd098c59895d5de0a4c4bcd4216690bb7beb7/src/pio/pio_sm_decode.sv)
for the encodings, and
[`pio_sm_ctrl.sv`](https://github.com/pouyahatami/protocol-emulator-asic/blob/7fafd098c59895d5de0a4c4bcd4216690bb7beb7/src/pio/pio_sm_ctrl.sv)
for the timing. The detailed specification is
[`control-fsm.md`](https://github.com/pouyahatami/protocol-emulator-asic/blob/7fafd098c59895d5de0a4c4bcd4216690bb7beb7/docs/spec/control-fsm.md).

## Instructions

| Instruction | Effect | Can stall |
|---|---|---|
| [`jmp target`](#jmp) | Go to `target` | No |
| [`jmp x--, target`](#jmp) | Go to `target` if X is not 0, then subtract 1 from X | No |
| [`wait level pin n`](#wait) | Wait until an input pin has the given level | Yes |
| [`in pins, n`](#in) | Shift `n` input pins into the ISR | No |
| [`out pins, n`](#out) | Shift `n` bits out of the OSR to the output pins | No |
| [`push`](#push) | Move the ISR to the RX FIFO | Yes, while the FIFO is full |
| [`pull`](#pull) | Move a byte from the TX FIFO to the OSR | Yes, while the FIFO is empty |
| [`set x, v`](#set) or `set y, v` | Load a constant from 0 to 31 | No |

Any instruction can also change the [side-set](#side-set-and-delay) pins and add a delay.

## What a program can use

| Resource | Size | Reset value | Function |
|---|---|---|---|
| PC | 5 bits | 0 | Address of the current instruction |
| X, Y | 8 bits each | 0 | Counters. No supported instruction reads Y |
| OSR | 8 bits | 0 | Output shift register. Holds the byte being sent |
| ISR | 8 bits | 0 | Input shift register. Collects the byte being received |
| TX FIFO, RX FIFO | 4 bytes each | Empty | Bytes from the host, and bytes to the host |
| Output pins | 24 | All 1 | Pins 0 to 23. The mapping to chip pins is not defined yet |
| Input pins | 24 | | Synchronized to `clk`, so a value is 2 clocks old |

- A program starts at address 0. The 5-bit PC reaches only the first 32 of the 64 words in the state
  machine's memory.
- The program repeats without a jump: after the instruction at `WRAP` top, the PC goes to `WRAP`
  bottom. A taken jump has priority.
- Pin numbers count modulo 32. Pins 24 to 31 do not exist: they read 0, and writes to them are ignored.

## Instruction word

| Bits | 15:13 | 12:8 | 7:0 |
|---|---|---|---|
| Field | Opcode | Side-set and delay | Arguments |

| Instruction | 15:13 | 7:5 | 4:0 |
|---|---|---|---|
| `jmp target` | `000` | `000` | Target address |
| `jmp x--, target` | `000` | `010` | Target address |
| `wait level pin n` | `001` | Level, then `01` | Pin number `n`, counted from the first `IN` pin |
| `in pins, n` | `010` | `000` | Bit count, 1 to 8 |
| `out pins, n` | `011` | `000` | Bit count, 1 to 8 |
| `push` | `100` | `001` | `00000` |
| `pull` | `100` | `101` | `00000` |
| `set x, v` | `111` | `001` | Value |
| `set y, v` | `111` | `010` | Value |

### Side-set and delay

Side-set changes up to 5 pins at the same time as the instruction. Side-set and delay share bits 12:8,
and the `SIDESET` register sets how they are divided. From bit 12 down:

1. One enable bit, only if side-set is configured as optional. When it is 0, the instruction does not
   change the side-set pins.
2. The side-set values, one bit for each side-set pin.
3. The delay, in all remaining bits.

| Side-set pins | Optional | Bits 12:8 | Longest delay |
|---|---|---|---|
| 0 | No | `ddddd` | 31 ticks |
| 1 | No | `sdddd` | 15 ticks |
| 1 | Yes | `esddd` | 7 ticks |
| 2 | Yes | `essdd` | 3 ticks |

`e` is the enable bit, `s` a side-set value and `d` a delay bit. The pin count plus the enable bit must
be at most 5.

Programs below use the PIO notation: `side 1` sets the side-set pin to 1, and `[7]` adds 7 ticks of
delay.

## Timing

A **tick** is one step of the state machine. A tick occurs every `CLKDIV` clocks.

| Case | Time |
|---|---|
| Any instruction, no delay and no stall | 1 tick |
| Delay of `d` | `d` more ticks after the instruction completes |
| Stall | 1 more tick for each tick on which the instruction cannot complete |
| Jump, taken or not taken | 1 tick in both cases |

- **Pins** change at the clock edge that ends the tick, all at the same edge.
- **After enable**, the first instruction executes after one clock to start and then `CLKDIV` clocks.
- **`CLKDIV` must be at least 2** with the chip's memory. The memory returns an instruction one clock
  after its address, so at 0 or 1 the state machine would execute the previous instruction. This is
  listed as an open issue in `control-fsm.md`.

### Stalls

`wait`, `push` and `pull` stall until they can complete. The condition is checked once per tick.
During a stall:

- The PC and all registers keep their values, and no byte moves.
- Side-set still applies, from the first stalled tick.
- All other output pins keep their values.
- The delay has not started. It is counted from the tick on which the instruction completes.
- The `stalled` status output is 1.

### Stop, restart and unsupported instructions

| Event | Result |
|---|---|
| Disable | Stops on the next clock. The PC, registers and pins keep their values. The rest of a delay is dropped |
| Enable again | Continues at the current PC |
| Reset | Every register takes its reset value, and the output pins go to 1 |
| Unsupported instruction | The PC stops at that instruction. Pins do not change, side-set included. The `unsupported` flag is set and stays set until reset |

## Instruction details

### JMP

- `jmp target` always jumps.
- `jmp x--, target` tests X first, then subtracts 1, whether or not it jumps. X goes from 0 to 255. To
  run a loop `n` times, set X to `n − 1`.

### WAIT

- Waits until input pin `n`, counted from the first `IN` pin, equals `level`.
- A pulse that starts and ends between two ticks is missed.

### IN

- Reads `n` pins, starting at the first `IN` pin, and shifts them into the ISR.
- Shift right: new bits enter at bit 7, which suits protocols that send the least significant bit
  first. Shift left: new bits enter at bit 0.
- The ISR is not moved to the FIFO automatically. The program must use `push`.

### OUT

- Takes `n` bits from the OSR and writes them to the `OUT` pins. The OSR fills with zeros.
- Shift right sends the lowest bits first. Shift left sends the highest bits first.
- All configured `OUT` pins are written. If there are more pins than `n`, the extra pins are set to 0.
- If a pin is both an `OUT` pin and a side-set pin, side-set has priority.

### PUSH

- Writes the ISR to the RX FIFO, then clears the ISR.
- Stalls while the RX FIFO is full, so no byte is lost inside the state machine. Input that arrives
  during the stall is missed.

### PULL

- Loads the OSR with the oldest byte in the TX FIFO.
- Stalls while the TX FIFO is empty.

### SET

- Loads X or Y with a value from 0 to 31. Bits 7:5 of the register become 0.

## Configuration

The host writes these registers before it enables the state machine. The addresses are in
[host-interface.md](spec/host-interface.md).

| Register | Sets |
|---|---|
| `CLKDIV` | Clocks per tick, whole numbers only |
| `WRAP` | First and last address of the repeated part of the program |
| `SIDESET` | First side-set pin, number of pins, and whether side-set is optional |
| `OUT` | First `OUT` pin, number of pins (at most 8), and shift direction |
| `IN` | First `IN` pin, and shift direction |

## Example: UART transmit

A UART line is 1 when idle. Each byte is a start bit (0), eight data bits with the least significant
bit first, and a stop bit (1). This program sends every byte that the host puts in the TX FIFO.

```text
0:  pull        side 1 [7]    ; stop bit or idle: line is 1, take the next byte
1:  set  x, 7   side 0 [7]    ; start bit: line is 0, and 8 data bits to send
2:  out  pins, 1              ; put one data bit on the line
3:  jmp  x--, 2        [6]    ; repeat for all 8 bits
```

### Configuration

The `OUT` pin and the side-set pin are the same pin, the UART output.

| Setting | Value | Reason |
|---|---|---|
| `CLKDIV` | 54 | 8 ticks per bit: 50 MHz ÷ 54 ÷ 8 = 115,740 baud, 0.47% above 115,200 |
| `WRAP` | Bottom 0, top 3 | Returns to `pull` after the last data bit |
| `SIDESET` | 1 pin, optional | Lets instructions 0 and 1 drive the line, and 2 and 3 leave it alone |
| `OUT` | 1 pin, shift right | Sends the least significant bit first |

### Encoding

One optional side-set pin divides bits 12:8 into `e s ddd`.

| Address | Word | Opcode | `e s ddd` | Arguments | Meaning |
|---|---|---|---|---|---|
| 0 | `0x9FA0` | `100` | `1 1 111` | `101 00000` | `pull`, line to 1, 7 delay ticks |
| 1 | `0xF727` | `111` | `1 0 111` | `001 00111` | `set x, 7`, line to 0, 7 delay ticks |
| 2 | `0x6001` | `011` | `0 0 000` | `000 00001` | `out` 1 bit, no side-set, no delay |
| 3 | `0x0642` | `000` | `0 0 110` | `010 00010` | `jmp x--` to 2, no side-set, 6 delay ticks |

### Step by step

This is one byte, `0x55`. Its bits, least significant first, are 1, 0, 1, 0, 1, 0, 1, 0. Tick 0 is the
tick on which `pull` takes the byte.

| Ticks | Instruction | Line | UART meaning |
|---|---|---|---|
| 0 to 7 | `pull`: 1 tick and 7 delay ticks | 1 | Stop bit of the previous byte, or idle |
| 8 to 15 | `set x, 7`: 1 tick and 7 delay ticks | 0 | Start bit |
| 16 | `out pins, 1` | 1 | Data bit 0 begins |
| 17 to 23 | `jmp x--, 2`: 1 tick and 6 delay ticks. X goes from 7 to 6 | 1 | Data bit 0 continues |
| 24 to 31 | `out`, then `jmp`. X goes from 6 to 5 | 0 | Data bit 1 |
| 32 to 79 | The same loop, six more times | 1, 0, 1, 0, 1, 0 | Data bits 2 to 7 |
| 80 | `pull` for the next byte | 1 | Stop bit begins |

- **Every bit lasts 8 ticks**, or 432 clocks. A data bit is 1 tick of `out`, 1 tick of `jmp` and 6
  delay ticks.
- **The loop runs 8 times** although X starts at 7. On the eighth `jmp`, X is 0, so the jump is not
  taken and the PC wraps to 0.
- **The stop bit is the `pull` instruction.** Its delay keeps the line at 1 for at least 8 ticks before
  the next start bit.
- **When the FIFO is empty, `pull` stalls.** Side-set still applies, so the line stays at 1, which is the
  idle level. The start bit of the next byte begins 8 ticks after `pull` takes it.
- **A byte takes 80 ticks**, or 86.4 µs at 50 MHz, with no gap between bytes in the FIFO.

[host-interface.md](spec/host-interface.md#example-uart-transmit-on-sm-0) lists the SPI words that load,
configure and start this program.

## Example: UART receive

```text
0:  wait 0 pin 0              ; 0x2020  wait for the start bit
1:  set  x, 7          [10]   ; 0xEA27  move to the middle of data bit 0
2:  in   pins, 1              ; 0x4001  sample one bit
3:  jmp  x--, 2        [6]    ; 0x0642  repeat for all 8 bits
4:  push                      ; 0x8020  give the byte to the host
```

It uses no side-set, 8 ticks per bit, `IN` shift right, and wraps from 4 to 0. The first sample is 12
ticks after the start bit is seen, which is 1.5 bits: the middle of data bit 0. The program does not
check the stop bit.

## Not supported

Each of these stops the state machine and sets the `unsupported` flag.

| Group | Not supported |
|---|---|
| Whole instructions | `mov` and `irq` |
| `jmp` | All other conditions: `!x`, `!y`, `y--`, `x!=y`, `pin`, `!osre` |
| `wait` | Absolute pin numbers (`gpio`) and interrupt flags (`irq`) |
| `in`, `out` | Any source or destination except `pins`, and counts of 0 or above 8 |
| `push`, `pull` | Non-blocking, `iffull` and `ifempty` forms |
| `set` | `pins` and `pindirs` |

**No instruction can change a pin's direction**, and the direction outputs are always 0. The chip's
eight bidirectional pins therefore stay inputs. I2C needs a pin that changes direction, so this version
cannot implement it.

## What comes from PIO and what is new

| Item | RP2040 PIO | This design |
|---|---|---|
| Encoding of the supported instructions | | Taken from PIO |
| Delay, side-set, stall and wrap behavior | | Taken from PIO |
| Number of instructions | 9 | 7, each with fewer options |
| X, Y, OSR, ISR and FIFO entries | 32 bits | 8 bits |
| Bit count of 0 in `in` and `out` | Means 32 | Unsupported |
| Clock divider | 16-bit integer and 8-bit fraction | 16-bit integer only |
| Program memory | 32 words shared by four state machines | A separate 64-word memory for each, of which 32 words are reachable |
| Automatic push and pull | Yes | No |
| Unsupported instruction | | New: stops and sets a flag that the host can read |
| Program loading and control | Processors on the same chip | New: an external host, over SPI |

Raspberry Pi does not publish the RTL of PIO. The RTL here was written from the behavior described in
the [RP2040 datasheet](https://datasheets.raspberrypi.com/rp2040/rp2040-datasheet.pdf), chapter 3.

## Verification

All results are for `7fafd09`, on the state machine alone.

| Check | Command | Result | Evidence |
|---|---|---|---|
| Simulation of the state machine and its 10 submodules | `make test-<unit>` | 104 of 104 tests pass | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/46319963682), [log](evidence/cocotb-pio_sm.txt) |
| Formal, state machine and control | `make formal-pio_sm`, `make formal-pio_sm_ctrl` | Proven by induction | [CI](https://github.com/pouyahatami/protocol-emulator-asic/actions/runs/46319963649), [log](evidence/formal-pio_sm.txt) |
| Formal, output shift register | `make formal-pio_sm_osr` | Pass, up to a fixed number of clocks | [log](evidence/formal-pio_sm.txt) |
| Three planted faults | `make test-pio_sm` | All caught | [log](evidence/planted-faults-pio_sm.txt) |

- The decoder test tries all 65,536 instruction words and checks which ones are supported.
- The UART transmit test compares every tick of byte `0x55` with an expected trace, and measures 432
  clocks per bit at `CLKDIV` 54.
- The UART receive test runs at `CLKDIV` 1 and 3.
- The formal proof of the state machine covers the receive side (`wait`, `in`, `push`), with `CLKDIV`
  at most 3. See
  [`pio_sm_properties.md`](https://github.com/pouyahatami/protocol-emulator-asic/blob/7fafd098c59895d5de0a4c4bcd4216690bb7beb7/test/formal/pio_sm_properties.md).

**Not tested:** these simulations use a memory that answers in the same clock, not the chip's SRAM.

## Not done

- [ ] Merge the state machine and connect it to the memory, the FIFOs and the pins.
- [ ] Resolve instruction fetch at `CLKDIV` 0 and 1.
- [ ] Control of pin direction, which I2C needs.
- [ ] An assembler, and tested SPI and I2C programs.
