# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""The protocol cases and planted faults that run_protocol_checks.py runs. Rates are in bit/s."""

# Every bit value next to both of its neighbors, and bytes that differ when their bits are reversed
UART_BYTES = [0x55, 0x00, 0xFF, 0x01, 0x80, 0xA7, 0x3C]
# Fewer bytes for the slow rates, to limit the simulation time
UART_FEW_BYTES = [0x55, 0x00, 0xFF, 0xA7]

# Clocks per tick for the planted program faults, fast enough to keep the simulations short
FAULT_CLKDIV = 8

# The identification of a W25Q128 flash chip, and contents that differ at every address
SPI_IDENTIFICATION = [0xEF, 0x40, 0x18]
SPI_CONTENTS = [(address * 73 + 41) & 0xFF for address in range(256)]

READ_ID_MESSAGE = [0x9F, 0x00, 0x00, 0x00, 0x00]
READ_ID_REPLY = [0xFF, 0xEF, 0x40, 0x18, 0xFF]


def read_message(address):
    """Returns the message that reads the byte at a 24-bit address, and its reply."""
    message = [0x03] + list(address.to_bytes(3, "big")) + [0x00]
    return message, [0xFF] * 4 + [SPI_CONTENTS[address % len(SPI_CONTENTS)]]


def new_case(name, protocol, clk_hz, rate, **settings):
    """Returns a case with default settings. clkdiv overrides the divider that the rate gives."""
    case = {
        "name": name, "protocol": protocol, "clk_hz": clk_hz, "rate": rate,
        "clkdiv": None, "clocks_per_bit": None, "state_machine": 0,
        "messages": [UART_BYTES], "replies": [],
        "host_half_cycles": 8, "sender_bit_scale": 1.0, "sender_delay_ps": 0,
        "output_delay_ps": 7000,
        "changed_words": {}, "changed_config": {},
        "identification": SPI_IDENTIFICATION, "contents": SPI_CONTENTS,
    }
    if protocol == "spi":
        pairs = [(READ_ID_MESSAGE, READ_ID_REPLY), read_message(0xA5C312), read_message(0x0F69C5)]
        case["messages"] = [message for message, _ in pairs]
        case["replies"] = [reply for _, reply in pairs]
    unknown = set(settings) - set(case)
    if unknown:
        raise ValueError(f"unknown case settings: {unknown}")
    case.update(settings)
    # Four bytes can take this many FIFO polls, of about 900 clk cycles each
    case["max_polls"] = 20 + int(4 * 10 * clk_hz / case["rate"] / 900)
    return case


def ticks_per_bit(protocol):
    return 4 if protocol == "spi" else 8


def case_at_divider(name, protocol, clk_hz, clkdiv, **settings):
    """Returns a case at clkdiv clocks per tick, at the exact rate that this gives."""
    clocks_per_bit = ticks_per_bit(protocol) * max(clkdiv, 1)
    return new_case(name, protocol, clk_hz, round(clk_hz / clocks_per_bit), clkdiv=clkdiv,
                    clocks_per_bit=clocks_per_bit, **settings)


def functional_cases(clk_hz):
    """Returns the cases that must pass, with a title for each."""
    single = [[0x9F], [0x01], [0x80], [0x55]]
    return [
        ("UART TX, 115,200 baud",
         new_case("uart_tx_115200", "uart_tx", clk_hz, 115200, messages=[UART_FEW_BYTES])),
        ("UART TX, 2 clk per tick",
         case_at_divider("uart_tx_div2", "uart_tx", clk_hz, 2, state_machine=3)),
        ("UART RX, 115,200 baud",
         new_case("uart_rx_115200", "uart_rx", clk_hz, 115200, state_machine=1,
                  messages=[UART_FEW_BYTES])),
        ("UART RX, 2 clk per tick, 4 bytes back to back",
         case_at_divider("uart_rx_div2", "uart_rx", clk_hz, 2, state_machine=2,
                         messages=[UART_FEW_BYTES])),
        ("SPI controller, 1 MHz, 5-byte memory reads",
         new_case("spi_1mhz", "spi", clk_hz, 1000000)),
        ("SPI controller, 1 MHz, 1-byte messages",
         new_case("spi_single", "spi", clk_hz, 1000000, state_machine=1, messages=single,
                  replies=[[0xFF]] * len(single))),
        ("SPI controller, 2 clk per tick, 5-byte memory reads",
         case_at_divider("spi_div2", "spi", clk_hz, 2, state_machine=2)),
    ]


def planted_program_faults(clk_hz):
    """Returns (title, case, check that must fail). The numbers are masks that flip bits.

    Word 1 of every program loads the bit counter. Configuration word 3 is OUT and word 4 is IN,
    and their bit 12 is the shift direction
    """
    return [
        ("UART TX sends 7 data bits",
         case_at_divider("fault_tx_count", "uart_tx", clk_hz, FAULT_CLKDIV,
                         changed_words={1: 0x0001}),
         "sigrok bytes on uart_tx"),
        ("UART TX bits last 7 ticks",
         case_at_divider("fault_tx_delay", "uart_tx", clk_hz, FAULT_CLKDIV,
                         changed_words={3: 0x0300}),
         "sigrok bytes on uart_tx"),
        ("UART TX sends MSB first",
         case_at_divider("fault_tx_order", "uart_tx", clk_hz, FAULT_CLKDIV,
                         changed_config={3: 0x1000}),
         "sigrok bytes on uart_tx"),
        ("UART RX samples one bit early",
         case_at_divider("fault_rx_early", "uart_rx", clk_hz, FAULT_CLKDIV,
                         changed_words={1: 0x0800}),
         "bytes from the RX FIFO"),
        ("UART RX shifts in MSB first",
         case_at_divider("fault_rx_order", "uart_rx", clk_hz, FAULT_CLKDIV,
                         changed_config={4: 0x1000}),
         "bytes from the RX FIFO"),
        ("SPI controller sends 7 clocks in byte 1",
         case_at_divider("fault_spi_count", "spi", clk_hz, FAULT_CLKDIV,
                         changed_words={1: 0x0001}),
         "sigrok MOSI messages"),
        ("SPI controller holds SCK low for one more tick",
         case_at_divider("fault_spi_period", "spi", clk_hz, FAULT_CLKDIV,
                         changed_words={2: 0x0300}),
         "shortest and longest SCK period in clk"),
        ("SPI controller sends LSB first",
         case_at_divider("fault_spi_mosi", "spi", clk_hz, FAULT_CLKDIV,
                         changed_config={3: 0x1000}),
         "sigrok MOSI messages"),
        ("SPI controller shifts in LSB first",
         case_at_divider("fault_spi_miso", "spi", clk_hz, FAULT_CLKDIV,
                         changed_config={4: 0x1000}),
         "bytes from the RX FIFO"),
    ]
