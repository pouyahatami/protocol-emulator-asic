# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Measures timing errors and the highest working rates, and prints them as Markdown tables."""

import concurrent.futures

import protocol_cases as cases
from protocol_cases import case_at_divider, new_case
from waveform import Waveform, measure_spi, measure_uart

STANDARD_BAUD_RATES = [9600, 115200, 230400, 460800, 921600]
DIVIDERS = [1, 2, 3]
# CLKDIV values below the 2 clk that an instruction fetch takes, tried at the rate of 2
SMALL_CLKDIV = [0, 1]
# Start times of the sender in quarters of a tick, because its clock is not the chip's
PHASE_STEPS = 4
# Long enough that the 4-byte FIFO cannot hide a host that reads too slowly
SUSTAINED_BYTES = [(index * 73 + 41) & 0xFF for index in range(96)]
SUSTAINED_DIVIDERS = [2, 3, 4, 5]
TOLERANCE_DIVIDERS = [2, 8]
TOLERANCE_PERCENT = [2, 3, 4, 5, 6, 7]
# Bytes whose last bits expose a sample point that has drifted
TOLERANCE_BYTES = [0x80, 0x7F, 0x55, 0xAA, 0x00, 0xFF, 0x40, 0xBF]
MISO_DELAYS_NS = list(range(5, 66, 5))
MISO_DELAY_DIVIDER = 2


def highest_passing(outcomes):
    """Returns the smallest divider for which it and every larger divider passed, or None."""
    best = None
    for divider in sorted(outcomes, reverse=True):
        if not outcomes[divider]:
            break
        best = divider
    return best


def longest_run(outcomes):
    """Returns the last value, counted from the first, before anything failed, or None."""
    best = None
    for value in outcomes:
        if not outcomes[value]:
            break
        best = value
    return best


def rate_text(protocol, clk_hz, divider):
    if divider is None:
        return "none"
    rate = clk_hz / (cases.ticks_per_bit(protocol) * divider) / 1e6
    unit = "MHz" if protocol == "spi" else "Mbaud"
    return f"{rate:.4g} {unit} ({cases.ticks_per_bit(protocol) * divider} clk per bit)"


