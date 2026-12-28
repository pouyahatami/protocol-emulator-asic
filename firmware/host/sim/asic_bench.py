# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Clock, reset, pins and SPI master shared by the RTL tests.

The board's own Loader class runs unchanged in a thread, and its transfer function drives the
pins with the spi_mode0 operations that the board also uses. Inputs change on the falling edge of
clk and outputs are read on the falling edge, half a period after they settle.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import ClockCycles, FallingEdge

import loader_board
import spi_mode0

# 60.0024 MHz, the period ADR-006 sets for testbenches
CLOCK_PERIOD_PS = 16666

# SCLK half period in clk periods. 8 is the shortest that ADR-003 allows
HALF_AT_LIMIT = 8
HALF_SLOW = 13

SPI_BITS = {spi_mode0.SCLK: 0, spi_mode0.CS_N: 1, spi_mode0.MOSI: 2}


class Bench:
    def __init__(self, dut, half):
        self.dut = dut
        self.half = half
        # CS_N, and the UART RX pin ui_in[3], idle high
        self.ui_in = 0b00001010

    def set_ui_in(self, bit, level):
        self.ui_in = self.ui_in & ~(1 << bit) | level << bit
        self.dut.ui_in.value = self.ui_in

    def uo_out(self, bit):
        return int(self.dut.uo_out.value) >> bit & 1

    async def clocks(self, count):
        await ClockCycles(self.dut.clk, count, rising=False)

    async def transfer(self, data):
        bits = []
        await FallingEdge(self.dut.clk)
        for op in spi_mode0.transfer_ops(data):
            if op[0] == spi_mode0.SET:
                self.set_ui_in(SPI_BITS[op[1]], op[2])
            elif op[0] == spi_mode0.WAIT:
                await self.clocks(self.half * op[1])
            else:
                bits.append(self.uo_out(0))
        return spi_mode0.bits_to_bytes(bits)


async def start(dut, half=HALF_AT_LIMIT):
    """Starts the clock, resets the chip and returns the bench and a Loader."""
    bench = Bench(dut, half)
    cocotb.start_soon(Clock(dut.clk, CLOCK_PERIOD_PS, unit="ps").start())
    dut.rst_n.value = 0
    dut.uio_in.value = 0
    dut.ui_in.value = bench.ui_in
    if hasattr(dut, "ena"):
        dut.ena.value = 1
    await bench.clocks(4)
    dut.rst_n.value = 1
    await bench.clocks(4)
    return bench, loader_board.Loader(resume(bench.transfer), max_polls=60)


def call(function, *args, **kwargs):
    """Runs a blocking Loader method in a thread while the simulation advances."""
    return bridge(function)(*args, **kwargs)
