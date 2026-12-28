# SPDX-FileCopyrightText: 2026 Bruce Liu
# SPDX-License-Identifier: Apache-2.0

"""Integration tests for pio_sm: the UART TX program and its 0x55 golden trace, and IN and PUSH
receiving bytes into an RX FIFO."""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, ReadOnly, RisingEdge

CLOCK_PERIOD_NS = 20

# Official RP2040 UART TX, hand-encoded in uart-tx.md
UART_TX = {
    0: 0x9FA0,  # pull side 1 [7]
    1: 0xF727,  # set x, 7 side 0 [7]
    2: 0x6001,  # out pins, 1
    3: 0x0642,  # jmp x-- 2 [6]
}

# The receive half of UART RX without its first word, wait 0 pin 0, which is not in this
# version. Encoded for .side_set 1 opt with side-set unused, so delays are 0
RX_SET_X = 0
RX_IN = 1
RX_JMP = 2
RX_PUSH = 3
UART_RX_NO_WAIT = {
    RX_SET_X: 0xE027,  # set x, 7
    RX_IN: 0x4001,     # in pins, 1
    RX_JMP: 0x0041,    # jmp x-- 1
    RX_PUSH: 0x8020,   # push
}

# Official RP2040 uart_rx_mini, encoded with no side-set, so all 5 bits of the field are delay.
# The SM runs 8 ticks per UART bit
UART_RX = {
    0: 0x2020,  # wait 0 pin 0
    1: 0xEA27,  # set x, 7 [10]
    2: 0x4001,  # in pins, 1
    3: 0x0642,  # jmp x-- 2 [6]
    4: 0x8020,  # push
}
UART_RX_WRAP_TOP = 4
TICKS_PER_BIT = 8

EXEC, STALL, DELAY = 0b01, 0b10, 0b11
TX_PIN = 0


def tx_bit(dut):
    return (int(dut.pins_out.value) >> TX_PIN) & 1


def bits_lsb_first(byte):
    return [(byte >> i) & 1 for i in range(8)]


class TxFifo:
    """Host-side FIFO. A byte written here is visible to PULL on the next tick."""

    def __init__(self):
        self.q = []

    def push(self, byte):
        self.q.append(byte & 0xFF)


class RxFifo:
    """Host-side FIFO. rxf_full is 1 once it holds capacity bytes."""

    def __init__(self, capacity=4):
        self.q = []
        self.capacity = capacity

    def full(self):
        return len(self.q) >= self.capacity


async def drive_imem(dut, program):
    """Return the instruction at PC in the same cycle, as a flop memory would."""
    while True:
        await FallingEdge(dut.clk)
        addr = int(dut.imem_addr.value)
        dut.imem_data.value = program.get(addr, 0)


async def drive_fifo(dut, fifo):
    """Drive the FIFO ports and pop on the edge where txf_pop is high."""
    while True:
        await FallingEdge(dut.clk)
        if fifo.q:
            dut.txf_data.value = fifo.q[0]
            dut.txf_empty.value = 0
        else:
            dut.txf_data.value = 0
            dut.txf_empty.value = 1
        await ReadOnly()
        popping = int(dut.txf_pop.value) and bool(fifo.q)
        await RisingEdge(dut.clk)
        if popping:
            fifo.q.pop(0)


async def drive_rx_fifo(dut, fifo):
    """Drive rxf_full and take rxf_data on the edge where rxf_push is high."""
    while True:
        await FallingEdge(dut.clk)
        dut.rxf_full.value = int(fifo.full())
        await ReadOnly()
        pushing = int(dut.rxf_push.value)
        data = int(dut.rxf_data.value)
        await RisingEdge(dut.clk)
        if pushing:
            assert not fifo.full(), "rxf_push while rxf_full: the PUSH must stall instead"
            fifo.q.append(data)


