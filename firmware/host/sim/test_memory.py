# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Checks the loader's memory access against the top level on this branch."""

import random

import cocotb
from cocotb.triggers import FallingEdge

import loader_frames as lf
import loader_menu
import program_library as library
from asic_bench import HALF_SLOW, call, start


def mem_word(dut, addr):
    """Returns the word stored in the SRAM model, or None if it holds X or Z."""
    bank = (dut.i_imem0, dut.i_imem1, dut.i_imem2, dut.i_imem3)[addr >> 6]
    value = bank.i_SRAM_1P_behavioral.memory[addr & 0x3F].value
    return int(value) if value.is_resolvable else None


def check_memory(dut, addr, words):
    for i, expected in enumerate(words):
        a = (addr + i) % lf.DEPTH
        assert mem_word(dut, a) == expected, f"SRAM word {a}: {mem_word(dut, a)} != {expected}"


async def write_and_check(dut, loader, addr, words):
    await call(loader.write_verified, addr, words)
    check_memory(dut, addr, words)


@cocotb.test()
async def test_length_one_bursts(dut):
    """One data word written and read, the shortest burst, in each of the four macros."""
    _, loader = await start(dut)
    for addr in (0, 17, 64, 191, 255):
        await write_and_check(dut, loader, addr, [0xBE00 | addr])


@cocotb.test()
async def test_programs_across_macro_boundaries(dut):
    """Bursts that cross words 63/64, 127/128 and 191/192, and an example at each start address."""
    _, loader = await start(dut)
    for boundary in (64, 128, 192):
        await write_and_check(dut, loader, boundary - 2, [0xA000 | boundary + i for i in range(4)])
    for sm in range(4):
        await write_and_check(dut, loader, 64 * sm, library.uart_tx().words)


@cocotb.test()
async def test_full_memory_pattern(dut):
    """All 256 words hold their own address, so a missing address bit would show."""
    _, loader = await start(dut)
    await write_and_check(dut, loader, 0, [loader_menu.pattern_word(a) for a in range(256)])


@cocotb.test()
async def test_random_words_and_wrap_at_slow_sclk(dut):
    """Random data in 64 words at SCLK = clk/26, then a burst that wraps from 255 to 0."""
    bench, loader = await start(dut, half=HALF_SLOW)
    rng = random.Random(7)
    await write_and_check(dut, loader, 100, [rng.getrandbits(16) for _ in range(64)])
    words = [0x7E7E, 0x7F7F, 0x0000, 0x0101]
    await bench.transfer(lf.write_frame(254, words, allow_wrap=True))
    check_memory(dut, 254, words)
    reply = await bench.transfer(lf.read_frame(254, 4, allow_wrap=True))
    assert lf.parse_read_reply(reply, 4) == words


@cocotb.test()
async def test_miso_timing_margin(dut):
    """MISO must be stable when the board samples it, just before each SCLK rising edge."""
    _, loader = await start(dut)
    words = [0xFFFF, 0x0000, 0xAAAA, 0x5555, 0x8001, 0x7FFE]
    await call(loader.write, 0, words)
    changes, rises = [], []

    async def watch():
        last = int(dut.uo_out.value) & 1, int(dut.ui_in.value) & 1
        cycle = 0
        while True:
            await FallingEdge(dut.clk)
            cycle += 1
            now = int(dut.uo_out.value) & 1, int(dut.ui_in.value) & 1
            if now[0] != last[0]:
                changes.append(cycle)
            if now[1] > last[1]:
                rises.append(cycle)
            last = now

    watcher = cocotb.start_soon(watch())
    assert await call(loader.read, 0, len(words)) == words
    watcher.cancel()

    # Only the data slots matter: rising edges 33 onward
    data_rises = rises[32:]
    setup = min(r - max([c for c in changes if c <= r], default=-10**6) for r in data_rises)
    hold = min(min([c for c in changes if c > r], default=10**6) - r for r in data_rises)
    dut._log.info("MISO stable for %d clk before and %d clk after each SCLK rise", setup, hold)
    assert setup >= 1
