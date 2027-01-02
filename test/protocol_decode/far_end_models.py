# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""The devices at the other end of the protocol pins: a UART sender and an SPI memory.

Both run on their own time, not on the chip's clk, as a real device does. See
docs/protocol_decode.md.
"""

import cocotb
from cocotb.triggers import FallingEdge, First, RisingEdge, Timer

# ui_in bits
UART_RX_BIT = 3
SPI_MISO_BIT = 4

READ_ID = 0x9F
READ_DATA = 0x03
ADDRESS_BYTES = 3


def drive_input(host, bit, level):
    """Sets one ui_in bit without disturbing the loader pins that the host drives."""
    host.other_ui = host.other_ui & ~(1 << bit) | level << bit
    host.drive()


async def send_uart(host, data, bit_ps):
    """Sends back-to-back 8N1 frames. Edges are rounded one by one, so the error never adds up."""
    sent_ps = 0
    bits_sent = 0
    for byte in data:
        for level in [0] + [byte >> i & 1 for i in range(8)] + [1]:
            drive_input(host, UART_RX_BIT, level)
            bits_sent += 1
            edge_ps = round(bits_sent * bit_ps)
            await Timer(edge_ps - sent_ps, unit="ps")
            sent_ps = edge_ps


class SpiMemory:
    """An SPI mode 0 memory with the read commands of common flash chips.

    0x9F returns the 3 identification bytes, and 0x03 with a 24-bit address returns data from that
    address on. MISO is high while the memory has nothing to send, as with a pull-up resistor.
    MISO changes output_delay_ps after the falling SCK edge
    """

    def __init__(self, dut, host, identification, contents, output_delay_ps):
        self.dut = dut
        self.host = host
        self.identification = identification
        self.contents = contents
        self.output_delay_ps = output_delay_ps
        self.problems = []

    def next_byte(self, received):
        """Returns the byte to send after the given bytes of the message have arrived."""
        if received and received[0] == READ_ID and len(received) <= len(self.identification):
            return self.identification[len(received) - 1]
        if received and received[0] == READ_DATA and len(received) > ADDRESS_BYTES:
            address = int.from_bytes(received[1:1 + ADDRESS_BYTES], "big")
            offset = len(received) - 1 - ADDRESS_BYTES
            return self.contents[(address + offset) % len(self.contents)]
        return 0xFF

    async def drive_miso(self, level):
        await Timer(self.output_delay_ps, unit="ps")
        drive_input(self.host, SPI_MISO_BIT, level)

    async def run(self):
        drive_input(self.host, SPI_MISO_BIT, 1)
        while True:
            await FallingEdge(self.dut.spi_cs_n)
            await self.message()
            cocotb.start_soon(self.drive_miso(1))

    async def message(self):
        dut = self.dut
        if str(dut.spi_sclk.value) != "0":
            self.problems.append("SCK is not low when CS_N falls")
        received = []
        bits = []
        reply = self.next_byte(received)
        cocotb.start_soon(self.drive_miso(reply >> 7 & 1))
        while True:
            await First(dut.spi_sclk.value_change, RisingEdge(dut.spi_cs_n))
            if str(dut.spi_cs_n.value) != "0":
                break
            if str(dut.spi_sclk.value) == "1":
                bits.append(int(dut.spi_mosi.value))
                if len(bits) == 8:
                    received.append(int("".join(map(str, bits)), 2))
                    bits = []
                    reply = self.next_byte(received)
            else:
                cocotb.start_soon(self.drive_miso(reply >> (7 - len(bits)) & 1))
        if bits:
            self.problems.append(f"message ended after {len(bits)} bits of a byte")