async def start(dut, clkdiv=1, program=None, rx_fifo=None, in_base=0, in_shift_right=1,
                wrap_top=3, sideset_count=1, sideset_opt=1):
    """Reset, apply the UART TX configuration, and start the memory and FIFO drivers.

    Returns the TX FIFO. A test that checks received bytes passes its own RxFifo
    """
    if program is None:
        program = dict(UART_TX)
    if rx_fifo is None:
        rx_fifo = RxFifo()
    fifo = TxFifo()
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())
    dut.rst_n.value = 0
    dut.enable.value = 0
    dut.clkdiv.value = clkdiv
    dut.wrap_top.value = wrap_top
    dut.wrap_bottom.value = 0
    dut.sideset_count.value = sideset_count
    dut.sideset_opt.value = sideset_opt
    dut.sideset_base.value = TX_PIN
    dut.out_base.value = TX_PIN
    dut.out_count.value = 1
    dut.shift_right.value = 1
    dut.in_base.value = in_base
    dut.in_shift_right.value = in_shift_right
    dut.imem_data.value = program.get(0, 0)
    dut.txf_data.value = 0
    dut.txf_empty.value = 1
    dut.rxf_full.value = 0
    dut.pins_in.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    cocotb.start_soon(drive_imem(dut, program))
    cocotb.start_soon(drive_fifo(dut, fifo))
    cocotb.start_soon(drive_rx_fifo(dut, rx_fifo))
    return fifo


async def enable(dut):
    await FallingEdge(dut.clk)
    dut.enable.value = 1


async def disable(dut):
    await FallingEdge(dut.clk)
    dut.enable.value = 0


async def next_tick(dut):
    """Advance to the next cycle where tick is high, and return (state, pc, stalled)."""
    while True:
        await FallingEdge(dut.clk)
        if int(dut.u_clkdiv.tick.value):
            return (
                int(dut.u_ctrl.state.value),
                int(dut.pc.value),
                int(dut.stalled.value),
            )


async def after_tick(dut):
    """Finish the current tick and return the TX pin after the edge."""
    await RisingEdge(dut.clk)
    await ReadOnly()
    return tx_bit(dut)


def golden_trace(byte):
    """(state, pc, tx_after) for each tick of one UART byte, FIFO empty afterwards.

    State and PC are sampled during the tick. TX is the pin after that tick's edge
    """
    rows = [(EXEC, 0, 1)]
    rows += [(DELAY, 1, 1)] * 7
    rows += [(EXEC, 1, 0)]
    rows += [(DELAY, 2, 0)] * 7
    for k, bit in enumerate(bits_lsb_first(byte)):
        rows.append((EXEC, 2, bit))
        rows.append((EXEC, 3, bit))
        next_pc = 2 if k < 7 else 0
        rows += [(DELAY, next_pc, bit)] * 6
    rows.append((EXEC, 0, 1))
    return rows


@cocotb.test()
async def test_reset_idle_high(dut):
    """After reset the TX pin is high, the PC is 0, and no pin is driven."""
    await start(dut)
    await FallingEdge(dut.clk)
    await ReadOnly()
    assert tx_bit(dut) == 1
    assert int(dut.pc.value) == 0
    assert int(dut.stalled.value) == 0
    assert int(dut.pins_oe.value) == 0
    assert int(dut.unsupported.value) == 0


@cocotb.test()
async def test_empty_fifo_stalls_high(dut):
    """Enable with an empty FIFO: PULL stalls, the PC stays at 0, and TX stays high."""
    await start(dut, clkdiv=2)
    await enable(dut)
    state, pc, stalled = await next_tick(dut)
    assert (state, pc, stalled) == (EXEC, 0, 0)
    assert await after_tick(dut) == 1
    for _ in range(5):
        state, pc, stalled = await next_tick(dut)
        assert (state, pc, stalled) == (STALL, 0, 1)
        assert await after_tick(dut) == 1
        assert int(dut.txf_pop.value) == 0


@cocotb.test()
async def test_one_byte_0x55_trace(dut):
    """Every tick of 0x55 matches the golden trace in uart-tx.md, then PULL stalls."""
    fifo = await start(dut, clkdiv=1)
    fifo.push(0x55)
    await enable(dut)

    for tick, (want_state, want_pc, want_tx) in enumerate(golden_trace(0x55)):
        state, pc, _ = await next_tick(dut)
        assert (state, pc) == (want_state, want_pc), (
            f"tick {tick}: state/pc {(state, pc)}, expected {(want_state, want_pc)}"
        )
        assert await after_tick(dut) == want_tx, f"tick {tick}: TX {tx_bit(dut)}, expected {want_tx}"
        assert int(dut.unsupported.value) == 0

    state, pc, stalled = await next_tick(dut)
    assert (state, pc, stalled) == (STALL, 0, 1)
    assert await after_tick(dut) == 1


