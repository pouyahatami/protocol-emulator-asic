# SPDX-FileCopyrightText: 2026 Bruce Liu
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for pio_sm_isr against the ISR section in docs/spec/control-fsm.md."""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, ReadOnly

CLOCK_PERIOD_NS = 20


def reference(isr, count, commit, is_in, is_push, in_bits, in_shift_right, in_data):
    """Return (isr, isr_count) after one clock edge."""
    if not commit:
        return isr, count
    if is_push:
        return 0, 0
    if is_in:
        new_bits = in_data & ((1 << in_bits) - 1)
        if in_shift_right:
            new = (isr >> in_bits) | (new_bits << (8 - in_bits))
        else:
            new = ((isr << in_bits) | new_bits) & 0xFF
        return new, min(count + in_bits, 8)
    return isr, count


async def start(dut, in_shift_right=1):
    """Start the clock, then reset with the given shift direction."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())
    await reset(dut, in_shift_right)


async def reset(dut, in_shift_right):
    """Hold reset for two edges with the given shift direction."""
    await FallingEdge(dut.clk)
    dut.rst_n.value = 0
    dut.in_shift_right.value = in_shift_right
    dut.commit.value = 0
    dut.is_in.value = 0
    dut.is_push.value = 0
    dut.in_bits.value = 0
    dut.in_data.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1


async def step(dut, commit=0, is_in=0, is_push=0, in_bits=0, in_data=0):
    """Drive one cycle's inputs away from the clock edge.

    Returns (isr, isr_count) during that cycle, before the edge applies the inputs.
    """
    await FallingEdge(dut.clk)
    dut.commit.value = commit
    dut.is_in.value = is_in
    dut.is_push.value = is_push
    dut.in_bits.value = in_bits
    dut.in_data.value = in_data
    await ReadOnly()
    return int(dut.isr.value), int(dut.isr_count.value)


async def now(dut):
    return await step(dut)


async def shift_in(dut, n, value):
    await step(dut, commit=1, is_in=1, in_bits=n, in_data=value)


async def push(dut):
    await step(dut, commit=1, is_push=1)


@cocotb.test()
async def test_reset_to_zero(dut):
    """Reset clears the ISR and its shift count."""
    await start(dut)
    assert await now(dut) == (0, 0)


@cocotb.test()
async def test_nothing_changes_without_commit(dut):
    """IN and PUSH are ignored on clocks without commit, as between ticks or while stalled."""
    await start(dut)
    await shift_in(dut, 4, 0xF)
    await step(dut, commit=0, is_in=1, in_bits=4, in_data=0x5)
    await step(dut, commit=0, is_push=1)
    assert await now(dut) == (0xF0, 4)


@cocotb.test()
async def test_uart_rx_lsb_first(dut):
    """Eight IN 1s with a right shift, fed LSB first, capture the byte UART sent."""
    await start(dut, in_shift_right=1)
    byte = 0xA6
    for i in range(8):
        await shift_in(dut, 1, (byte >> i) & 1)
    assert await now(dut) == (byte, 8)


@cocotb.test()
async def test_left_shift_msb_first(dut):
    """With a left shift, eight IN 1s fed MSB first capture the byte."""
    await start(dut, in_shift_right=0)
    byte = 0xA6
    for i in range(7, -1, -1):
        await shift_in(dut, 1, (byte >> i) & 1)
    assert await now(dut) == (byte, 8)


@cocotb.test()
async def test_multi_bit_in(dut):
    """IN n takes n bits at once: at the top for a right shift, at the bottom for a left."""
    await start(dut)
    for in_shift_right, expected in ((1, 0b10_110_011), (0, 0b011_110_10)):
        await reset(dut, in_shift_right)
        await shift_in(dut, 3, 0b011)
        await shift_in(dut, 3, 0b110)
        await shift_in(dut, 2, 0b10)
        got = await now(dut)
        assert got == (expected, 8), (
            f"in_shift_right={in_shift_right}: {got}, expected {(expected, 8)}"
        )


@cocotb.test()
async def test_full_byte_in(dut):
    """IN 8 takes the whole byte in one go in either direction."""
    await start(dut)
    for in_shift_right in (1, 0):
        await reset(dut, in_shift_right)
        await shift_in(dut, 8, 0x9E)
        assert await now(dut) == (0x9E, 8)


@cocotb.test()
async def test_bits_above_in_bits_ignored(dut):
    """in_data bits at and above in_bits never reach the ISR."""
    await start(dut)
    for in_shift_right, expected in ((1, 0x80), (0, 0x01)):
        await reset(dut, in_shift_right)
        await shift_in(dut, 1, 0xFF)
        assert await now(dut) == (expected, 1), f"in_shift_right={in_shift_right}"


@cocotb.test()
async def test_count_saturates_at_eight(dut):
    """Shifting past a full ISR keeps the count at 8, and the oldest bits fall out."""
    await start(dut, in_shift_right=1)
    await shift_in(dut, 5, 0b11111)
    await shift_in(dut, 5, 0b00000)
    assert await now(dut) == (0b00000_111, 8)
    await shift_in(dut, 1, 1)
    assert await now(dut) == (0b1_00000_11, 8)


@cocotb.test()
async def test_push_clears(dut):
    """PUSH clears the ISR and the count, and the next IN starts from empty."""
    await start(dut)
    await shift_in(dut, 8, 0x5A)
    await push(dut)
    assert await now(dut) == (0, 0)
    await shift_in(dut, 1, 1)
    assert await now(dut) == (0x80, 1)


@cocotb.test()
async def test_other_instructions_leave_isr(dut):
    """A commit with neither flag, as for JMP, SET, OUT, or PULL, never shifts or clears it."""
    await start(dut)
    await shift_in(dut, 4, 0x9)
    await step(dut, commit=1, is_in=0, is_push=0, in_bits=4, in_data=0xF)
    assert await now(dut) == (0x90, 4)


@cocotb.test()
async def test_random_against_reference(dut):
    """Random IN, PUSH, and other commits match the reference in both shift directions."""
    rng = random.Random(0x1512)
    await start(dut)
    for in_shift_right in (1, 0):
        await reset(dut, in_shift_right)
        isr, count = 0, 0
        for cycle in range(10000):
            # The decoder raises at most one flag, so the stimulus never raises both
            kind = rng.choice(("in", "in", "in", "push", "other"))
            inputs = {
                "commit": int(rng.random() < 0.6),
                "is_in": int(kind == "in"),
                "is_push": int(kind == "push"),
                "in_bits": rng.randrange(1, 9),
                "in_data": rng.randrange(256),
            }
            got = await step(dut, **inputs)
            assert got == (isr, count), (
                f"in_shift_right={in_shift_right} cycle {cycle}: (isr, count) = {got}, "
                f"expected {(isr, count)}"
            )
            isr, count = reference(isr, count, in_shift_right=in_shift_right, **inputs)
