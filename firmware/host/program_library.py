# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-FileCopyrightText: 2020 Raspberry Pi (Trading) Ltd.
# SPDX-License-Identifier: Apache-2.0 AND BSD-3-Clause

"""Example programs with their register settings. See PROGRAMS.md.

uart_tx and uart_rx are Raspberry Pi's pico-examples programs under the BSD-3-Clause license in
LICENSES/BSD-3-Clause-pico-examples.txt. Pure Python with no hardware imports.
"""

import asic_registers as regs
import pio_asm

DEFAULT_CLK_HZ = 60000000

UART_TICKS_PER_BIT = 8
SPI_TICKS_PER_BIT = 4
SPI_MAX_BYTES = 5

# A receiver samples the last bit 9.5 bits after the start edge, so the two ends together must
# stay within about 5%. This limit leaves the other end more than half of that
UART_MAX_ERROR = 0.02

# uart_tx from pico-examples pio/uart_tx/uart_tx.pio, unchanged except for the comments
UART_TX_SOURCE = """
.program uart_tx
.side_set 1 opt
; OUT pin 0 and side-set pin 0 are both the TX pin
    pull       side 1 [7]  ; Stop bit, or stall with the line idle
    set x, 7   side 0 [7]  ; Start bit, and preload the bit counter
bitloop:
    out pins, 1            ; Send one bit, LSB first
    jmp x-- bitloop   [6]  ; 8 ticks per bit
"""

# uart_rx_mini from pico-examples pio/uart_rx/uart_rx.pio. The original uses autopush, which this
# hardware lacks, so an explicit push is added
UART_RX_SOURCE = """
.program uart_rx
; IN pin 0 is the RX pin
    wait 0 pin 0           ; Wait for the start bit
    set x, 7 [10]          ; Preload the bit counter, delay to the middle of bit 0
bitloop:
    in pins, 1             ; Sample one bit
    jmp x-- bitloop [6]    ; 8 ticks per bit
    push                   ; Middle of the stop bit
"""


def spi_controller_source(byte_count):
    """Returns the source of an SPI mode 0 controller that sends byte_count bytes per message.

    Written for this hardware, which has no autopull, 'jmp !osre' or 'mov', so the message length
    is fixed when the program is assembled
    """
    if not isinstance(byte_count, int) or not 1 <= byte_count <= SPI_MAX_BYTES:
        raise ValueError("an SPI message has 1 to %d bytes, got %r" % (SPI_MAX_BYTES, byte_count))
    lines = [".program spi_controller", ".side_set 2", "; Side-set bit 0 is SCK, bit 1 is CS_N"]
    for i in range(byte_count):
        # Only the first pull has CS_N high, so CS_N stays low for the whole message
        lines += [
            "    pull            side %s" % ("0b10 [1]" if i == 0 else "0b00"),
            "    set x, 7        side 0b00",
            "byte%d:" % i,
            "    out pins, 1     side 0b00 [1]",
            "    in pins, 1      side 0b01",
            "    jmp x-- byte%d   side 0b01" % i,
            "    push            side 0b00",
        ]
    return "\n".join(lines) + "\n"


class Example:
    """An assembled program with its five configuration words."""

    def __init__(self, name, description, program, config):
        self.name = name
        self.description = description
        self.words = program.words
        self.config = config


def _uart_clkdiv(clk_hz, baud):
    ticks_hz = UART_TICKS_PER_BIT * baud
    clkdiv = (clk_hz + ticks_hz // 2) // ticks_hz
    if clkdiv < regs.MIN_CLKDIV:
        raise ValueError("%d baud is too fast for a %d Hz clock" % (baud, clk_hz))
    error = clk_hz / (clkdiv * ticks_hz) - 1
    if abs(error) > UART_MAX_ERROR:
        raise ValueError("%d baud is off by %.1f%% with a %d Hz clock"
                         % (baud, 100 * error, clk_hz))
    return clkdiv


def uart_tx(clk_hz=DEFAULT_CLK_HZ, baud=115200, tx_pin=regs.UO_OUT + 4):
    program = pio_asm.assemble(UART_TX_SOURCE)
    config = regs.configuration(program, _uart_clkdiv(clk_hz, baud), sideset_base=tx_pin,
                                out_base=tx_pin, out_count=1, out_shift_right=1)
    return Example("uart_tx", "UART transmit, 8N1, %d baud" % baud, program, config)


def uart_rx(clk_hz=DEFAULT_CLK_HZ, baud=115200, rx_pin=regs.UI_IN + 3):
    program = pio_asm.assemble(UART_RX_SOURCE)
    config = regs.configuration(program, _uart_clkdiv(clk_hz, baud), in_base=rx_pin,
                                in_shift_right=1)
    return Example("uart_rx", "UART receive, 8N1, %d baud" % baud, program, config)


def spi_controller(clk_hz=DEFAULT_CLK_HZ, sck_hz=1000000, byte_count=1, sck_pin=regs.UO_OUT + 1,
                   mosi_pin=regs.UO_OUT + 3, miso_pin=regs.UI_IN + 4):
    """SPI mode 0, MSB first. CS_N is the pin after SCK. SCK never runs faster than sck_hz."""
    program = pio_asm.assemble(spi_controller_source(byte_count))
    ticks_hz = SPI_TICKS_PER_BIT * sck_hz
    clkdiv = max((clk_hz + ticks_hz - 1) // ticks_hz, regs.MIN_CLKDIV)
    config = regs.configuration(program, clkdiv, sideset_base=sck_pin, out_base=mosi_pin,
                                out_count=1, out_shift_right=0, in_base=miso_pin,
                                in_shift_right=0)
    return Example("spi_controller", "SPI controller, mode 0, %d-byte messages" % byte_count,
                   program, config)


# Name and builder of each example, for the menu
EXAMPLES = (("uart_tx", uart_tx), ("uart_rx", uart_rx), ("spi_controller", spi_controller))