@cocotb.test()
async def test_patterns(dut):
    """0x00, 0xFF, and 0xA5 each produce start, eight LSB-first data bits, and stop."""
    fifo = await start(dut, clkdiv=1)
    await enable(dut)
    for byte in (0x00, 0xFF, 0xA5):
        fifo.push(byte)
        # Omit the following PULL, whose state is EXEC or STALL depending on the next push
        for tick, (want_state, want_pc, want_tx) in enumerate(golden_trace(byte)[:-1]):
            state, pc, _ = await next_tick(dut)
            assert (state, pc) == (want_state, want_pc), f"{byte:#04x} tick {tick}"
            assert await after_tick(dut) == want_tx, f"{byte:#04x} tick {tick}: TX"


@cocotb.test()
async def test_back_to_back_stop_bit(dut):
    """Two queued bytes: the second PULL is the stop bit, exactly 8 ticks, no extra gap."""
    fifo = await start(dut, clkdiv=1)
    fifo.push(0x00)
    fifo.push(0xFF)
    await enable(dut)

    for _ in golden_trace(0x00)[:-1]:
        await next_tick(dut)
        await after_tick(dut)

    # The next 8 ticks are pull side 1 [7] for the second byte: TX stays high
    for tick in range(8):
        state, pc, _ = await next_tick(dut)
        want_state = EXEC if tick == 0 else DELAY
        want_pc = 0 if tick == 0 else 1
        assert (state, pc) == (want_state, want_pc), f"stop tick {tick}"
        assert await after_tick(dut) == 1

    state, _, _ = await next_tick(dut)
    assert state == EXEC
    assert await after_tick(dut) == 0, "start bit of the second byte"


@cocotb.test()
async def test_bit_timing_clkdiv_54(dut):
    """At clkdiv = 54 each UART bit lasts exactly 432 system clocks."""
    fifo = await start(dut, clkdiv=54)
    fifo.push(0x55)
    await enable(dut)

    levels = []
    # First tick through the stop bit of the empty-FIFO PULL that follows the byte
    for _ in range(81):
        await next_tick(dut)
        levels.append(await after_tick(dut))

    runs = []
    value = levels[0]
    length = 1
    for bit in levels[1:]:
        if bit == value:
            length += 1
        else:
            runs.append((value, length))
            value, length = bit, 1
    runs.append((value, length))

    want = [(1, 8), (0, 8)] + [(b, 8) for b in bits_lsb_first(0x55)] + [(1, 1)]
    assert runs == want, f"tick runs {runs}, expected {want}"


@cocotb.test()
async def test_disable_holds_and_drops_delay(dut):
    """Disable mid-delay holds pins and PC. Re-enable starts EXEC at that PC, delay dropped."""
    fifo = await start(dut, clkdiv=2)
    fifo.push(0x55)
    await enable(dut)

    # Run through pull and into the start-bit delay, where PC already shows the OUT
    while True:
        state, pc, _ = await next_tick(dut)
        tx = await after_tick(dut)
        if state == DELAY and pc == 2:
            break

    await disable(dut)
    await ClockCycles(dut.clk, 5)
    await FallingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.pc.value) == 2
    assert tx_bit(dut) == tx
    assert int(dut.u_ctrl.state.value) == 0
    assert int(dut.u_clkdiv.tick.value) == 0

    await enable(dut)
    state, pc, _ = await next_tick(dut)
    assert (state, pc) == (EXEC, 2), "re-enable must execute the instruction left in the PC"
    assert await after_tick(dut) == 1, "first data bit of 0x55, with the rest of the start bit dropped"


# None of these is in the v0 subset
ILLEGAL = {
    "wait_gpio": 0x2000,
    "wait_irq": 0x2040,
    "mov": 0xA000,
    "push_noblock": 0x8000,
    "in_x": 0x4021,
    "in_pins_0": 0x4000,
    "set_pins": 0xE001,
    "jmp_not_x": 0x0020,
    # pioasm encodes out pins, 32 as a count of 0. Neither count may shift or drive the pins
    "out_pins_0": 0x6000,
    "out_pins_9": 0x6009,
}


