# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs one protocol case on the full design, using only its pins.

run_protocol_checks.py starts this test once for each case and passes the case in a JSON file. The
test loads the program over SPI, starts it and moves data through the FIFOs. It checks only that the
load succeeded. It records what the chip returned, and run_protocol_checks.py compares that record
and the waveform with what was sent. See docs/protocol_decode.md.
"""

import json
import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

import asic_registers as regs
import program_library
from far_end_models import SpiMemory, send_uart
from test import CTRL, FSTAT, SpiHost, check_words, reset

WORDS_PER_PROGRAM = 64
RXF_READ_BURST = 4

BUILDERS = {
    "uart_tx": lambda case: program_library.uart_tx(clk_hz=case["clk_hz"], baud=case["rate"]),
    "uart_rx": lambda case: program_library.uart_rx(clk_hz=case["clk_hz"], baud=case["rate"]),
    "spi": lambda case: program_library.spi_controller(
        clk_hz=case["clk_hz"], sck_hz=case["rate"], byte_count=len(case["messages"][0])),
}


def build_program(case):
    """Returns the instruction and configuration words, with the changes the case asks for."""
    if case["clkdiv"] is None:
        program = BUILDERS[case["protocol"]](case)
    else:
        # The builders refuse dividers below 2, so build at a slow rate and replace the divider
        program = BUILDERS[case["protocol"]](dict(case, rate=case["clk_hz"] // 1000))
    words, config = list(program.words), list(program.config)
    if case["clkdiv"] is not None:
        config[regs.CLKDIV] = case["clkdiv"]
    for index, word in case["changed_words"].items():
        assert word, "a planted fault must change the program"
        words[int(index)] ^= word
    for index, word in case["changed_config"].items():
        assert word, "a planted fault must change the configuration"
        config[int(index)] ^= word
    return words, config


class Chip:
    """The chip as its host sees it: SPI transfers on ui_in[2:0] and uo_out[0]."""

    def __init__(self, host, state_machine):
        self.host = host
        self.state_machine = state_machine

    def register(self, offset):
        return regs.sm_register(self.state_machine, offset)

    async def load_and_start(self, words, config):
        """Loads the program and its configuration, reads both back, and starts the program."""
        address = regs.memory_address(self.state_machine)
        assert len(words) <= WORDS_PER_PROGRAM
        await self.host.write(address, words)
        check_words("program", await self.host.read(address, len(words)), words)
        await self.host.write(self.register(0), config)
        check_words("configuration", await self.host.read(self.register(0), 5), config)
        await self.host.write(CTRL, [0x0011 << self.state_machine])

    async def exchange(self, data, receive_count, max_polls):
        """Sends data and receives receive_count bytes, never overfilling the TX FIFO.

        Gives up after max_polls polls in a row without progress and returns the bytes so far
        """
        unsent = list(data)
        received = []
        polls = 0
        while (unsent or len(received) < receive_count) and polls < max_polls:
            polls += 1
            if unsent:
                state = (await self.host.read(FSTAT, 1))[0] >> self.state_machine
                # Bit 4 is TX empty and bit 0 is TX full
                room = regs.FIFO_DEPTH if state >> 4 & 1 else 1 - (state & 1)
                if room:
                    await self.host.write(self.register(regs.TXF), unsent[:room])
                    del unsent[:room]
                    polls = 0
            if len(received) < receive_count:
                replies = await self.host.read(self.register(regs.RXF), RXF_READ_BURST)
                found = [word & 0xFF for word in replies if word & regs.RXF_VALID]
                received += found
                polls = 0 if found else polls
        return bytes(received)

    async def read_stream(self, count, max_words):
        """Reads RXF in one long transfer, the fastest way to empty the RX FIFO."""
        received = []
        for _ in range(0, max_words, 32):
            replies = await self.host.read(self.register(regs.RXF), 32)
            received += [word & 0xFF for word in replies if word & regs.RXF_VALID]
            if len(received) >= count:
                break
        return bytes(received)


async def wait_until_quiet(dut, wire, quiet_ps, limit_ps):
    """Waits until the wire has not changed for quiet_ps, or until limit_ps have passed."""
    waited = 0
    unchanged = 0
    level = str(wire.value)
    step = max(quiet_ps // 200, 2000)
    while unchanged < quiet_ps and waited < limit_ps:
        await Timer(step, unit="ps")
        waited += step
        now = str(wire.value)
        unchanged = unchanged + step if now == level else 0
        level = now
    await FallingEdge(dut.clk)


@cocotb.test()
async def test_protocol_case(dut):
    """Runs the case in the file named by PROTOCOL_CASE and writes the record next to it."""
    path = Path(os.environ["PROTOCOL_CASE"])
    case = json.loads(path.read_text(encoding="utf-8"))
    half_ps = round(10**12 / case["clk_hz"] / 2)
    cocotb.start_soon(Clock(dut.clk, 2 * half_ps, unit="ps").start())
    await reset(dut)
    host = SpiHost(dut)
    host.half_cycles = case["host_half_cycles"]
    # Both protocol inputs idle high
    host.other_ui = 0b0001_1000
    host.drive()
    await host.wait_cycles(4)
    dut.protocol_capture.value = 1

    chip = Chip(host, case["state_machine"])
    words, config = build_program(case)
    await chip.load_and_start(words, config)

    data = b"".join(bytes(message) for message in case["messages"])
    bit_ps = 10**12 / case["rate"]
    problems = []
    received = b""
    if case["protocol"] == "uart_tx":
        await chip.exchange(data, 0, case["max_polls"])
        await wait_until_quiet(dut, dut.uart_tx, int(12 * bit_ps), int(80 * bit_ps * 10))
    elif case["protocol"] == "uart_rx":
        if case["sender_delay_ps"]:
            await Timer(case["sender_delay_ps"], unit="ps")
        sender = cocotb.start_soon(send_uart(host, data, bit_ps * case["sender_bit_scale"]))
        words_per_byte = 10 * bit_ps * case["sender_bit_scale"] / (
            32 * host.half_cycles * 2 * half_ps)
        received = await chip.read_stream(len(data), int(len(data) * words_per_byte) + 160)
        await sender
        await Timer(int(12 * bit_ps), unit="ps")
        received += await chip.read_stream(1, 1)
    else:
        memory = SpiMemory(dut, host, bytes(case["identification"]), bytes(case["contents"]),
                           case["output_delay_ps"])
        cocotb.start_soon(memory.run())
        received = await chip.exchange(data, len(data), case["max_polls"])
        await wait_until_quiet(dut, dut.spi_cs_n, int(20 * bit_ps), int(200 * bit_ps))
        problems = memory.problems

    status = (await host.read(chip.register(regs.STATUS), 1))[0]
    record = {
        "chip_received": received.hex(),
        "clock_ps": 2 * half_ps,
        "device_problems": problems,
        "unsupported": bool(status & regs.STATUS_UNSUPPORTED),
        "tx_overflow": bool(status & regs.STATUS_TX_OVERFLOW),
        "instructions": len(words),
        "clkdiv": config[regs.CLKDIV],
    }
    path.with_suffix(".record.json").write_text(json.dumps(record), encoding="utf-8")
