# SPDX-FileCopyrightText: 2026 Bruce Liu
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for fifo, the synchronous shift-queue FIFO, with its default 8-bit, 4-deep size."""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, ReadOnly

# 60 MHz, rounded so that each half period is a whole number of 1 ps steps
CLOCK_PERIOD_NS = 16.666
DATA_WIDTH = 8
DEPTH = 4


class Reference:
    """The FIFO as a Python list, oldest entry first."""

    def __init__(self):
        self.entries = []
        self.overflow = 0

    def outputs(self):
        """Return (empty, full, overflow, pop_data) for the current state."""
        empty = int(len(self.entries) == 0)
        full = int(len(self.entries) == DEPTH)
        pop_data = self.entries[0] if self.entries else 0
        return empty, full, self.overflow, pop_data

    def clock(self, push, push_data, pop):
        """Apply one clock edge. A pop frees its slot before a push on the same edge fills one."""
        if pop and self.entries:
            self.entries.pop(0)
        if push:
            if len(self.entries) < DEPTH:
                self.entries.append(push_data)
            else:
                self.overflow = 1


def outputs(dut):
    return (
        int(dut.empty.value),
        int(dut.full.value),
        int(dut.overflow.value),
        int(dut.pop_data.value),
    )


async def start(dut):
    """Start the clock and hold reset for two edges, with every input idle."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())
    dut.rst_n.value = 0
    dut.push.value = 0
    dut.push_data.value = 0
    dut.pop.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1


async def step(dut, reference, push=0, push_data=0, pop=0):
    """Drive one cycle's inputs on the falling edge, check outputs against the reference.

    The outputs depend only on registers, so they show the state before this cycle's edge.
    Returns those outputs as (empty, full, overflow, pop_data)
    """
    await FallingEdge(dut.clk)
    dut.push.value = push
    dut.push_data.value = push_data
    dut.pop.value = pop
    await ReadOnly()
    got = outputs(dut)
    assert got == reference.outputs(), f"outputs {got}, expected {reference.outputs()}"
    reference.clock(push, push_data, pop)
    return got


@cocotb.test()
async def test_reset_empty(dut):
    """After reset the FIFO is empty, not full, has no overflow, and pop_data is 0."""
    await start(dut)
    reference = Reference()
    assert await step(dut, reference) == (1, 0, 0, 0)


@cocotb.test()
async def test_push_visible_next_cycle(dut):
    """A pushed byte appears on pop_data on the cycle after the push, not the same cycle."""
    await start(dut)
    reference = Reference()
    assert await step(dut, reference, push=1, push_data=0xA5) == (1, 0, 0, 0)
    assert await step(dut, reference) == (0, 0, 0, 0xA5)


@cocotb.test()
async def test_fill_then_drain_in_order(dut):
    """Four pushes fill the FIFO, and four pops return the bytes in the order pushed."""
    await start(dut)
    reference = Reference()
    data = [0x11, 0x22, 0x33, 0x44]
    for byte in data:
        await step(dut, reference, push=1, push_data=byte)
    assert await step(dut, reference) == (0, 1, 0, 0x11)
    for byte in data:
        _, _, _, pop_data = await step(dut, reference, pop=1)
        assert pop_data == byte
    assert await step(dut, reference) == (1, 0, 0, 0)


@cocotb.test()
async def test_push_while_full_drops_and_sets_overflow(dut):
    """A push into a full FIFO is dropped, sets overflow, and leaves the stored bytes unchanged."""
    await start(dut)
    reference = Reference()
    for byte in range(DEPTH):
        await step(dut, reference, push=1, push_data=byte)
    assert await step(dut, reference, push=1, push_data=0x99) == (0, 1, 0, 0)
    assert await step(dut, reference) == (0, 1, 1, 0)
    for byte in range(DEPTH):
        _, _, _, pop_data = await step(dut, reference, pop=1)
        assert pop_data == byte
    assert await step(dut, reference) == (1, 0, 1, 0)


@cocotb.test()
async def test_push_and_pop_while_full_keeps_byte(dut):
    """A push with a pop on a full FIFO stores the new byte last and does not set overflow."""
    await start(dut)
    reference = Reference()
    for byte in range(DEPTH):
        await step(dut, reference, push=1, push_data=byte)
    assert await step(dut, reference, push=1, push_data=0x99, pop=1) == (0, 1, 0, 0)
    assert await step(dut, reference) == (0, 1, 0, 1)
    for byte in [1, 2, 3, 0x99]:
        _, _, _, pop_data = await step(dut, reference, pop=1)
        assert pop_data == byte
    assert await step(dut, reference) == (1, 0, 0, 0)


@cocotb.test()
async def test_push_and_pop_while_empty(dut):
    """On an empty FIFO the pop does nothing and the push is kept."""
    await start(dut)
    reference = Reference()
    assert await step(dut, reference, push=1, push_data=0x5A, pop=1) == (1, 0, 0, 0)
    assert await step(dut, reference) == (0, 0, 0, 0x5A)


@cocotb.test()
async def test_pop_while_empty_does_nothing(dut):
    """Pops on an empty FIFO change nothing, and a later push still works."""
    await start(dut)
    reference = Reference()
    for _ in range(3):
        assert await step(dut, reference, pop=1) == (1, 0, 0, 0)
    await step(dut, reference, push=1, push_data=0x3C)
    assert await step(dut, reference) == (0, 0, 0, 0x3C)


@cocotb.test()
async def test_overflow_sticky_until_reset(dut):
    """Draining the FIFO does not clear overflow. Only reset does."""
    await start(dut)
    reference = Reference()
    for byte in range(DEPTH + 1):
        await step(dut, reference, push=1, push_data=byte)
    for _ in range(DEPTH):
        await step(dut, reference, pop=1)
    for _ in range(3):
        assert await step(dut, reference) == (1, 0, 1, 0)

    await FallingEdge(dut.clk)
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    assert await step(dut, Reference()) == (1, 0, 0, 0)


@cocotb.test()
async def test_random_against_reference(dut):
    """Random pushes, pops, and data match the reference on every cycle."""
    rng = random.Random(0xF1F0)
    await start(dut)
    reference = Reference()
    for _ in range(20000):
        await step(
            dut,
            reference,
            push=int(rng.random() < 0.5),
            push_data=rng.randrange(1 << DATA_WIDTH),
            pop=int(rng.random() < 0.5),
        )