@cocotb.test()
async def test_illegal_opcode_holds_pc_and_pins(dut):
    """WAIT GPIO at address 0 never commits: PC stays 0, TX stays high, stalled stays 0."""
    await start(dut, clkdiv=1, program={0: ILLEGAL["wait_gpio"]})
    await enable(dut)
    for _ in range(4):
        state, pc, stalled = await next_tick(dut)
        assert (state, pc, stalled) == (EXEC, 0, 0)
        assert await after_tick(dut) == 1
        assert int(dut.txf_pop.value) == 0
    assert int(dut.unsupported.value) == 1


@cocotb.test()
async def test_illegal_encodings_set_sticky_flag(dut):
    """Each ILLEGAL word freezes the SM, sets the flag, and neither pushes nor pops a FIFO."""
    program = {0: 0}
    await start(dut, clkdiv=1, program=program)
    for name, word in ILLEGAL.items():
        program[0] = word
        await FallingEdge(dut.clk)
        dut.enable.value = 0
        dut.rst_n.value = 0
        await ClockCycles(dut.clk, 2)
        await FallingEdge(dut.clk)
        dut.rst_n.value = 1
        await enable(dut)
        _, pc, stalled = await next_tick(dut)
        assert (pc, stalled) == (0, 0), name
        await ReadOnly()
        assert int(dut.rxf_push.value) == 0, name
        assert int(dut.txf_pop.value) == 0, name
        assert await after_tick(dut) == 1, name
        assert int(dut.unsupported.value) == 1, name


@cocotb.test()
async def test_unsupported_sticky_until_reset(dut):
    """Disable does not clear unsupported. Reset does."""
    await start(dut, clkdiv=1, program={0: ILLEGAL["mov"]})
    await enable(dut)
    await next_tick(dut)
    await after_tick(dut)
    assert int(dut.unsupported.value) == 1

    await disable(dut)
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.unsupported.value) == 1
    assert int(dut.pc.value) == 0

    await FallingEdge(dut.clk)
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.unsupported.value) == 0
    assert int(dut.pc.value) == 0


async def run_to_push(dut, bits, in_pin=0, rng=None):
    """Run the RX program until its PUSH tick, sampling bits[k] at the k-th IN tick.

    Between IN ticks the input pin holds the inverse of the last bit, so an IN that samples
    on the wrong tick reads the wrong value. With rng, the other 23 pins are random on every
    tick. Returns (state, stalled) during the PUSH tick, before its edge
    """
    sampled = 0
    for _ in range(64):
        state, pc, stalled = await next_tick(dut)
        if (state, pc) == (EXEC, RX_IN):
            level = bits[sampled]
            sampled += 1
        else:
            level = 1 - bits[max(sampled - 1, 0)]
        others = rng.getrandbits(24) if rng is not None else 0
        dut.pins_in.value = (others & ~(1 << in_pin) & 0xFFFFFF) | (level << in_pin)
        if pc == RX_PUSH:
            assert sampled == 8, f"PUSH reached after {sampled} IN ticks"
            return state, stalled
    raise AssertionError("PUSH not reached")


async def receive(dut, byte, bits, in_pin=0, rng=None):
    """Run one byte through the RX program and check the PUSH tick and the ISR clear after it."""
    state, stalled = await run_to_push(dut, bits, in_pin, rng)
    assert (state, stalled) == (EXEC, 0)
    await ReadOnly()
    assert int(dut.rxf_push.value) == 1
    assert int(dut.rxf_data.value) == byte
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.rxf_data.value) == 0, "PUSH clears the ISR"
    await FallingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.pc.value) == RX_SET_X
    assert int(dut.rxf_push.value) == 0, "one PUSH pushes once"


@cocotb.test()
async def test_rx_lsb_first_bytes(dut):
    """With in_shift_right, back-to-back bytes arrive in the RX FIFO in order, LSB first."""
    rx = RxFifo(capacity=16)
    await start(dut, clkdiv=1, program=dict(UART_RX_NO_WAIT), rx_fifo=rx)
    await enable(dut)
    sent = [0x55, 0x00, 0xFF, 0xA3, 0x01, 0x80]
    for byte in sent:
        await receive(dut, byte, bits_lsb_first(byte))
    await FallingEdge(dut.clk)
    assert rx.q == sent
    assert int(dut.unsupported.value) == 0


