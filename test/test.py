# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer

# 60 MHz. The period is rounded to 16.666 ns so that each half period is a whole number of the
# 1 ps simulation time steps
CLOCK_PERIOD_NS = 16.666

# The inputs are driven this far after a rising clock edge so that the testbench never races the
# sampling edge, and outputs are read this far after one so that nonblocking updates have settled.
SETTLE_NS = 1

# ui_in fields of the instruction-memory access port in src/project.v
ACCESS_WRITE = 0x80
SELECT_IMEM1 = 0x40
ADDRESS_MASK = 0x3F

# Distinct words per memory and address, so that a write that reaches the wrong memory or the wrong
# address is detected. The same addresses are used in both memories on purpose.
WORDS_BY_MEMORY = {
    0: {0x00: 0x1234, 0x01: 0xA55A, 0x2A: 0xFFFF, 0x3F: 0x0001},
    1: {0x00: 0xBEEF, 0x01: 0x0F0F, 0x2A: 0x0000, 0x3F: 0x8000},
}


def start_clock(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())


async def reset(dut):
    """Hold rst_n low across two clock edges and leave the design running with ena asserted."""
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 2)
    await Timer(SETTLE_NS, unit="ns")
    dut.rst_n.value = 1


async def apply_cycle(dut, ui_value, uio_value):
    """Drive one input pattern, then return just after the rising edge that samples it."""
    dut.ui_in.value = ui_value
    dut.uio_in.value = uio_value
    await RisingEdge(dut.clk)
    await Timer(SETTLE_NS, unit="ns")


def access_pins(memory, address, write):
    return (ACCESS_WRITE if write else 0) | (SELECT_IMEM1 if memory else 0) | (address & ADDRESS_MASK)


async def write_word(dut, memory, address, word):
    """Write one word: the first cycle loads the lower byte, the second writes the full word."""
    # The first cycle is a read access of the same address, which leaves the memory unchanged
    await apply_cycle(dut, access_pins(memory, address, write=False), word & 0xFF)
    await apply_cycle(dut, access_pins(memory, address, write=True), word >> 8)


async def read_byte(dut, memory, address, upper_byte):
    """Read one word and return the byte that uio_in[0] selects."""
    await apply_cycle(dut, access_pins(memory, address, write=False), 1 if upper_byte else 0)
    return int(dut.uo_out.value)


async def read_word(dut, memory, address):
    lower_byte = await read_byte(dut, memory, address, upper_byte=False)
    upper_byte = await read_byte(dut, memory, address, upper_byte=True)
    return (upper_byte << 8) | lower_byte


@cocotb.test()
async def test_reset_holds_outputs_low(dut):
    """An asserted reset must clear the dedicated outputs whatever the input pins carry."""
    start_clock(dut)

    dut.ena.value = 1
    dut.ui_in.value = access_pins(0, 0x00, write=False)
    dut.uio_in.value = 0x01
    dut.rst_n.value = 0

    await ClockCycles(dut.clk, 2)
    await Timer(SETTLE_NS, unit="ns")
    assert dut.uo_out.value == 0, "reset must hold the dedicated outputs low"


@cocotb.test()
async def test_words_read_back_from_both_memories(dut):
    """Each memory must return the words written to it, unaffected by writes to the other."""
    start_clock(dut)
    await reset(dut)

    for memory, words in WORDS_BY_MEMORY.items():
        for address, word in words.items():
            await write_word(dut, memory, address, word)

    for memory, words in WORDS_BY_MEMORY.items():
        for address, expected_word in words.items():
            actual_word = await read_word(dut, memory, address)
            assert actual_word == expected_word, (
                f"imem{memory} address {address:#04x}: "
                f"expected {expected_word:#06x}, got {actual_word:#06x}"
            )


@cocotb.test()
async def test_write_access_presents_zero(dut):
    """uo_out must read zero after an edge that sampled a write access instead of a read."""
    start_clock(dut)
    await reset(dut)

    await write_word(dut, 0, 0x05, 0xC3C3)
    assert int(dut.uo_out.value) == 0, "uo_out must be zero after a write access"

    actual_byte = await read_byte(dut, 0, 0x05, upper_byte=False)
    assert actual_byte == 0xC3, f"expected lower byte 0xc3, got {actual_byte:#04x}"


@cocotb.test()
async def test_disabled_design_ignores_accesses(dut):
    """With ena low, no access may reach a memory and uo_out must hold its last value."""
    start_clock(dut)
    await reset(dut)

    await write_word(dut, 1, 0x10, 0x5AA5)
    held_byte = await read_byte(dut, 1, 0x10, upper_byte=True)
    assert held_byte == 0x5A, f"expected upper byte 0x5a, got {held_byte:#04x}"

    dut.ena.value = 0
    await write_word(dut, 1, 0x10, 0x0000)
    await ClockCycles(dut.clk, 2)
    await Timer(SETTLE_NS, unit="ns")
    assert int(dut.uo_out.value) == held_byte, "a disabled design must hold its last read byte"

    dut.ena.value = 1
    actual_word = await read_word(dut, 1, 0x10)
    assert actual_word == 0x5AA5, f"a write with ena low changed the word to {actual_word:#06x}"


@cocotb.test()
async def test_bidirectional_bus_is_never_driven(dut):
    """No protocol owns the bidirectional bus yet, so it must stay released in every state."""
    start_clock(dut)
    await reset(dut)

    await write_word(dut, 0, 0x00, 0xFFFF)
    await read_word(dut, 0, 0x00)
    assert dut.uio_oe.value == 0, "the bidirectional bus must remain an input"
    assert dut.uio_out.value == 0, "the bidirectional output data must stay tied low"
