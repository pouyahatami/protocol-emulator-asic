# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs the UART examples, controlled only through the Loader over SPI."""

import cocotb
from cocotb.triggers import FallingEdge, with_timeout

import program_library as library
from asic_bench import call, start

TX_BIT = 4  # uo_out[4]
RX_BIT = 3  # ui_in[3]
CLOCKS_PER_BIT = 520
NOMINAL_CLOCKS_PER_BIT = 60e6 / 115200


async def watch_uart(bench, frames, max_frames):
    """Decodes frames on the TX pin and checks that every bit lasts exactly CLOCKS_PER_BIT."""
    while len(frames) < max_frames:
        while bench.uo_out(TX_BIT):
            await FallingEdge(bench.dut.clk)
        bits = []
        for _ in range(10):
            level = bench.uo_out(TX_BIT)
            for _ in range(CLOCKS_PER_BIT - 1):
                assert bench.uo_out(TX_BIT) == level, f"bit {len(bits)} changes early"
                await FallingEdge(bench.dut.clk)
            bits.append(level)
            await FallingEdge(bench.dut.clk)
        assert (bits[0], bits[9]) == (0, 1), f"bad start or stop bit: {bits}"
        frames.append(sum(bit << i for i, bit in enumerate(bits[1:9])))


async def send_uart(bench, data, clocks_per_bit):
    """Drives frames on the RX pin. Fractional bit lengths are rounded edge by edge."""
    now = 0
    edge = 0.0
    for byte in data:
        for bit in [0] + [byte >> i & 1 for i in range(8)] + [1]:
            bench.set_ui_in(RX_BIT, bit)
            edge += clocks_per_bit
            await bench.clocks(round(edge) - now)
            now = round(edge)


async def wire_tx_to_rx(bench):
    while True:
        await FallingEdge(bench.dut.clk)
        bench.set_ui_in(RX_BIT, bench.uo_out(TX_BIT))


async def check_uart_tx(dut, sm):
    """Seven bytes, more than the FIFO holds, leave as 8N1 frames of 520 clocks per bit."""
    bench, loader = await start(dut)
    data = bytes([0x55, 0x00, 0xFF, 0x01, 0x80, 0xA7, 0x3C])
    frames = []
    await call(loader.run, sm, library.uart_tx())
    watcher = cocotb.start_soon(watch_uart(bench, frames, len(data)))
    await call(loader.send, sm, data)
    await with_timeout(watcher, 2, "ms")
    assert bytes(frames) == data
    status = await call(loader.status, sm)
    assert status["stalled"] and not status["unsupported"] and not status["tx_overflow"]


async def check_uart_rx(dut, sm, rates):
    """Back-to-back bytes are received at 115,200 baud times each rate."""
    bench, loader = await start(dut)
    await call(loader.run, sm, library.uart_rx())
    data = bytes([0x55, 0x00, 0xFF, 0x81])
    for rate in rates:
        sender = cocotb.start_soon(send_uart(bench, data, NOMINAL_CLOCKS_PER_BIT * rate))
        assert await call(loader.receive, sm, len(data)) == data, f"bit length x{rate}"
        await sender
    assert await call(loader.read_available, sm) == b""


@cocotb.test()
async def test_uart_tx(dut):
    await check_uart_tx(dut, sm=0)


@cocotb.test()
async def test_uart_rx_at_three_rates(dut):
    """The nominal rate, and the sender 2% fast and 2% slow."""
    await check_uart_rx(dut, sm=1, rates=(1.0, 0.98, 1.02))


@cocotb.test()
async def test_uart_loopback_on_two_state_machines(dut):
    """TX on state machine 3 and RX on state machine 2 run together, wired uo_out[4] to ui_in[3]."""
    bench, loader = await start(dut)
    await call(loader.run, 2, library.uart_rx())
    await call(loader.run, 3, library.uart_tx())
    cocotb.start_soon(wire_tx_to_rx(bench))
    data = b"Hello, ASIC"
    received = b""
    for start_index in range(0, len(data), 4):
        chunk = data[start_index:start_index + 4]
        await call(loader.send, 3, chunk)
        received += await call(loader.receive, 2, len(chunk))
    assert received == data