@cocotb.test()
async def test_rx_msb_first(dut):
    """With in_shift_right 0, the first sampled bit ends in bit 7."""
    rx = RxFifo()
    await start(dut, clkdiv=1, program=dict(UART_RX_NO_WAIT), rx_fifo=rx, in_shift_right=0)
    await enable(dut)
    for byte in (0xA3, 0x01):
        await receive(dut, byte, list(reversed(bits_lsb_first(byte))))
    await FallingEdge(dut.clk)
    assert rx.q == [0xA3, 0x01]


@cocotb.test()
async def test_rx_in_base_ignores_other_pins(dut):
    """IN PINS reads pin in_base, whatever the other pins do."""
    rng = random.Random(0x5E11)
    rx = RxFifo(capacity=16)
    await start(dut, clkdiv=1, program=dict(UART_RX_NO_WAIT), rx_fifo=rx)
    sent = []
    for in_base in (1, 17, 23):
        await FallingEdge(dut.clk)
        dut.enable.value = 0
        dut.rst_n.value = 0
        dut.in_base.value = in_base
        await ClockCycles(dut.clk, 2)
        await FallingEdge(dut.clk)
        dut.rst_n.value = 1
        await enable(dut)
        byte = rng.getrandbits(8)
        await receive(dut, byte, bits_lsb_first(byte), in_pin=in_base, rng=rng)
        sent.append(byte)
        await FallingEdge(dut.clk)
        assert rx.q == sent, f"in_base={in_base}"


@cocotb.test()
async def test_push_stalls_while_rx_full(dut):
    """PUSH waits in STALL while rxf_full is high, then pushes the held byte once space frees."""
    rx = RxFifo(capacity=0)
    await start(dut, clkdiv=3, program=dict(UART_RX_NO_WAIT), rx_fifo=rx)
    await enable(dut)
    byte = 0x6B
    state, stalled = await run_to_push(dut, bits_lsb_first(byte))
    assert (state, stalled) == (EXEC, 0)
    await ReadOnly()
    assert int(dut.rxf_push.value) == 0

    for _ in range(5):
        state, pc, stalled = await next_tick(dut)
        assert (state, pc, stalled) == (STALL, RX_PUSH, 1)
        await ReadOnly()
        assert int(dut.rxf_push.value) == 0
        assert int(dut.rxf_data.value) == byte, "the ISR holds its byte through the stall"

    rx.capacity = 1
    for _ in range(2):
        state, pc, _ = await next_tick(dut)
        await ReadOnly()
        if int(dut.rxf_push.value):
            break
    else:
        raise AssertionError("PUSH did not complete after rxf_full fell")
    assert (state, pc) == (STALL, RX_PUSH)
    assert int(dut.rxf_data.value) == byte
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.rxf_data.value) == 0
    await FallingEdge(dut.clk)
    assert rx.q == [byte]
    assert int(dut.pc.value) == RX_SET_X


async def drive_uart_line(dut, pin, bit_clocks, frames):
    """Drive one input pin with UART frames, LSB first, each bit lasting bit_clocks clocks.

    frames is a list of (idle_clocks, byte). The line is high for idle_clocks before each start
    bit and stays high after the last stop bit. Every other pin reads 0
    """
    async def hold(level, clocks):
        for _ in range(clocks):
            await FallingEdge(dut.clk)
            dut.pins_in.value = level << pin

    for idle_clocks, byte in frames:
        await hold(1, idle_clocks)
        await hold(0, bit_clocks)
        for bit in bits_lsb_first(byte):
            await hold(bit, bit_clocks)
        await hold(1, bit_clocks)


async def run_uart_rx(dut, clkdiv, in_base, frames):
    """Run the full UART RX program on pin in_base and return the bytes it pushed."""
    rx = RxFifo(capacity=len(frames))
    await start(dut, clkdiv=clkdiv, program=dict(UART_RX), rx_fifo=rx, in_base=in_base,
                wrap_top=UART_RX_WRAP_TOP, sideset_count=0, sideset_opt=0)
    dut.pins_in.value = 1 << in_base
    await enable(dut)
    bit_clocks = TICKS_PER_BIT * clkdiv
    await cocotb.start_soon(drive_uart_line(dut, in_base, bit_clocks, frames))
    await ClockCycles(dut.clk, 2 * bit_clocks)
    await FallingEdge(dut.clk)
    assert int(dut.unsupported.value) == 0
    assert int(dut.pc.value) == 0, "the program returns to its WAIT after the last byte"
    return rx.q


