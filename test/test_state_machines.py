# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs PIO programs on the state machines, using only the chip pins.

Programs are loaded, configured and started over SPI, and bytes move through the FIFO registers.
"""

import os

import cocotb
from cocotb.handle import Force, Release
from cocotb.triggers import FallingEdge, with_timeout

from test import (
    CTRL,
    FSTAT,
    RXF_OFFSET,
    STATUS_OFFSET,
    TXF_OFFSET,
    SpiHost,
    check_words,
    reset,
    sm_register,
    start_clock,
)

# Official RP2040 UART programs, 8 ticks per bit, as in test/pio_sm_tb.py
UART_TX = [
    0x9FA0,  # pull side 1 [7]
    0xF727,  # set x, 7 side 0 [7]
    0x6001,  # out pins, 1
    0x0642,  # jmp x-- 2 [6]
]
UART_RX = [
    0x2020,  # wait 0 pin 0
    0xEA27,  # set x, 7 [10]
    0x4001,  # in pins, 1
    0x0642,  # jmp x-- 2 [6]
    0x8020,  # push
]
# Side-set drives a square wave without the FIFOs: 4 ticks at 0, then 4 ticks at 1
SQUARE_WAVE = [
    0x0301,  # jmp 1 side 0 [3]
    0x1300,  # jmp 0 side 1 [3]
]
# The same on two side-set pins that always have the same level
SQUARE_WAVE_TWO_PINS = [
    0x0301,  # jmp 1 side 0 [3]
    0x1B00,  # jmp 0 side 3 [3]
]
SQUARE_WAVE_HALF_TICKS = 4
TICKS_PER_BIT = 8
UART_FRAME_BITS = 10
# Gate-level simulation has no hierarchy to force a signal in
GATE_LEVEL = os.environ.get("GATES") == "yes"

# State machine pin numbers. Pins 0 to 7 are ui_in, 8 to 15 uo_out and 16 to 23 uio
UI_BASE = 0
UO_BASE = 8
UIO_BASE = 16
TX_PIN = UO_BASE + 4
RX_PIN = UI_BASE + 3

BANK_WORDS = 64
FIFO_DEPTH = 4
STATUS_STALLED = 0x0100
STATUS_UNSUPPORTED = 0x0200
STATUS_PC_MASK = 0x001F


def output_level(dut, pin):
    """Reads one pin, because MISO is unknown while an unwritten memory word waits to be sent."""
    return int(dut.uo_out.value[pin - UO_BASE])


async def start_host(dut):
    """Resets the chip with the UART receive line idle high, and returns the SPI host."""
    start_clock(dut)
    await reset(dut)
    host = SpiHost(dut)
    host.other_ui = 1 << (RX_PIN - UI_BASE)
    host.drive()
    return host


async def run_program(host, state_machine, program, config):
    """Loads a program, writes CLKDIV to IN, and restarts and enables the state machine."""
    await host.write(state_machine * BANK_WORDS, program)
    await host.write(sm_register(state_machine, 0), config)
    enabled = (await host.read(CTRL, 1))[0]
    await host.write(CTRL, [enabled | (0x0011 << state_machine)])


def uart_tx_config(clkdiv, pin):
    return [clkdiv, 0x0300, 0x1100 | pin, 0x1100 | pin, 0x1000]


def uart_rx_config(clkdiv, pin):
    return [clkdiv, 0x0400, 0x0000, 0x1000, 0x1000 | pin]


def square_wave_config(clkdiv, first_pin, pin_count=1):
    return [clkdiv, 0x0100, (pin_count << 8) | first_pin, 0x1000, 0x1000]


async def check_square_wave(dut, pin, half_period, stop_check):
    """Checks on every clock that the pin toggles after exactly half_period clocks.

    Runs until stop_check() is true and returns the number of half periods it has seen
    """
    level = output_level(dut, pin)
    while output_level(dut, pin) == level:
        await FallingEdge(dut.clk)
    half_periods = 0
    while not stop_check():
        level = output_level(dut, pin)
        for clock_index in range(half_period):
            assert output_level(dut, pin) == level, (
                f"pin {pin}: half period {half_periods} ends after {clock_index} clocks, "
                f"expected {half_period}"
            )
            await FallingEdge(dut.clk)
        assert output_level(dut, pin) != level, (
            f"pin {pin}: half period {half_periods} is longer than {half_period} clocks"
        )
        half_periods += 1
    return half_periods


async def receive_uart(dut, pin, clocks_per_bit, count):
    """Decodes frames and checks the level on every clock of every bit."""
    received = []
    while len(received) < count:
        while output_level(dut, pin):
            await FallingEdge(dut.clk)
        bits = []
        for bit_index in range(UART_FRAME_BITS):
            level = output_level(dut, pin)
            for clock_index in range(clocks_per_bit):
                assert output_level(dut, pin) == level, (
                    f"byte {len(received)}: bit {bit_index} changes after {clock_index} clocks, "
                    f"expected {clocks_per_bit}"
                )
                await FallingEdge(dut.clk)
            bits.append(level)
        assert (bits[0], bits[9]) == (0, 1), f"start and stop bits: {bits}"
        received.append(sum(bit << i for i, bit in enumerate(bits[1:9])))
    return received


async def send_uart(host, pin, clocks_per_bit, data):
    """Drives frames on a ui_in pin while SPI transfers continue on the other ui_in pins."""
    mask = 1 << (pin - UI_BASE)
    for byte in data:
        for bit in [0] + [(byte >> i) & 1 for i in range(8)] + [1]:
            host.other_ui = (host.other_ui | mask) if bit else (host.other_ui & ~mask)
            host.drive()
            await host.wait_cycles(clocks_per_bit)


async def read_status(host, state_machine):
    return (await host.read(sm_register(state_machine, STATUS_OFFSET), 1))[0]


async def read_received(host, state_machine, count):
    """Polls RXF until count bytes have arrived."""
    received = []
    while len(received) < count:
        word = (await host.read(sm_register(state_machine, RXF_OFFSET), 1))[0]
        if word & 0x8000:
            received.append(word & 0xFF)
    return received


def check_bytes(name, received, expected):
    assert received == expected, (
        f"{name}: {[hex(b) for b in received]}, expected {[hex(b) for b in expected]}"
    )
    cocotb.log.info("pass: %s: %s", name, [hex(b) for b in received])


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_uart_transmit_on_sm0(dut):
    """UART TX: SM 0 sends more bytes than its FIFO holds, and every bit has the exact length."""
    host = await start_host(dut)
    clkdiv = 27
    data = [0x55, 0x00, 0xFF, 0xA7, 0x01, 0x80]

    await run_program(host, 0, UART_TX, uart_tx_config(clkdiv, TX_PIN))
    receiver = cocotb.start_soon(receive_uart(dut, TX_PIN, clkdiv * TICKS_PER_BIT, len(data)))
    await host.write(sm_register(0, TXF_OFFSET), data[:FIFO_DEPTH])
    for byte in data[FIFO_DEPTH:]:
        while (await host.read(FSTAT, 1))[0] & 0x0001:
            pass
        await host.write(sm_register(0, TXF_OFFSET), [byte])
    check_bytes("UART TX", await with_timeout(receiver, 2, "ms"), data)

    # The next PULL finds an empty FIFO, and no other output moved
    assert await read_status(host, 0) == STATUS_STALLED
    assert int(dut.uo_out.value) | 1 == 0xFF
    assert int(dut.uio_oe.value) == 0


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_uart_receive_on_sm0(dut):
    """UART RX: SM 0 receives a full FIFO of bytes, then more bytes while the host reads."""
    host = await start_host(dut)
    clkdiv = 27
    clocks_per_bit = clkdiv * TICKS_PER_BIT

    await run_program(host, 0, UART_RX, uart_rx_config(clkdiv, RX_PIN))
    first = [0x55, 0x00, 0xFF, 0x81]
    await send_uart(host, RX_PIN, clocks_per_bit, first)
    check_words("FSTAT, SM 0 RX full", await host.read(FSTAT, 1), [0xE1F0])
    check_bytes("UART RX, FIFO full", await read_received(host, 0, len(first)), first)

    second = [0xA7, 0x3C, 0x01, 0x80, 0x7E, 0xC3]
    sender = cocotb.start_soon(send_uart(host, RX_PIN, clocks_per_bit, second))
    received = await with_timeout(
        cocotb.start_soon(read_received(host, 0, len(second))), 2, "ms"
    )
    await sender
    check_bytes("UART RX, while reading", received, second)
    assert await read_status(host, 0) & STATUS_UNSUPPORTED == 0


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_fetch_at_the_smallest_dividers(dut):
    """CLKDIV 0, 1 and 2 all run at 2 clocks per tick, and 3 at 3. The program jumps, wraps and
    has no delay between OUT and JMP, so a late instruction would change the bits."""
    host = await start_host(dut)
    data = [0x55, 0xA7, 0x00]

    for clkdiv, clocks_per_tick in ((0, 2), (1, 2), (2, 2), (3, 3)):
        await host.write(CTRL, [0x0000])
        await run_program(host, 0, UART_TX, uart_tx_config(clkdiv, TX_PIN))
        check_words("CLKDIV", await host.read(sm_register(0, 0), 1), [clkdiv])
        receiver = cocotb.start_soon(
            receive_uart(dut, TX_PIN, clocks_per_tick * TICKS_PER_BIT, len(data))
        )
        await host.write(sm_register(0, TXF_OFFSET), data)
        check_bytes(f"CLKDIV {clkdiv}", await with_timeout(receiver, 1, "ms"), data)
        assert await read_status(host, 0) & STATUS_UNSUPPORTED == 0


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_receive_at_the_smallest_dividers(dut):
    """UART RX at CLKDIV 0, 1 and 2 receives the same bytes at 16 clocks per bit, for each of the
    two ways a start bit can line up with a tick of 2 clocks."""
    host = await start_host(dut)
    data = [0x55, 0xA7, 0x00, 0xFF]

    for clkdiv in (0, 1, 2):
        for extra_clocks in (0, 1):
            await host.write(CTRL, [0x0000])
            await run_program(host, 0, UART_RX, uart_rx_config(clkdiv, RX_PIN))
            await host.wait_cycles(20 + extra_clocks)
            await send_uart(host, RX_PIN, 2 * TICKS_PER_BIT, data)
            received = await read_received(host, 0, len(data))
            check_bytes(f"CLKDIV {clkdiv}, start bit offset {extra_clocks}", received, data)
            assert await read_status(host, 0) == STATUS_STALLED


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_restart_and_resume(dut):
    """A stop holds the pins and PC, an enable resumes there, and a restart begins at address 0."""
    host = await start_host(dut)
    clkdiv = 1000

    await run_program(host, 0, UART_TX, uart_tx_config(clkdiv, TX_PIN))
    await host.write(sm_register(0, TXF_OFFSET), [0x00, 0xA7])
    while output_level(dut, TX_PIN):
        await FallingEdge(dut.clk)
    await host.wait_cycles(10 * clkdiv)
    await host.write(CTRL, [0x0000])
    stopped_pc = await read_status(host, 0) & STATUS_PC_MASK
    assert stopped_pc in (2, 3), f"stopped at PC {stopped_pc}, expected the data loop"
    await host.wait_cycles(20 * clkdiv)
    assert await read_status(host, 0) & STATUS_PC_MASK == stopped_pc
    assert output_level(dut, TX_PIN) == 0, "a stopped state machine must hold its pin"

    # Resume: reading the program back first leaves another word on the SRAM output
    check_words("program while stopped", await host.read(0, 4), UART_TX)
    await host.write(CTRL, [0x0001])
    await host.wait_cycles(10 * clkdiv)
    resumed_status = await read_status(host, 0)
    assert resumed_status & STATUS_PC_MASK in (2, 3)
    assert resumed_status & STATUS_UNSUPPORTED == 0

    # Restart in the middle of the byte: the FIFO is empty, so PULL at address 0 stalls
    await host.write(CTRL, [0x0011])
    await host.wait_cycles(3 * clkdiv)
    assert await read_status(host, 0) == STATUS_STALLED
    assert output_level(dut, TX_PIN) == 1


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_host_access_to_a_running_program(dut):
    """The host cannot read or change the memory of a running state machine, or disturb it."""
    host = await start_host(dut)
    clkdiv = 27
    data = [0x55, 0xA7, 0x00, 0xFF]
    other_words = [0x1234, 0xABCD, 0x0F0F, 0x8001]

    await run_program(host, 0, UART_TX, uart_tx_config(clkdiv, TX_PIN))
    receiver = cocotb.start_soon(receive_uart(dut, TX_PIN, clkdiv * TICKS_PER_BIT, len(data)))
    await host.write(sm_register(0, TXF_OFFSET), data)
    await host.write(0, [0xFFFF] * 4)
    check_words("running program", await host.read(0, 4), [0] * 4)
    for bank in range(1, 4):
        await host.write(bank * BANK_WORDS, other_words)
        check_words(f"SM {bank}", await host.read(bank * BANK_WORDS, 4), other_words)
    check_bytes("UART TX", await with_timeout(receiver, 2, "ms"), data)

    await host.write(CTRL, [0x0000])
    check_words("stopped program", await host.read(0, 4), UART_TX)


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_host_pins_cannot_be_driven(dut):
    """A program that writes pins 0 to 8 changes neither MISO nor any other output."""
    host = await start_host(dut)

    # OUT PINS to 8 pins from pin 1, and side-set 0 on pin 0
    await run_program(host, 0, [0x80A0, 0x6008], [2, 0x0100, 0x0100, 0x1801, 0x1000])
    await host.write(sm_register(0, TXF_OFFSET), [0x00, 0xFF, 0x00])
    assert await read_status(host, 0) == STATUS_STALLED
    assert (await host.read(FSTAT, 1))[0] & 0x0010, "the program must have used every byte"
    assert int(dut.uo_out.value) == 0xFE
    await host.write(CTRL, [0x0000])
    check_words("MISO still works", await host.read(0, 2), [0x80A0, 0x6008])


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_program_reads_every_pin(dut):
    """IN PINS sees ui_in at pins 0 to 7, uo_out at 8 to 15 and uio_in at 16 to 23."""
    host = await start_host(dut)
    host.other_ui = 0xA8
    host.drive()
    dut.uio_in.value = 0x5C

    # in pins, 8 then push. A right shift by 8 bits replaces the whole ISR
    for base, expected, mask in ((UI_BASE, 0xA8, 0xF8), (UO_BASE, 0xFE, 0xFE),
                                 (UIO_BASE, 0x5C, 0xFF)):
        await host.write(CTRL, [0x0000])
        await run_program(host, 0, [0x4008, 0x8020], [2, 0x0100, 0x0000, 0x1000, 0x1000 | base])
        received = await read_received(host, 0, 1)
        check_bytes(f"pins from {base}", [received[0] & mask], [expected])


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_four_programs_at_once(dut):
    """Four different programs run together: UART TX, UART RX, a second UART TX and a square wave,
    each with its own divider and pin. The square wave is checked on every clock."""
    host = await start_host(dut)
    wave_pin = UO_BASE + 1
    second_tx_pin = UO_BASE + 7
    wave_clkdiv = 5
    receive_clkdiv = 19
    finished = []

    await run_program(host, 3, SQUARE_WAVE, square_wave_config(wave_clkdiv, wave_pin))
    wave = cocotb.start_soon(
        check_square_wave(dut, wave_pin, wave_clkdiv * SQUARE_WAVE_HALF_TICKS, lambda: finished)
    )
    await run_program(host, 1, UART_RX, uart_rx_config(receive_clkdiv, RX_PIN))
    await run_program(host, 0, UART_TX, uart_tx_config(27, TX_PIN))
    await run_program(host, 2, UART_TX, uart_tx_config(1, second_tx_pin))
    check_words("CTRL", await host.read(CTRL, 1), [0x000F])

    slow_data = [0x55, 0x00, 0xFF, 0xA7]
    fast_data = [0x3C, 0x81, 0x00, 0x7E]
    received_data = [0xC3, 0x01, 0x80, 0x5A]
    slow = cocotb.start_soon(receive_uart(dut, TX_PIN, 27 * TICKS_PER_BIT, len(slow_data)))
    fast = cocotb.start_soon(receive_uart(dut, second_tx_pin, 2 * TICKS_PER_BIT, len(fast_data)))
    sender = cocotb.start_soon(
        send_uart(host, RX_PIN, receive_clkdiv * TICKS_PER_BIT, received_data)
    )
    await host.write(sm_register(0, TXF_OFFSET), slow_data)
    await host.write(sm_register(2, TXF_OFFSET), fast_data)

    received = await with_timeout(
        cocotb.start_soon(read_received(host, 1, len(received_data))), 2, "ms"
    )
    check_bytes("SM 0 UART TX", await with_timeout(slow, 2, "ms"), slow_data)
    check_bytes("SM 1 UART RX", received, received_data)
    check_bytes("SM 2 UART TX", await with_timeout(fast, 2, "ms"), fast_data)
    await sender
    finished.append(True)
    half_periods = await wave
    assert half_periods > 1000
    cocotb.log.info("pass: SM 3 square wave: %d exact half periods", half_periods)

    # SM 0 and 2 wait at PULL, SM 1 at WAIT, and SM 3 runs
    for n, pc in ((0, 0), (1, 0), (2, 0)):
        assert await read_status(host, n) == STATUS_STALLED | pc, f"SM {n}"
    assert await read_status(host, 3) & ~STATUS_PC_MASK == 0
    assert int(dut.uio_oe.value) == 0


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_reload_one_while_three_run(dut):
    """SM 2 is stopped, loaded with another program and restarted while SM 0 sends, SM 1 receives
    and SM 3 drives a square wave. Then SM 0 is restarted alone."""
    host = await start_host(dut)
    wave_pin = UO_BASE + 1
    reloaded_pin = UO_BASE + 7
    clkdiv = 54
    finished = []

    await run_program(host, 3, SQUARE_WAVE, square_wave_config(3, wave_pin))
    wave = cocotb.start_soon(
        check_square_wave(dut, wave_pin, 3 * SQUARE_WAVE_HALF_TICKS, lambda: finished)
    )
    await run_program(host, 0, UART_TX, uart_tx_config(clkdiv, TX_PIN))
    await run_program(host, 1, UART_RX, uart_rx_config(clkdiv, RX_PIN))
    await run_program(host, 2, SQUARE_WAVE, square_wave_config(7, reloaded_pin))

    data = [0xA7, 0x00, 0x55, 0xFF]
    transmitter = cocotb.start_soon(receive_uart(dut, TX_PIN, clkdiv * TICKS_PER_BIT, len(data)))
    sender = cocotb.start_soon(send_uart(host, RX_PIN, clkdiv * TICKS_PER_BIT, data))
    await host.write(sm_register(0, TXF_OFFSET), data)

    await host.write(CTRL, [0x000B])
    check_words("SM 2 old program", await host.read(2 * BANK_WORDS, 2), SQUARE_WAVE)
    await run_program(host, 2, UART_TX, uart_tx_config(4, reloaded_pin))
    assert not transmitter.done() and not sender.done(), "the reload must overlap the traffic"
    reloaded = cocotb.start_soon(receive_uart(dut, reloaded_pin, 4 * TICKS_PER_BIT, 2))
    await host.write(sm_register(2, TXF_OFFSET), [0x3C, 0xC3])
    check_bytes("SM 2, new program", await with_timeout(reloaded, 1, "ms"), [0x3C, 0xC3])

    await sender
    check_bytes("SM 1 UART RX", await read_received(host, 1, len(data)), data)
    check_bytes("SM 0 UART TX", await with_timeout(transmitter, 2, "ms"), data)

    # A restart empties only the FIFOs of its own state machine
    await host.write(sm_register(0, TXF_OFFSET), [0x00] * FIFO_DEPTH)
    await send_uart(host, RX_PIN, clkdiv * TICKS_PER_BIT, [0x42])
    await host.write(CTRL, [0x001F])
    await host.wait_cycles(4 * clkdiv)
    assert output_level(dut, TX_PIN) == 1, "SM 0 must stop sending"
    assert await read_status(host, 0) == STATUS_STALLED
    check_words("FSTAT", await host.read(FSTAT, 1), [0xD0F0])
    check_bytes("SM 1 byte kept", await read_received(host, 1, 1), [0x42])

    finished.append(True)
    half_periods = await wave
    assert half_periods > 1000
    cocotb.log.info("pass: SM 3 square wave: %d exact half periods", half_periods)


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_two_state_machines_on_one_pin(dut):
    """SM 1 drives pins 9 and 10, SM 2 pins 10 and 11. On every clock pin 10 is 0 when either of
    them asks for 0. A stopped state machine holds the pin at 0 until it is restarted."""
    host = await start_host(dut)
    own_pin_1, shared_pin, own_pin_2 = 9, 10, 11

    await run_program(host, 1, SQUARE_WAVE_TWO_PINS, square_wave_config(7, own_pin_1, 2))
    await run_program(host, 2, SQUARE_WAVE_TWO_PINS, square_wave_config(11, shared_pin, 2))
    seen = set()
    for _ in range(3000):
        levels = (output_level(dut, own_pin_1), output_level(dut, own_pin_2))
        seen.add(levels)
        assert output_level(dut, shared_pin) == (levels[0] & levels[1]), f"own pins {levels}"
        await FallingEdge(dut.clk)
    assert len(seen) == 4, f"only saw {seen}"

    # One tick now lasts longer than a transfer, so SM 2 can be stopped while its pins are 0
    await host.write(CTRL, [0x0002])
    await host.write(sm_register(2, 0), [2000])
    await host.write(CTRL, [0x0046])
    while output_level(dut, own_pin_2):
        await FallingEdge(dut.clk)
    await host.write(CTRL, [0x0002])
    for _ in range(500):
        assert output_level(dut, own_pin_2) == 0
        assert output_level(dut, shared_pin) == 0, "the stopped state machine must hold the pin"
        await FallingEdge(dut.clk)

    # Restart without enable releases the pin to SM 1
    await host.write(CTRL, [0x0042])
    for _ in range(500):
        assert output_level(dut, own_pin_2) == 1
        assert output_level(dut, shared_pin) == output_level(dut, own_pin_1)
        await FallingEdge(dut.clk)


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_one_state_machine_reads_the_output_of_another(dut):
    """SM 3 receives through uo_out[4] what SM 0 sends there, without a wire outside the chip."""
    host = await start_host(dut)
    data = [0x55, 0x00, 0xFF, 0xA7]
    await run_program(host, 3, UART_RX, uart_rx_config(4, TX_PIN))
    await run_program(host, 0, UART_TX, uart_tx_config(4, TX_PIN))
    await host.write(sm_register(0, TXF_OFFSET), data)
    received = await with_timeout(
        cocotb.start_soon(read_received(host, 3, len(data))), 2, "ms"
    )
    check_bytes("SM 0 to SM 3", received, data)


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_each_state_machine_uses_its_own_configuration(dut):
    """No two state machines have the same wrap target and pair of shift directions, and each one
    must follow its own. The other three are configured but stopped."""
    host = await start_host(dut)
    # Words 1 to 4 are wrap targets. The PC shows which PULL the program waits at
    program = [
        0x0006,  # 0: jmp 6
        0x80A0,  # 1 to 4: pull
        0x80A0,
        0x80A0,
        0x80A0,
        0x0005,  # 5: jmp 5, never reached
        0x80A0,  # 6: pull
        0x6304,  # 7: out pins, 4 [3]
        0x4004,  # 8: in pins, 4
        0x8020,  # 9: push, then wrap
    ]
    first_pin = UO_BASE + 1
    out_right = (1, 1, 0, 0)
    in_right = (1, 0, 1, 0)

    for n in range(4):
        await host.write(n * BANK_WORDS, program)
        await host.write(sm_register(n, 0), [
            2, 0x0900 | (n + 1), 0x0000,
            (out_right[n] << 12) | 0x0400 | first_pin, (in_right[n] << 12) | first_pin,
        ])
    for n in range(4):
        await host.write(sm_register(n, TXF_OFFSET), [0xA6])
        await host.write(CTRL, [0x0001 << n])
        # A right shift sends the low half first, and puts received bits in the high half
        sent = 0x6 if out_right[n] else 0xA
        expected = sent << 4 if in_right[n] else sent
        check_bytes(f"SM {n}", await read_received(host, n, 1), [expected])
        assert await read_status(host, n) == STATUS_STALLED | (n + 1), f"SM {n} wrap target"
        # The restart releases the four pins for the next state machine
        await host.write(CTRL, [0x00F0])


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_full_receive_fifo_stalls_only_its_owner(dut):
    """A program that pushes without a pause waits at PUSH when its FIFO is full and loses no byte.
    The other three state machines have empty FIFOs and keep running."""
    host = await start_host(dut)
    square_wave_pin = UO_BASE + 1

    for n in range(4):
        await run_program(host, n, [0x4008, 0x8020], [2, 0x0100, 0x0000, 0x1000, 0x1000 | UIO_BASE])
        for other in range(4):
            if other != n:
                await run_program(host, other, SQUARE_WAVE,
                                  square_wave_config(2, square_wave_pin + other))
        dut.uio_in.value = 0x11 * (n + 1)
        # Old bytes from before the input change leave first
        await read_received(host, n, FIFO_DEPTH + 2)
        only_this_one_full = (0xF000 & ~(0x1000 << n)) | (0x0100 << n) | 0x00F0
        check_words(f"FSTAT, SM {n} RX full", await host.read(FSTAT, 1), [only_this_one_full])
        for state_machine in range(4):
            status = await read_status(host, state_machine)
            if state_machine == n:
                assert status == STATUS_STALLED | 1, f"SM {n} must wait at PUSH: {status:#06x}"
            else:
                assert status & STATUS_STALLED == 0, f"SM {state_machine} must run"

        # Four bytes wait in the FIFO and one in the ISR. The byte after them is the new level
        dut.uio_in.value = 0xC3
        received = await read_received(host, n, FIFO_DEPTH + 2)
        check_bytes(f"SM {n}", received, [0x11 * (n + 1)] * (FIFO_DEPTH + 1) + [0xC3])
        await host.write(CTRL, [0x00F0])


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_illegal_instruction_is_reported_by_its_owner(dut):
    """STATUS[9] is set only for the state machine that met the illegal instruction."""
    host = await start_host(dut)
    for n in range(4):
        await host.write(n * BANK_WORDS, SQUARE_WAVE)
    for n in range(4):
        await host.write(n * BANK_WORDS, [0xFFFF])
        await host.write(CTRL, [0x00FF])
        for state_machine in range(4):
            status = await read_status(host, state_machine)
            expected = STATUS_UNSUPPORTED if state_machine == n else 0
            assert status & STATUS_UNSUPPORTED == expected, f"SM {state_machine}, bad SM {n}"
        await host.write(CTRL, [0x0000])
        await host.write(n * BANK_WORDS, SQUARE_WAVE)


@cocotb.test(timeout_time=10, timeout_unit="ms")
async def test_reset_while_programs_run(dut):
    """rst_n low for one clock stops all four state machines and releases every output. The
    programs stay in memory and run again."""
    host = await start_host(dut)
    for n in range(4):
        await run_program(host, n, SQUARE_WAVE, square_wave_config(3 + n, UO_BASE + 1 + n))
    while int(dut.uo_out.value) & 0x1E:
        await FallingEdge(dut.clk)

    dut.rst_n.value = 0
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    for _ in range(200):
        assert int(dut.uo_out.value) == 0xFE
        await FallingEdge(dut.clk)
    check_words("CTRL and FSTAT", await host.read(CTRL, 2), [0x0000, 0xF0F0])
    for n in range(4):
        assert await read_status(host, n) == 0
        check_words(f"SM {n}", await host.read(sm_register(n, 0), 3), [0x0001, 0x1F00, 0x0000])
        check_words(f"SM {n} program", await host.read(n * BANK_WORDS, 2), SQUARE_WAVE)

    # All four start on the same clock with one write, so equal programs stay in step
    for n in range(4):
        await host.write(sm_register(n, 0), square_wave_config(3, UO_BASE + 1 + n))
    await host.write(CTRL, [0x00FF])
    levels_seen = set()
    for _ in range(200):
        levels_seen.add((int(dut.uo_out.value) >> 1) & 0xF)
        await FallingEdge(dut.clk)
    assert levels_seen == {0x0, 0xF}, f"levels {levels_seen}"


@cocotb.test(skip=GATE_LEVEL, timeout_time=10, timeout_unit="ms")
async def test_uio_output_path(dut):
    """Each state machine can drive the uio pins once pio_sm controls the pin direction.

    pio_sm holds pins_oe at 0, so this test forces it, which works in RTL simulation only
    """
    host = await start_host(dut)
    for n in range(4):
        pin = UIO_BASE + 2 * n
        # Side-set writes 0 to one pin, then the program waits on the empty FIFO
        await run_program(host, n, [0x80A0], square_wave_config(2, pin))
        await host.wait_cycles(10)
        assert (int(dut.uio_out.value), int(dut.uio_oe.value)) == (0, 0), f"SM {n} released"

        pins_oe = dut.user_project.gen_sm[n].i_sm_slot.pins_oe
        pins_oe.value = Force(0x3 << pin)
        await host.wait_cycles(1)
        driven = (int(dut.uio_out.value), int(dut.uio_oe.value))
        # The first pin is driven to 0 and the next one, which was never written, to 1
        assert driven == (0x2 << 2 * n, 0x3 << 2 * n), f"SM {n}: {driven}"
        pins_oe.value = Release()
        await host.write(CTRL, [0x0010 << n])
