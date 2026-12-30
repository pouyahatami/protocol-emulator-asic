# Instruction set

> [!NOTE]
> **This design is not on `main` yet.** It is in open pull requests
> [#10](https://github.com/pouyahatami/protocol-emulator-asic/pull/10),
> [#11](https://github.com/pouyahatami/protocol-emulator-asic/pull/11),
> [#12](https://github.com/pouyahatami/protocol-emulator-asic/pull/12),
> [#13](https://github.com/pouyahatami/protocol-emulator-asic/pull/13) and
> [#15](https://github.com/pouyahatami/protocol-emulator-asic/pull/15), and is described at commit
> [`e0ef3a7`](https://github.com/pouyahatami/protocol-emulator-asic/commit/e0ef3a7784f69be6d44d6e1645373ec1b1a7e023).

A state machine is a small processor that controls pins. The chip has four. Each one has seven
instructions, and every instruction takes a known time. The encoding follows the programmable I/O (PIO)
block of the RP2040 microcontroller.

This document follows the RTL: [`pio_sm_decode.sv`](../src/pio/pio_sm_decode.sv) for the encodings,
[`pio_sm_ctrl.sv`](../src/pio/pio_sm_ctrl.sv) for the timing and [`sm_slot.sv`](../src/sm_slot.sv) for
the instruction fetch. The detailed specifications are [control-fsm.md](spec/control-fsm.md) and
[pin-interface.md](spec/pin-interface.md).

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

- A program starts at address 0 and has at most 32 words. The 5-bit PC cannot reach the other 32 words
  of the state machine's memory.
- The program repeats without a jump: after the instruction at `WRAP` top, the PC goes to `WRAP`
  bottom. A taken jump has priority.

### Pins

| State machine pin | Chip pin | Use |
|---|---|---|
| 0 to 2 | `ui_in[2:0]` | Read only. The host's SPI signals |
| 3 to 7 | `ui_in[7:3]` | Input |
| 8 | `uo_out[0]` | Read only. The host's MISO |
| 9 to 15 | `uo_out[7:1]` | Output, 1 after reset. A program can also read these pins |
| 16 to 23 | `uio[7:0]` | Input only, because no instruction controls the direction yet |
| 24 to 31 | None | Reads 0 |

- A write to a pin that is not an output has no effect. Pin numbers count modulo 32.
- An input level is 2 clocks old when a program sees it.
- When two state machines drive one pin, a 0 wins.

The pin numbers and the shared-pin rule are [provisional](architecture.md#provisional-choices).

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
| 2 | No | `ssddd` | 7 ticks |
| 2 | Yes | `essdd` | 3 ticks |

`e` is the enable bit, `s` a side-set value and `d` a delay bit. The pin count plus the enable bit must
be at most 5. The hardware does not check this.

Programs below use the PIO notation: `side 1` sets the side-set pin to 1, and `[7]` adds 7 ticks of
delay.

## Timing

A **tick** is one step of the state machine. The `CLKDIV` register sets its length in clocks. A tick is
at least 2 clocks, because the program memory answers one clock late, so `CLKDIV` 0 and 1 run as 2.
This limit is [provisional](architecture.md#provisional-choices).

| Case | Time |
|---|---|
| Any instruction, no delay and no stall | 1 tick |
| Delay of `d` | `d` more ticks after the instruction completes |
| Stall | 1 more tick for each tick on which the instruction cannot complete |
| Jump, taken or not taken | 1 tick in both cases |

- **Pins** change at the clock edge that ends the tick, all at the same edge.
- **After enable**, the first instruction executes one tick plus 1 clock later. If the same `CTRL` write
  also restarts the state machine, it is one tick plus 2 clocks.

### Stalls

`wait`, `push` and `pull` stall until they can complete. The condition is checked once per tick.
During a stall:

- The PC and all registers keep their values, and no byte moves.
- Side-set still applies, from the first stalled tick.
- All other output pins keep their values.
- The delay has not started. It is counted from the tick on which the instruction completes.
- `STATUS` bit 8 (`STALLED`) is 1 from the clock after the first stalled tick.

### Stop, restart and unsupported instructions

| Event | Result |
|---|---|
| Disable (`SM_ENABLE` = 0) | Stops on the next clock. The PC, registers, FIFOs and pins keep their values. The rest of a delay is dropped |
| Enable again | Continues at the current PC |
| Restart (`SM_RESTART` = 1) | The PC and registers return to their reset values, the output pins go to 1, and both FIFOs are emptied. The configuration and the program stay |
| Chip reset | The same for every state machine. It also disables them and resets the configuration |
| Unsupported instruction | The PC stops at that instruction. Pins do not change, side-set included. `STATUS` bit 9 (`UNSUPPORTED`) is set and stays set until a restart or reset |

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
- Each pin has its own synchronizer. Pins that change at the same moment can therefore appear one clock
  apart, so a program should read several pins together only when they are stable.

### OUT

- Takes `n` bits from the OSR and writes them to the `OUT` pins. The OSR fills with zeros.
- Shift right sends the lowest bits first. Shift left sends the highest bits first.
- All configured `OUT` pins are written. If there are more pins than `n`, the extra pins are set to 0.
- If a pin is both an `OUT` pin and a side-set pin, side-set has priority.

### PUSH

- Writes the ISR to the RX FIFO, then clears the ISR.
- Stalls while the RX FIFO is full, so no byte in the ISR is lost. Input that arrives during the stall
  is missed, and no flag records it.

### PULL

- Loads the OSR with the oldest byte in the TX FIFO.
- Stalls while the TX FIFO is empty.

### SET

- Loads X or Y with a value from 0 to 31. Bits 7:5 of the register become 0.

## Configuration

The host writes these registers before it enables the state machine. The bit fields are in
[host-interface.md](spec/host-interface.md#state-machine-registers). The hardware accepts values outside the ranges below, and
the result is then undefined.

| Register | Sets |
|---|---|
| `CLKDIV` | Clocks per tick, whole numbers only |
| `WRAP` | First and last address of the repeated part of the program |
| `SIDESET` | First side-set pin, number of pins (at most 5), and whether side-set is optional |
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

### UART configuration

The `OUT` pin and the side-set pin are the same pin, the UART output `uo_out[4]`.

| Register | Value | Meaning |
|---|---|---|
| `CLKDIV` | `0x0041` | 65 clocks per tick, 8 ticks per bit: 60 MHz ÷ 65 ÷ 8 = 115,385 baud, 0.16% above 115,200 |
| `WRAP` | `0x0300` | Bottom 0, top 3: returns to `pull` after the last data bit |
| `SIDESET` | `0x110C` | Pin 12, 1 pin, optional: instructions 0 and 1 drive the line, 2 and 3 leave it alone |
| `OUT` | `0x110C` | Pin 12, 1 pin, shift right: sends the least significant bit first |
| `IN` | `0x1000` | Reset value. Not used |

### UART encoding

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

- **Every bit lasts 8 ticks**, or 520 clocks. A data bit is 1 tick of `out`, 1 tick of `jmp` and 6
  delay ticks.
- **The loop runs 8 times** although X starts at 7. On the eighth `jmp`, X is 0, so the jump is not
  taken and the PC wraps to 0.
- **The stop bit is the `pull` instruction.** Its delay keeps the line at 1 for at least 8 ticks before
  the next start bit.
- **When the FIFO is empty, `pull` stalls.** Side-set still applies, so the line stays at 1, which is the
  idle level. The start bit of the next byte begins 8 ticks after `pull` takes it.
- **A byte takes 80 ticks**, or 86.7 µs, with no gap between bytes in the FIFO.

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

## Example: SPI controller

This program sends one byte and receives one byte in SPI mode 0, most significant bit first. Side-set
bit 0 is the clock and bit 1 is the chip select, which is active low.

```text
0:  pull           side 0b10 [1]   ; chip select high, wait for a byte
1:  set  x, 7      side 0b00       ; chip select low
2:  out  pins, 1   side 0b00 [1]   ; clock low, change the data output
3:  in   pins, 1   side 0b01       ; clock high, sample the data input
4:  jmp  x--, 2    side 0b01       ; repeat for all 8 bits
5:  push           side 0b00       ; clock low, give the received byte to the host
```

One bit takes 4 ticks, half with the clock low and half with it high. The message length is fixed at 1
to 5 bytes when the program is assembled, because no instruction can test for the end of the data.

[PROGRAMS.md](../firmware/host/PROGRAMS.md) lists the register settings and default pins of all three
programs. The [assembler](../firmware/host/ASSEMBLER.md) accepts this notation.

## Not supported

Each of these stops the state machine and sets the `UNSUPPORTED` flag. The assembler rejects them with
the line number.

| Group | Not supported |
|---|---|
| Whole instructions | `mov` and `irq`. `nop` is also missing, because PIO encodes it as `mov y, y` |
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
| Clock divider | 16-bit integer and 8-bit fraction, at least 1 | 16-bit integer, at least 2 |
| Program memory | 32 words shared by four state machines | 32 words for each state machine |
| Automatic push and pull | Yes | No |
| Two state machines writing one pin | The last write stays | New: a 0 wins |
| Unsupported instruction | | New: stops and sets a flag that the host can read |
| Program loading and control | Processors on the same chip | New: an external host, over SPI |

Raspberry Pi does not publish the RTL of PIO. The RTL here was written from the behavior described in
the [RP2040 datasheet](https://datasheets.raspberrypi.com/rp2040/rp2040-datasheet.pdf), chapter 3. The
UART programs come from Raspberry Pi's
[pico-examples](https://github.com/raspberrypi/pico-examples), and [PROGRAMS.md](../firmware/host/PROGRAMS.md#credits)
lists what was changed.

## Verification

[verification.md](verification.md) has the results for the instructions, the four connected state
machines and the three programs.

## Not done

- [ ] Control of pin direction, which I2C needs.
- [ ] Conditions that test a pin or the end of the data.
- [ ] A flag for a receive overrun.
- [ ] Approval of the four [provisional choices](architecture.md#provisional-choices).
