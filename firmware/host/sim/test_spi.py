# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs the SPI controller example against a mode 0 peripheral model."""

import cocotb
from cocotb.triggers import FallingEdge

import asic_registers as regs
import program_library as library
from asic_bench import call, start

SCK_BIT, CS_BIT, MOSI_BIT = 1, 2, 3  # uo_out
MISO_BIT = 4  # ui_in


class Peripheral:
    """Mode 0: samples MOSI on SCK rising, changes MISO on SCK falling and on CS_N falling."""

    def __init__(self, bench, replies):
        self.bench = bench
        self.replies = list(replies)
        self.messages = []
        self.sck_periods = set()
        self.sck_high_times = set()

    async def run(self):
        bench = self.bench
        sck, cs_n = 1, 1
        bits = []
        cycle = rise = 0
        while True:
            await FallingEdge(bench.dut.clk)
            cycle += 1
            last_sck, last_cs_n = sck, cs_n
            sck, cs_n = bench.uo_out(SCK_BIT), bench.uo_out(CS_BIT)
            if cs_n:
                if not last_cs_n:
                    assert len(bits) % 8 == 0, f"message ended after {len(bits)} bits"
                    self.messages.append(bytes(
                        int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)))
                continue
            if last_cs_n:
                assert sck == 0, "SCK must be low when CS_N falls"
                bits = []
                reply = [b >> i & 1 for b in self.replies.pop(0) for i in range(7, -1, -1)]
            if sck and not last_sck:
                bits.append(bench.uo_out(MOSI_BIT))
                if len(bits) % 8 != 1:
                    self.sck_periods.add(cycle - rise)
                rise = cycle
            if last_sck and not sck:
                self.sck_high_times.add(cycle - rise)
            if last_cs_n or last_sck and not sck:
                bench.set_ui_in(MISO_BIT, reply[len(bits)] if len(bits) < len(reply) else 0)


async def run_messages(dut, sm, messages, replies, **settings):
    bench, loader = await start(dut)
    peripheral = Peripheral(bench, replies)
    await call(loader.run, sm, library.spi_controller(byte_count=len(messages[0]), **settings))
    cocotb.start_soon(peripheral.run())
    sent = b"".join(messages)
    assert await call(loader.exchange, sm, sent, len(sent)) == b"".join(replies)
    await bench.clocks(200)
    assert peripheral.messages == messages
    return peripheral


@cocotb.test()
async def test_one_byte_messages(dut):
    """CS_N frames each byte, both directions are MSB first, and SCK is 1 MHz with 50% duty."""
    messages = [b"\x9f", b"\x01", b"\x80", b"\x55", b"\x00", b"\xff"]
    replies = [b"\xc2", b"\x80", b"\x01", b"\xaa", b"\xff", b"\x00"]
    peripheral = await run_messages(dut, 0, messages, replies)
    assert (peripheral.sck_periods, peripheral.sck_high_times) == ({60}, {30})


@cocotb.test()
async def test_five_byte_messages(dut):
    """CS_N stays low for all 5 bytes, one more than a FIFO holds."""
    messages = [b"\x03\x12\x34\x56\x00", b"\x9f\xa5\x5a\x0f\xf0"]
    replies = [b"\x00\x11\x22\x33\xe7", b"\xff\xfe\x01\x80\x7e"]
    await run_messages(dut, 2, messages, replies)


@cocotb.test()
async def test_fastest_clock(dut):
    """At 2 clocks per tick SCK is clk/8 and MISO still meets the 2-clock input synchronizer."""
    peripheral = await run_messages(dut, 1, [b"\xa6\x39"], [b"\x5c\xc5"], sck_hz=7_500_000)
    assert (peripheral.sck_periods, peripheral.sck_high_times) == ({8}, {4})


@cocotb.test()
async def test_unread_bytes_stall_without_loss(dut):
    """With 4 bytes unread the controller stalls. Reading them lets the rest through."""
    bench, loader = await start(dut)
    data = bytes(range(0xA1, 0xA7))
    peripheral = Peripheral(bench, [bytes([b ^ 0xFF]) for b in data])
    await call(loader.run, 0, library.spi_controller())
    cocotb.start_soon(peripheral.run())
    await call(loader.send, 0, data)
    await bench.clocks(4000)
    assert (await call(loader.status, 0))["stalled"]
    assert (await call(loader.read_registers, regs.FSTAT))[0] >> 8 & 1, "RX FIFO must be full"
    assert len(peripheral.messages) == 4
    assert await call(loader.receive, 0, 6) == bytes([b ^ 0xFF for b in data])