@cocotb.test()
async def test_uart_rx_program_clkdiv_1(dut):
    """The full RP2040 UART RX program receives back-to-back and spaced bytes at clkdiv 1."""
    rng = random.Random(0x0A11)
    frames = [(0, 0x55), (0, 0x00), (0, 0xFF), (3, 0xA3)]
    frames += [(rng.randrange(0, 20), rng.getrandbits(8)) for _ in range(12)]
    assert await run_uart_rx(dut, 1, 0, frames) == [byte for _, byte in frames]


@cocotb.test()
async def test_uart_rx_program_clkdiv_3(dut):
    """At clkdiv 3 the start edge falls at every phase within a tick, and in_base is 4."""
    rng = random.Random(0x0A13)
    frames = [(idle, rng.getrandbits(8)) for idle in (1, 2, 3, 4, 5, 6, 0, 0)]
    assert await run_uart_rx(dut, 3, 4, frames) == [byte for _, byte in frames]


@cocotb.test()
async def test_wait_pin_stalls_with_side_set(dut):
    """WAIT 1 PIN 3 with in_base 5 waits on pin 8 in STALL, applying side-set, then commits and
    runs its delay from the tick where the pin matches."""
    # wait 1 pin 3 side 0 [2], then set x, 1
    program = {0: 0x32A3, 1: 0xE021}
    await start(dut, clkdiv=2, program=program, in_base=5)
    # Pin 3 is the index, not the pin, so driving it must not end the wait
    dut.pins_in.value = 1 << 3
    await enable(dut)

    state, pc, stalled = await next_tick(dut)
    assert (state, pc, stalled) == (EXEC, 0, 0)
    assert await after_tick(dut) == 0, "side-set applies on the first waiting tick"
    for _ in range(4):
        state, pc, stalled = await next_tick(dut)
        assert (state, pc, stalled) == (STALL, 0, 1)
        assert await after_tick(dut) == 0

    state, pc, stalled = await next_tick(dut)
    dut.pins_in.value = 1 << 8
    await ReadOnly()
    assert int(dut.u_ctrl.commit.value) == 1, "the WAIT commits on the tick the pin matches"
    await RisingEdge(dut.clk)

    for _ in range(2):
        state, pc, _ = await next_tick(dut)
        assert (state, pc) == (DELAY, 1)
    state, pc, _ = await next_tick(dut)
    assert (state, pc) == (EXEC, 1)


@cocotb.test()
async def test_wait_polarity_zero(dut):
    """WAIT 0 PIN 0 stalls while the pin is high and commits on the first tick it is low."""
    # wait 0 pin 0, then set x, 1
    program = {0: 0x2020, 1: 0xE021}
    await start(dut, clkdiv=1, program=program)
    dut.pins_in.value = 0xFFFFFF
    await enable(dut)
    for _ in range(3):
        state, pc, _ = await next_tick(dut)
        assert pc == 0
        await after_tick(dut)
    _, pc, _ = await next_tick(dut)
    dut.pins_in.value = 0xFFFFFE
    await after_tick(dut)
    _, pc, _ = await next_tick(dut)
    assert pc == 1


@cocotb.test()
async def test_wait_on_missing_pin(dut):
    """Pins 24 to 31 read 0: WAIT 0 on one completes at once and WAIT 1 never completes."""
    # wait 0 pin 30, then wait 1 pin 30
    program = {0: 0x203E, 1: 0x20BE}
    await start(dut, clkdiv=1, program=program)
    dut.pins_in.value = 0xFFFFFF
    await enable(dut)
    state, pc, _ = await next_tick(dut)
    assert (state, pc) == (EXEC, 0)
    await after_tick(dut)
    for _ in range(10):
        _, pc, _ = await next_tick(dut)
        assert pc == 1
        await after_tick(dut)
    assert int(dut.stalled.value) == 1
    assert int(dut.unsupported.value) == 0