def run(simulator, clk_hz, passes):
    """Runs every measurement and prints the tables. Returns the exit status."""
    baud_cases = {baud: new_case(f"baud_{baud}", "uart_tx", clk_hz, baud,
                                 messages=[[0x55]] if baud < 50000 else [cases.UART_FEW_BYTES])
                  for baud in STANDARD_BAUD_RATES}
    spi_case = new_case("sck_1mhz", "spi", clk_hz, 1000000)

    rate_cases = {("uart_tx", div, 0): case_at_divider(f"tx_div{div}", "uart_tx", clk_hz, div)
                  for div in DIVIDERS}
    rate_cases.update({("spi", div, 0): case_at_divider(f"spi_max_div{div}", "spi", clk_hz, div)
                       for div in DIVIDERS})
    for div in DIVIDERS:
        for phase in range(PHASE_STEPS):
            delay = round(phase * div * 10**12 / clk_hz / PHASE_STEPS)
            rate_cases["uart_rx", div, phase] = case_at_divider(
                f"rx_div{div}_phase{phase}", "uart_rx", clk_hz, div, sender_delay_ps=delay,
                messages=[cases.UART_FEW_BYTES])
    small_cases = {
        (protocol, value): dict(
            case_at_divider(f"{protocol}_clkdiv{value}", protocol, clk_hz, 2, **settings),
            clkdiv=value)
        for protocol, settings in (("uart_tx", {}), ("spi", {}),
                                   ("uart_rx", {"messages": [cases.UART_FEW_BYTES]}))
        for value in SMALL_CLKDIV}
    sustained_cases = {div: case_at_divider(f"rx_long_div{div}", "uart_rx", clk_hz, div,
                                            messages=[SUSTAINED_BYTES])
                       for div in SUSTAINED_DIVIDERS}
    tolerance_cases = {
        (div, sign, percent): case_at_divider(
            f"rx_div{div}_{'slow' if sign > 0 else 'fast'}{percent}", "uart_rx", clk_hz, div,
            messages=[TOLERANCE_BYTES[:4]], sender_bit_scale=1 + sign * percent / 100)
        for div in TOLERANCE_DIVIDERS for sign in (-1, 1) for percent in TOLERANCE_PERCENT}
    # Three bytes of the identification command, which needs a shorter program
    delay_cases = {
        delay: case_at_divider(
            f"miso_{delay}ns", "spi", clk_hz, MISO_DELAY_DIVIDER, output_delay_ps=delay * 1000,
            messages=[cases.READ_ID_MESSAGE[:3]], replies=[cases.READ_ID_REPLY[:3]])
        for delay in MISO_DELAYS_NS}

    def received_ok(case):
        """Judges only the chip, because sigrok has its own limit for a wrong baud rate."""
        record = simulator.run(case)
        return record["chip_received"] == bytes(case["messages"][0]).hex()

    with concurrent.futures.ThreadPoolExecutor(simulator.jobs) as pool:
        def start(function, group):
            return {key: pool.submit(function, case) for key, case in group.items()}

        def check(case):
            return passes(simulator, case)

        futures = [start(check, baud_cases), start(check, {"spi": spi_case}),
                   start(check, rate_cases), start(check, sustained_cases),
                   start(received_ok, tolerance_cases), start(check, delay_cases),
                   start(check, small_cases)]
        bauds, spi, rates, sustained, tolerance, delays, small = [
            {key: future.result() for key, future in group.items()} for group in futures]

    failures = 0
    print("\n| UART TX baud rate | Clocks per bit | Bit period error | Worst edge error in a frame "
          "| sigrok |\n|---|---|---|---|---|")
    for baud, case in baud_cases.items():
        timing = measure_uart(Waveform(simulator.vcd(case)), "uart_tx", baud)
        record = bauds[baud]
        failures += record is None
        # Counting in clk cycles removes the rounding of the simulated clock period
        clocks = timing["bit_ps"] / (2 * round(10**12 / clk_hz / 2))
        print(f"| {baud:,} | {clocks:.2f} | {100 * (clocks * baud / clk_hz - 1):+.2f}% "
              f"| {100 * timing['worst_edge']:.2f}% of a bit "
              f"| {'bytes match' if record else 'FAIL'} |")

    timing = measure_spi(Waveform(simulator.vcd(spi_case)))
    failures += spi["spi"] is None
    print("\n| SPI controller | SCK period, shortest and longest | Shortest SCK high time "
          "| MOSI setup | MOSI hold | sigrok |\n|---|---|---|---|---|---|")
    fastest = {protocol: highest_passing({
        div: all(rates[name, other, phase] for name, other, phase in rates
                 if name == protocol and other == div) for div in DIVIDERS})
        for protocol in ("uart_tx", "uart_rx", "spi")}
    rows = [("1 MHz requested", timing, spi["spi"])]
    if fastest["spi"] is not None:
        case = rate_cases["spi", fastest["spi"], 0]
        rows.append((f"{fastest['spi']} clk per tick", measure_spi(
            Waveform(simulator.vcd(case))), True))
    for title, timing, passed in rows:
        print(f"| {title} | {timing['period_min_ps'] / 1000:.1f} ns and "
              f"{timing['period_ps'] / 1000:.1f} ns | {timing['high_ps'] / 1000:.1f} ns "
              f"| {timing['setup_ps'] / 1000:.1f} ns | {timing['hold_ps'] / 1000:.1f} ns "
              f"| {'bytes match' if passed else 'FAIL'} |")

    print("\n| Protocol | Highest working rate |\n|---|---|")
    for title, protocol in (("UART TX", "uart_tx"), ("UART RX, up to 4 bytes", "uart_rx"),
                            ("SPI controller", "spi")):
        print(f"| {title} | {rate_text(protocol, clk_hz, fastest[protocol])} |")
        failures += fastest[protocol] is None
    print(f"| UART RX, 96 bytes back to back while the host reads at SCLK = clk/16 "
          f"| {rate_text('uart_rx', clk_hz, highest_passing(sustained))} |")

    print("\n| Input limit | Measured |\n|---|---|")
    for div in TOLERANCE_DIVIDERS:
        limits = [longest_run({percent: tolerance[div, sign, percent]
                               for percent in TOLERANCE_PERCENT}) for sign in (-1, 1)]
        print(f"| UART RX at {8 * div} clk per bit, sender bit length error that still works "
              f"| -{limits[0]}% to +{limits[1]}% |")
    print(f"| SPI at {4 * MISO_DELAY_DIVIDER} clk per bit, longest MISO delay after SCK falls that "
          f"still works, in {MISO_DELAYS_NS[1] - MISO_DELAYS_NS[0]} ns steps "
          f"| {longest_run(delays)} ns |")

    def outcome(name, div):
        return "pass" if all(rates[key] for key in rates if key[:2] == (name, div)) else "fail"

    print("\nDividers tried, clk per tick: " + ", ".join(
        f"{name} {div} {outcome(name, div)}"
        for name in ("uart_tx", "uart_rx", "spi") for div in DIVIDERS))
    print("CLKDIV 0 and 1 at the rate of 2 clk per tick: " + ", ".join(
        f"{protocol} CLKDIV {value} {'pass' if small[protocol, value] else 'fail'}"
        for protocol, value in small_cases))
    print("Sustained UART RX: " + ", ".join(
        f"{div} {'pass' if sustained[div] else 'fail'}" for div in SUSTAINED_DIVIDERS))
    print(f"{'FAIL' if failures else 'PASS'}: protocol measurements, {failures} failed")
    return 1 if failures else 0
