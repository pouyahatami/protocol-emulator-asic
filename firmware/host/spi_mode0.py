# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""SPI mode 0 master pin sequence for the program loader, as a stream of pin operations.

Pure Python with no hardware imports. The board driver (loader_board.py) and the cocotb test
(sim/test_loader_rtl.py) both execute the same operations, so the simulation checks the exact
order in which the board sets the pins and samples MISO.

Operations are tuples:

    (SET, pin, level)   drive SCLK, CS_N or MOSI to level 0 or 1
    (WAIT, halves)      wait for this many SCLK half periods
    (SAMPLE,)           read MISO and append the bit to the received data
"""

SET = 0
WAIT = 1
SAMPLE = 2

SCLK = "sclk"
CS_N = "cs_n"
MOSI = "mosi"

# Each SCLK low and high phase must last at least 8 clk periods (ADR-003: SCLK at most clk/16
# with about 50% duty cycle)
MIN_CLK_PER_HALF = 8


def min_half_period_ns(clk_hz):
    """Returns the shortest SCLK half period, in nanoseconds, that ADR-003 allows at clk_hz."""
    if clk_hz <= 0:
        raise ValueError("the project clock frequency must be positive")
    # Integer ceiling, so the result never rounds below the limit
    return (MIN_CLK_PER_HALF * 1000000000 + clk_hz - 1) // clk_hz


def transfer_ops(data):
    """Yields the operations that send data, MSB first, in one chip select assertion.

    This is a generator, so a whole frame is never held as a list in the microcontroller's RAM.

    Timing, in SCLK half periods (H):
    - CS_N falls H before the first SCLK rising edge.
    - For each bit, MOSI is set at the start of the low phase. MISO is sampled at the end of the
      low phase, immediately before SCLK rises, because spi_slave can reload its shift register
      3 to 4 clk periods after the 16th rising edge of a word.
    - CS_N rises H after the last SCLK falling edge, and stays high for at least 2H.
    """
    yield (SET, SCLK, 0)
    yield (SET, CS_N, 0)
    for byte in data:
        for bit in range(7, -1, -1):
            yield (SET, MOSI, (byte >> bit) & 1)
            yield (WAIT, 1)
            yield (SAMPLE,)
            yield (SET, SCLK, 1)
            yield (WAIT, 1)
            yield (SET, SCLK, 0)
    yield (SET, MOSI, 0)
    yield (WAIT, 1)
    yield (SET, CS_N, 1)
    yield (WAIT, 2)


def bits_to_bytes(bits):
    """Packs MISO samples, MSB first, into bytes. Extra bits past a whole byte are an error."""
    if len(bits) % 8:
        raise ValueError("%d bits is not a whole number of bytes" % len(bits))
    out = bytearray(len(bits) // 8)
    for i, bit in enumerate(bits):
        out[i // 8] = (out[i // 8] << 1) | (bit & 1)
    return bytes(out)
