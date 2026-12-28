# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""SPI frame builder and reply parser for the host interface in src/bootloader.sv.

Pure Python with no hardware imports, so the same file runs under CPython and MicroPython.
See README.md for the format.
"""

# Command words, from the OPCODE_WRITE and OPCODE_READ localparams in src/bootloader.sv
OPCODE_WRITE = 0x0002
OPCODE_READ = 0x0003

# Instruction memory words, at addresses 0 to 255. Registers start at 0x0100
DEPTH = 256

WORD_MASK = 0xFFFF

# A read reply carries the opcode and address word slots before the first data word
READ_HEADER_WORDS = 2


class FrameError(ValueError):
    """Raised for an image or reply that the loader cannot represent."""


def check_word(word):
    if not isinstance(word, int) or word < 0 or word > WORD_MASK:
        raise FrameError("word %r is not an unsigned 16-bit integer" % (word,))
    return word


def check_range(addr, count, allow_wrap=False):
    """Checks that count words starting at addr fit in the instruction memory.

    The RTL wraps the address from 255 to 0 inside a burst. A program image never needs that,
    so a burst past the last word is rejected unless allow_wrap is set
    """
    if not isinstance(addr, int) or addr < 0 or addr >= DEPTH:
        raise FrameError("address %r is outside 0..%d" % (addr, DEPTH - 1))
    if not isinstance(count, int) or count < 1:
        raise FrameError("a burst needs at least one word, got %r" % (count,))
    if count > DEPTH:
        raise FrameError("%d words do not fit in the %d-word memory" % (count, DEPTH))
    if not allow_wrap and addr + count > DEPTH:
        raise FrameError(
            "%d words at address %d run past word %d" % (count, addr, DEPTH - 1)
        )


def words_to_bytes(words):
    """Serializes 16-bit words most significant byte first, the order spi_slave shifts them."""
    out = bytearray(2 * len(words))
    for i, word in enumerate(words):
        check_word(word)
        out[2 * i] = (word >> 8) & 0xFF
        out[2 * i + 1] = word & 0xFF
    return bytes(out)


def bytes_to_words(data):
    if len(data) % 2:
        raise FrameError("%d bytes is not a whole number of 16-bit words" % len(data))
    return [(data[i] << 8) | data[i + 1] for i in range(0, len(data), 2)]


def write_command(addr, words):
    """Returns the bytes that write words from any address, memory or register."""
    return words_to_bytes([OPCODE_WRITE, addr] + list(words))


def read_command(addr, count):
    """Returns the bytes that read count words from any address, memory or register.

    SPI is full duplex, so the slave returns each word while the host sends one dummy word. The
    dummy value is not read by the bootloader
    """
    return words_to_bytes([OPCODE_READ, addr] + [0x0000] * count)


def write_frame(addr, words, allow_wrap=False):
    """Returns the bytes of one instruction memory write, checked against the memory size."""
    words = list(words)
    check_range(addr, len(words), allow_wrap)
    return write_command(addr, words)


def read_frame(addr, count, allow_wrap=False):
    """Returns the bytes of one instruction memory read, checked against the memory size."""
    check_range(addr, count, allow_wrap)
    return read_command(addr, count)


def parse_read_reply(reply, count):
    """Extracts the data words from the bytes received on MISO during a read of count words.

    The first two word slots, received while the opcode and address are sent, carry no data
    and are discarded
    """
    expected = 2 * (READ_HEADER_WORDS + count)
    if len(reply) != expected:
        raise FrameError("read reply has %d bytes, expected %d" % (len(reply), expected))
    return bytes_to_words(reply)[READ_HEADER_WORDS:]


def compare(addr, expected, actual):
    """Returns a list of (address, expected, actual) for every word that differs."""
    if len(expected) != len(actual):
        raise FrameError("compared %d words with %d words" % (len(expected), len(actual)))
    return [
        ((addr + i) % DEPTH, e, a)
        for i, (e, a) in enumerate(zip(expected, actual))
        if e != a
    ]
