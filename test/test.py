# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge

CLOCK_PERIOD_NS = 20

# SPI mode 0 timing in clk cycles. ADR-003 limits sclk to clk/16; a 20-cycle period leaves margin
SCLK_HALF_CYCLES = 10
# Chip select falls this long before the first sclk edge and rises this long after the last
CS_SETUP_CYCLES = 4
CS_HOLD_CYCLES = 4
# Chip select stays high at least this long between transfers
CS_GAP_CYCLES = 8
# Two synchronizer flip-flops, then the registers they reset
RESET_LATENCY_CYCLES = 3

OPCODE_WRITE = 0x0002
OPCODE_READ = 0x0003

# Register addresses. State machine n has the block at SM_BASE + n * SM_STRIDE
CTRL = 0x0100
FSTAT = 0x0101
SM_BASE = 0x0110
SM_STRIDE = 0x10
STATUS_OFFSET = 5
TXF_OFFSET = 8
RXF_OFFSET = 9
STATE_MACHINES = 4
FIFO_DEPTH = 4
# CLKDIV, WRAP, SIDESET, OUT and IN: reset values, and the bits each register stores
CONFIG_RESET = [0x0001, 0x1F00, 0x0000, 0x1000, 0x1000]
CONFIG_MASK = [0xFFFF, 0x1F1F, 0x171F, 0x1F1F, 0x101F]

# Four 64-word macros joined into one 256-word memory; address bits 7:6 select the macro
DEPTH = 256
BANK_DEPTH = 64
BANKS = DEPTH // BANK_DEPTH

# ui_in bits used by the loader
SCLK_BIT = 0
CS_N_BIT = 1
MOSI_BIT = 2
LOADER_MASK = (1 << SCLK_BIT) | (1 << CS_N_BIT) | (1 << MOSI_BIT)


def start_clock(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start())


class SpiHost:
    """SPI mode 0 master on the loader pins, playing the RP2350.

    Inputs change on the falling edge of clk, as in the module testbenches. The other ui_in bits
    keep the value in self.other_ui.
    """

    def __init__(self, dut):
        self.dut = dut
        self.sclk = 0
        self.cs_n = 1
        self.mosi = 0
        self.other_ui = 0
        self.half_cycles = SCLK_HALF_CYCLES
        self.cs_hold_cycles = CS_HOLD_CYCLES
        self.cs_gap_cycles = CS_GAP_CYCLES

    def drive(self):
        value = self.other_ui & ~LOADER_MASK & 0xFF
        value |= self.sclk << SCLK_BIT
        value |= self.cs_n << CS_N_BIT
        value |= self.mosi << MOSI_BIT
        self.dut.ui_in.value = value

    async def wait_cycles(self, n):
        for _ in range(n):
            await FallingEdge(self.dut.clk)

    async def transfer(self, words_out):
        """Sends a list of 16-bit words in one chip select frame and returns the words received."""
        words_in = []
        self.cs_n = 0
        self.drive()
        await self.wait_cycles(CS_SETUP_CYCLES)
        for word in words_out:
            received = 0
            for bit in range(15, -1, -1):
                self.mosi = (word >> bit) & 1
                self.drive()
                await self.wait_cycles(self.half_cycles)
                # Mode 0: both sides sample on the rising sclk edge
                received = (received << 1) | int(self.dut.uo_out.value[0])
                self.sclk = 1
                self.drive()
                await self.wait_cycles(self.half_cycles)
                self.sclk = 0
                self.drive()
            words_in.append(received)
        await self.wait_cycles(self.cs_hold_cycles)
        self.cs_n = 1
        self.mosi = 0
        self.drive()
        await self.wait_cycles(self.cs_gap_cycles)
        return words_in

    async def write(self, address, data):
        await self.transfer([OPCODE_WRITE, address] + list(data))

    async def read(self, address, count):
        """Reads count words. Word i arrives while the host sends dummy word i."""
        received = await self.transfer([OPCODE_READ, address] + [0] * count)
        return received[2:]


async def reset(dut):
    """Holds rst_n low for two clock edges with every input idle and ena high.

    Returns once the chip has left reset, three clock edges after the release.
    """
    dut.ena.value = 1
    dut.ui_in.value = 1 << CS_N_BIT
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    for _ in range(RESET_LATENCY_CYCLES):
        await FallingEdge(dut.clk)


