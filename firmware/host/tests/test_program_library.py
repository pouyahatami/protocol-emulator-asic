# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""PC tests for the example programs, their register words and the register helpers."""

import pytest

import asic_registers as regs
import pio_asm
import program_library as library

# Output of pioasm 2.2.0 for the sources in program_library.py
PIOASM_UART_TX = [0x9FA0, 0xF727, 0x6001, 0x0642]
PIOASM_UART_RX = [0x2020, 0xEA27, 0x4001, 0x0642, 0x8020]
PIOASM_SPI_2_BYTES = [
    0x91A0, 0xE027, 0x6101, 0x4801, 0x0842, 0x8020,
    0x80A0, 0xE027, 0x6101, 0x4801, 0x0848, 0x8020,
]


def test_words_match_pioasm():
    assert library.uart_tx().words == PIOASM_UART_TX
    assert library.uart_rx().words == PIOASM_UART_RX
    assert library.spi_controller(byte_count=2).words == PIOASM_SPI_2_BYTES


def test_uart_registers_at_60_mhz():
    """65 clocks per tick give 115,385 baud. TX is uo_out[4], pin 12; RX is ui_in[3], pin 3."""
    assert library.uart_tx().config == [65, 0x0300, 0x110C, 0x110C, 0x1000]
    assert library.uart_rx().config == [65, 0x0400, 0x0000, 0x1000, 0x1003]


def test_uart_registers_match_the_specification_example():
    """host-interface.md: 0036 0300 1100+P 1100+P for 115,200 baud at 50 MHz."""
    assert library.uart_tx(50_000_000, 115200, 9).config[:4] == [0x36, 0x300, 0x1109, 0x1109]


def test_spi_registers():
    """15 clocks per tick and 4 ticks per bit give SCK = 1 MHz. Both shifts are to the left."""
    example = library.spi_controller()
    assert example.config == [15, 0x0500, 0x0209, 0x010B, 0x0004]
    assert library.spi_controller(byte_count=5).config[1] == 0x1D00


def test_spi_clock_never_exceeds_the_request():
    for sck_hz in (999_999, 1_000_000, 1_000_001, 7_000_000):
        clkdiv = library.spi_controller(sck_hz=sck_hz).config[0]
        assert 60_000_000 / (4 * clkdiv) <= sck_hz
    # 2 clocks per tick is the hardware limit, so 7.5 MHz is the fastest SCK
    assert library.spi_controller(sck_hz=30_000_000).config[0] == regs.MIN_CLKDIV


def test_spi_message_length():
    for count in range(1, 6):
        assert len(library.spi_controller(byte_count=count).words) == 6 * count
    for count in (0, 6, 1.0):
        with pytest.raises(ValueError):
            library.spi_controller(byte_count=count)


def test_uart_rates_the_clock_cannot_make_are_rejected():
    assert library.uart_tx(baud=9600).config[0] == 781
    with pytest.raises(ValueError, match="too fast"):
        library.uart_tx(baud=7_500_000)
    with pytest.raises(ValueError, match="off by"):
        library.uart_tx(baud=3_000_000)


def test_register_addresses():
    assert [regs.memory_address(sm) for sm in range(4)] == [0, 64, 128, 192]
    assert regs.sm_register(0, regs.CLKDIV) == 0x0110
    assert regs.sm_register(3, regs.RXF) == 0x0149
    for sm in (-1, 4, None):
        with pytest.raises(ValueError):
            regs.sm_register(sm, 0)


@pytest.mark.parametrize("build", [
    lambda: regs.clkdiv_word(1),
    lambda: regs.clkdiv_word(0x10000),
    lambda: regs.wrap_word(0, 32),
    lambda: regs.sideset_word(0, 5, 1),
    lambda: regs.sideset_word(24, 1, 0),
    lambda: regs.out_word(0, 9, 1),
    lambda: regs.in_word(0, 2),
])
def test_bad_register_fields_rejected(build):
    with pytest.raises(ValueError):
        build()


def test_every_example_word_is_supported():
    for _, build in library.EXAMPLES:
        assert all(pio_asm.is_supported(w) for w in build().words)
