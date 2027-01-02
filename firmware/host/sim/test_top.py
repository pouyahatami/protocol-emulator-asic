# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs each example on one state machine, using only the chip's pins.

For a top level that connects fewer than four state machines. TOP_SM selects which one, 0 by
default. Everything goes in and out through ui_in and uo_out, so no internal signal name matters
"""

import os

import cocotb

from asic_bench import call, start
from test_spi import run_messages
from test_uart import check_uart_rx, check_uart_tx

SM = int(os.environ.get("TOP_SM", "0"))


@cocotb.test()
async def test_top_uart_tx(dut):
    await check_uart_tx(dut, SM)


@cocotb.test()
async def test_top_uart_rx(dut):
    await check_uart_rx(dut, SM, rates=(1.0,))


@cocotb.test()
async def test_top_spi_controller(dut):
    """Two 2-byte messages in both directions at SCK = 1 MHz."""
    peripheral = await run_messages(dut, SM, [b"\x9f\x01", b"\x80\x55"], [b"\xc2\x80", b"\x01\xaa"])
    assert (peripheral.sck_periods, peripheral.sck_high_times) == ({60}, {30})


@cocotb.test()
async def test_top_reports_an_unsupported_instruction(dut):
    """mov y, y written past the loader's check sets the flag that only a real decoder drives."""
    _, loader = await start(dut)
    await call(loader.write, 64 * SM, [0xA042])
    await call(loader.start, SM)
    assert (await call(loader.status, SM))["unsupported"]