def macro_word(dut, address):
    """Reads a word straight from the storage of the SRAM model that holds address."""
    bank = address // BANK_DEPTH
    sram = getattr(dut.user_project, f"i_imem{bank}")
    return int(sram.i_SRAM_1P_behavioral.memory[address % BANK_DEPTH].value)


@cocotb.test()
async def test_reset_state(dut):
    """After reset, MISO idles low, the placeholder outputs are zero and uio stays an input."""
    start_clock(dut)
    await reset(dut)
    await RisingEdge(dut.clk)
    assert int(dut.uo_out.value) == 0, "uo_out must be zero after reset"
    assert int(dut.uio_oe.value) == 0, "the bidirectional pins must stay inputs"
    assert int(dut.uio_out.value) == 0, "the bidirectional output data must stay low"


@cocotb.test()
async def test_reset_passes_through_the_synchronizer(dut):
    """A change of rst_n reaches the registers on the third clock edge, in both directions."""
    start_clock(dut)
    await reset(dut)
    # ui_in[7:3] drives uo_out[7:3] through the placeholder register, so a reset is visible there
    dut.ui_in.value = 0xF8 | (1 << CS_N_BIT)
    await ClockCycles(dut.clk, 2)
    await FallingEdge(dut.clk)
    assert int(dut.uo_out.value) == 0xF8, "the placeholder register must run before the reset"

    for level, before, after in ((0, 0xF8, 0x00), (1, 0x00, 0xF8)):
        dut.rst_n.value = level
        for edge in range(1, RESET_LATENCY_CYCLES + 1):
            await FallingEdge(dut.clk)
            expected = after if edge == RESET_LATENCY_CYCLES else before
            assert int(dut.uo_out.value) == expected, (
                f"rst_n={level}, clock edge {edge}: uo_out={int(dut.uo_out.value):#04x}, "
                f"expected {expected:#04x}"
            )


@cocotb.test()
async def test_every_word_of_every_macro(dut):
    """Writes all 256 words in one burst, checks each lands in its macro, then reads them back."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)

    # The bank number is in the upper byte, so a word written to the wrong macro is detected
    image = [((address // BANK_DEPTH) << 12) ^ (address * 0x0101 & 0x0FFF) for address in
             range(DEPTH)]
    await host.write(0, image)

    for address in range(DEPTH):
        stored = macro_word(dut, address)
        assert stored == image[address], (
            f"word {address} in i_imem{address // BANK_DEPTH}: "
            f"{stored:#06x}, expected {image[address]:#06x}"
        )

    received = await host.read(0, DEPTH)
    for address, (got, expected) in enumerate(zip(received, image)):
        assert got == expected, f"read word {address}: {got:#06x}, expected {expected:#06x}"


@cocotb.test()
async def test_bursts_cross_every_macro_boundary(dut):
    """Bursts run across words 63/64, 127/128 and 191/192, and wrap from 255 to 0."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)
    rng = random.Random(1)

    for boundary in range(BANK_DEPTH, DEPTH + 1, BANK_DEPTH):
        start = boundary - 2
        data = [rng.getrandbits(16) for _ in range(4)]
        await host.write(start, data)
        received = await host.read(start, 4)
        assert received == data, (
            f"burst from word {start}: read {[hex(w) for w in received]}, "
            f"expected {[hex(w) for w in data]}"
        )


def sm_register(state_machine, offset):
    return SM_BASE + state_machine * SM_STRIDE + offset


def check_words(name, received, expected):
    assert received == expected, (
        f"{name}: read {[hex(w) for w in received]}, expected {[hex(w) for w in expected]}"
    )


