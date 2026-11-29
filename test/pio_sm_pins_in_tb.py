# SPDX-FileCopyrightText: 2026 Bruce Liu
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for pio_sm_pins_in against the input pin view in docs/spec/control-fsm.md."""

import random

import cocotb
from cocotb.triggers import Timer

SETTLE_NS = 1
NUM_PINS = 24


def reference(pins_in, in_base):
    """pins_rel bit i is pin (in_base + i) mod 32, and pins 24 to 31 read 0."""
    rel = 0
    for i in range(32):
        pin = (in_base + i) % 32
        level = (pins_in >> pin) & 1 if pin < NUM_PINS else 0
        rel |= level << i
    return rel


async def view(dut, pins_in, in_base):
    dut.pins_in.value = pins_in
    dut.in_base.value = in_base
    await Timer(SETTLE_NS, unit="ns")
    return int(dut.pins_rel.value)


@cocotb.test()
async def test_base_zero_is_identity(dut):
    """With in_base = 0, bit i is pin i, and bits 24 to 31 are 0."""
    for pins_in in (0x000000, 0xFFFFFF, 0xA5C35A, 0x000001, 0x800000):
        assert await view(dut, pins_in, 0) == pins_in


@cocotb.test()
async def test_base_selects_bit_zero(dut):
    """Bit 0 of the view is the pin at in_base, so IN PINS, 1 reads that pin."""
    for in_base in range(NUM_PINS):
        assert await view(dut, 1 << in_base, in_base) & 1 == 1, f"in_base={in_base}"
        assert await view(dut, ~(1 << in_base) & 0xFFFFFF, in_base) & 1 == 0, f"in_base={in_base}"


@cocotb.test()
async def test_missing_pins_read_zero(dut):
    """Bases 24 to 31 start on missing pins, which read 0, then wrap round to pin 0."""
    for in_base in range(NUM_PINS, 32):
        # The low (32 - in_base) bits are the missing pins, and the 24 real pins follow
        missing = 32 - in_base
        want = (0xFFFFFF << missing) & 0xFFFFFFFF
        assert await view(dut, 0xFFFFFF, in_base) == want, f"in_base={in_base}"


@cocotb.test()
async def test_walking_one_every_base(dut):
    """A single high pin lands on bit (pin - in_base) mod 32, for every pin and base."""
    for in_base in range(32):
        for pin in range(NUM_PINS):
            got = await view(dut, 1 << pin, in_base)
            assert got == 1 << ((pin - in_base) % 32), f"in_base={in_base} pin={pin}"


@cocotb.test()
async def test_random_against_reference(dut):
    """Random pin levels at every base match the reference."""
    rng = random.Random(0x91B5)
    for _ in range(5000):
        pins_in = rng.randrange(1 << NUM_PINS)
        in_base = rng.randrange(32)
        assert await view(dut, pins_in, in_base) == reference(pins_in, in_base), (
            f"pins_in={pins_in:#08x} in_base={in_base}"
        )