@cocotb.test()
async def test_registers_after_reset(dut):
    """Every register reads its reset value, and reserved addresses read 0."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)

    check_words("CTRL and FSTAT", await host.read(CTRL, 3), [0x0000, 0xF0F0, 0x0000])
    for n in range(STATE_MACHINES):
        check_words(f"SM {n}", await host.read(sm_register(n, 0), 8), CONFIG_RESET + [0, 0, 0])
        check_words(f"SM {n} RXF", await host.read(sm_register(n, RXF_OFFSET), 2), [0, 0])
    check_words("reserved address", await host.read(0x0200, 2), [0, 0])


@cocotb.test()
async def test_configuration_registers(dut):
    """Each state machine keeps its own configuration, and the program memory does not change."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)
    rng = random.Random(2)

    image = [rng.getrandbits(16) for _ in range(DEPTH)]
    await host.write(0, image)
    values = [[rng.getrandbits(16) for _ in CONFIG_MASK] for _ in range(STATE_MACHINES)]
    for n in range(STATE_MACHINES):
        await host.write(sm_register(n, 0), values[n])
    for n in range(STATE_MACHINES):
        expected = [value & mask for value, mask in zip(values[n], CONFIG_MASK)]
        check_words(f"SM {n}", await host.read(sm_register(n, 0), 5), expected)
    check_words("program memory", await host.read(0, DEPTH), image)

    # While a state machine is enabled its configuration is locked, and the others are not
    await host.write(CTRL, [0x0002])
    for n in range(STATE_MACHINES):
        await host.write(sm_register(n, 0), [0x4321])
        expected = values[n][0] if n == 1 else 0x4321
        check_words(f"SM {n} CLKDIV", await host.read(sm_register(n, 0), 1), [expected])
    check_words("CTRL", await host.read(CTRL, 1), [0x0002])


@cocotb.test()
async def test_tx_fifo_over_spi(dut):
    """A burst fills one TX FIFO, one more byte sets the overflow flag, and a restart clears it."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)

    for n in range(STATE_MACHINES):
        await host.write(sm_register(n, TXF_OFFSET), range(FIFO_DEPTH))
        full = (0xF0F0 & ~(0x0010 << n)) | (0x0001 << n)
        check_words(f"SM {n} full", await host.read(FSTAT, 1), [full])
        status = sm_register(n, STATUS_OFFSET)
        check_words(f"SM {n} no overflow", await host.read(status, 1), [0x0000])
        await host.write(sm_register(n, TXF_OFFSET), [0x55])
        check_words(f"SM {n} overflow", await host.read(status, 1), [0x0400])
        await host.write(CTRL, [0x0010 << n])
        check_words(f"SM {n} restarted", await host.read(status, 1), [0x0000])
        check_words("all FIFOs empty", await host.read(CTRL, 2), [0x0000, 0xF0F0])


@cocotb.test()
async def test_registers_at_the_spi_timing_limits(dut):
    """Memory and registers work at sclk = clk/16, 3 cycles of hold and 5 between transfers."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)
    host.half_cycles = 8
    host.cs_hold_cycles = 3
    host.cs_gap_cycles = 5

    values = [0xAAAA, 0x1515, 0x1212, 0x0A0A, 0x1015]
    await host.write(sm_register(3, 0), values)
    check_words("SM 3", await host.read(sm_register(3, 0), 5), values)
    await host.write(62, [0x8001, 0x7FFE, 0xFFFF, 0x0001])
    check_words("program memory", await host.read(62, 4), [0x8001, 0x7FFE, 0xFFFF, 0x0001])


@cocotb.test()
async def test_unused_inputs_reach_outputs(dut):
    """The placeholder folds ui_in[7:3] and uio_in into uo_out[7:1] one clock later and holds
    it while ena is low."""
    start_clock(dut)
    await reset(dut)

    patterns = [(0x00, 0x00), (0xF8, 0x00), (0x00, 0xFF), (0xA8, 0x5A), (0xF8, 0xFF)]
    for ui_value, uio_value in patterns:
        await FallingEdge(dut.clk)
        dut.ui_in.value = ui_value | (1 << CS_N_BIT)
        dut.uio_in.value = uio_value
        await RisingEdge(dut.clk)
        await FallingEdge(dut.clk)
        expected = (((ui_value >> 3) << 2) | (uio_value >> 6)) ^ (uio_value & 0x3F)
        assert int(dut.uo_out.value) >> 1 == expected, (
            f"ui_in={ui_value:#04x} uio_in={uio_value:#04x}: "
            f"uo_out[7:1]={int(dut.uo_out.value) >> 1:#04x}, expected {expected:#04x}"
        )

    held = int(dut.uo_out.value)
    dut.ena.value = 0
    dut.ui_in.value = 1 << CS_N_BIT
    dut.uio_in.value = 0
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    assert int(dut.uo_out.value) == held, "uo_out[7:1] must hold while ena is low"
