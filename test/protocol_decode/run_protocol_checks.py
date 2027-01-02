# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Simulates the protocol programs on the full design and decodes the pins with sigrok.

"check" runs the regression, including planted faults that must be caught. "measure" finds the
timing error and the highest working rates. See docs/protocol_decode.md.
"""

import argparse
import concurrent.futures
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree

import protocol_cases as cases
import sigrok_decode
from waveform import PS_PER_S, Waveform, chip_selects, measure_spi, measure_uart, uart_frames

HERE = Path(__file__).resolve().parent
TEST_DIR = HERE.parent
REPO_DIR = TEST_DIR.parent

# A receiver takes the last bit 9.5 bits after the start edge, so each end may use under half of 5%
UART_PERIOD_LIMIT = 0.02

UART_WIRES = {"uart_tx": "uart_tx", "uart_rx": "uart_rx"}
SPI_WIRES = ["spi_sclk", "spi_cs_n", "spi_mosi", "spi_miso"]


class Simulator:
    """Builds the design once with test/Makefile and runs one simulation for each case."""

    def __init__(self, arguments):
        self.gates = arguments.gates
        self.jobs = arguments.jobs
        self.state_machine = arguments.state_machine
        self.host_dir = Path(arguments.host_dir).resolve()
        self.make_arguments = arguments.make_arg
        self.build = TEST_DIR / "sim_build" / ("protocol_gl" if self.gates else "protocol")

    def make(self, target, extra, environment=None):
        command = ["make", "-C", str(TEST_DIR), "FST=", f"SIM_BUILD={self.build}",
                   f"GATES={'yes' if self.gates else 'no'}", "COCOTB_TEST_MODULES=protocol_tb"]
        return subprocess.run(command + self.make_arguments + extra + [target], text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, check=False,
                              env=environment)

    def prepare(self):
        for module in ("program_library.py", "asic_registers.py"):
            if not (self.host_dir / module).is_file():
                raise RuntimeError(f"{self.host_dir / module} is missing")
        shutil.rmtree(self.build, ignore_errors=True)
        self.build.mkdir(parents=True)
        done = self.make(str(self.build / "sim.vvp"), [])
        if done.returncode != 0:
            raise RuntimeError(f"the design does not build:\n{done.stdout}")

    def run(self, case):
        """Returns the record of one case. Raises when the simulation itself did not complete."""
        if self.state_machine is not None:
            case["state_machine"] = self.state_machine
        path = self.build / f"{case['name']}.json"
        path.write_text(json.dumps(case), encoding="utf-8")
        results = path.with_suffix(".xml")
        search_path = [str(HERE), str(self.host_dir), str(TEST_DIR)]
        environment = dict(os.environ, PROTOCOL_CASE=str(path),
                           PYTHONPATH=os.pathsep.join(search_path))
        done = self.make(str(results), [f"COCOTB_RESULTS_FILE={results}",
                                        f"PLUSARGS=+protocol_vcd={path.with_suffix('.vcd')}"],
                         environment)
        path.with_suffix(".log").write_text(done.stdout, encoding="utf-8")
        record = path.with_suffix(".record.json")
        if done.returncode != 0 or not record.is_file() or not self.passed(results):
            tail = "\n".join(done.stdout.splitlines()[-25:])
            raise RuntimeError(f"simulation {case['name']} did not complete:\n{tail}")
        return json.loads(record.read_text(encoding="utf-8"))

    @staticmethod
    def passed(results):
        tests = list(xml.etree.ElementTree.parse(results).iter("testcase"))
        return len(tests) == 1 and not any(
            test.find(kind) is not None for test in tests for kind in ("failure", "error",
                                                                       "skipped"))

    def run_all(self, case_list):
        """Returns {name: record}. Cases run in parallel, each in its own process."""
        with concurrent.futures.ThreadPoolExecutor(self.jobs) as pool:
            return dict(zip([case["name"] for case in case_list], pool.map(self.run, case_list)))

    def vcd(self, case):
        return self.build / f"{case['name']}.vcd"


def hex_text(value):
    """Formats bytes, or a list of messages, for the log."""
    if isinstance(value, bytes):
        return value.hex(" ") or "none"
    if isinstance(value, list) and value and isinstance(value[0], bytes):
        return " | ".join(hex_text(message) for message in value)
    return str(value)


def evaluate(case, record, vcd_path):
    """Returns the checks of one case as (name, actual, expected). A check passes when equal."""
    wave = Waveform(vcd_path)
    messages = [bytes(message) for message in case["messages"]]
    sent = b"".join(messages)
    checks = []
    if case["protocol"] == "spi":
        wires = SPI_WIRES
        replies = [bytes(reply) for reply in case["replies"]]
        mosi, miso, warnings = sigrok_decode.decode_spi(vcd_path)
        timing = measure_spi(wave) or {"period_min_ps": 0, "period_ps": 0}
        clocks_per_bit = (case["clocks_per_bit"]
                          or cases.ticks_per_bit("spi") * record["clkdiv"])
        checks += [
            ("sigrok MOSI messages", mosi, messages),
            ("sigrok MISO messages", miso, replies),
            ("sigrok warnings", warnings, []),
            ("bytes from the RX FIFO", bytes.fromhex(record["chip_received"]),
             b"".join(replies)),
            # sigrok drops the bits of an incomplete byte without a warning
            ("SCK pulses in each message",
             [len(wave.edges("spi_sclk", "1", *frame)) for frame in chip_selects(wave)],
             [8 * len(message) for message in messages]),
            # sigrok follows SCK at any rate, so a clock that is too slow must fail here
            ("shortest and longest SCK period in clk",
             [timing[key] / record["clock_ps"] for key in ("period_min_ps", "period_ps")],
             [clocks_per_bit] * 2),
            ("SCK level at each chip select edge",
             [wave.level("spi_sclk", time) for frame in chip_selects(wave) for time in frame],
             ["0"] * 2 * len(messages)),
            ("problems seen by the memory model", record["device_problems"], []),
        ]
    else:
        wire = UART_WIRES[case["protocol"]]
        wires = [wire]
        data, warnings = sigrok_decode.decode_uart(vcd_path, wire, case["rate"])
        checks += [(f"sigrok bytes on {wire}", data, sent),
                   ("sigrok warnings", warnings, [])]
        if case["protocol"] == "uart_rx":
            checks.append(("bytes from the RX FIFO", bytes.fromhex(record["chip_received"]),
                           sent))
        else:
            timing = measure_uart(wave, wire, case["rate"])
            error = timing["period_error"] if timing else float("nan")
            checks.append((f"bit period error {100 * error:+.3f}% is within the limit",
                           abs(error) <= UART_PERIOD_LIMIT, True))
    # sigrok reads an X as a 0, so an unknown level must fail here
    checks += [("unknown levels", wave.unknown_levels(wires, wave.changes[wires[0]][0][0]), []),
               ("unsupported instruction flag", record["unsupported"], False),
               ("TX overflow flag", record["tx_overflow"], False)]
    return checks


class Report:
    """Prints numbered tests with one line for each check, and counts the failures."""

    def __init__(self):
        self.tests = 0
        self.failures = 0

    def test(self, title):
        self.tests += 1
        print(f"Test {self.tests}: {title}")

    def check(self, name, actual, expected):
        if actual == expected:
            print(f"  pass  {name}: {hex_text(actual)}")
        else:
            self.failures += 1
            print(f"  FAIL  {name}: {hex_text(actual)}, expected {hex_text(expected)}")

    def check_caught(self, checks, wanted):
        """Checks that a planted fault made the wanted check fail."""
        for name, actual, expected in checks:
            if name == wanted:
                caught = actual != expected
                result = "caught" if caught else "NOT caught"
                self.failures += not caught
                print(f"  {'pass' if caught else 'FAIL'}  {result} by {name}: "
                      f"{hex_text(actual)}, sent {hex_text(expected)}")
                return
        raise ValueError(f"no check is named {wanted}")

    def finish(self):
        if self.failures:
            print(f"FAIL: protocol_decode, {self.failures} failed checks in {self.tests} tests")
        else:
            print(f"PASS: protocol_decode, all checks passed in {self.tests} tests")
        return 1 if self.failures else 0


def corrupt_uart(wire, bit):
    """Returns a function that inverts one bit of the second frame. Bit 0 is the start bit."""
    def corrupt(wave, case):
        bit_ps = PS_PER_S / case["rate"]
        start = uart_frames(wave, wire, bit_ps)[1]
        wave.invert(wire, int(start + (bit + 0.05) * bit_ps), int(start + (bit + 0.95) * bit_ps))
    return corrupt


def corrupt_spi(wire, bit):
    """Returns a function that inverts one wire around one rising SCK edge of message 2."""
    def corrupt(wave, _case):
        clocks = wave.edges("spi_sclk", "1", *chip_selects(wave)[1])
        quarter = (clocks[1] - clocks[0]) // 4
        wave.invert(wire, clocks[bit] - quarter, clocks[bit] + quarter)
    return corrupt


def remove_clock_pulse(wave, _case):
    frame = chip_selects(wave)[1]
    rise = wave.edges("spi_sclk", "1", *frame)[10]
    wave.invert("spi_sclk", rise, wave.edges("spi_sclk", "0", rise, frame[1])[0])


def add_clock_pulse(wave, _case):
    fall, rise = chip_selects(wave)[1]
    last = wave.edges("spi_sclk", "0", fall, rise)[-1]
    wave.invert("spi_sclk", last + (rise - last) // 3, last + 2 * (rise - last) // 3)


def select_at_start(wave, _case):
    first = wave.changes["spi_cs_n"][0][0]
    wave.changes["spi_cs_n"][:1] = [(first, "0"), (first + PS_PER_S // 10**6, "1")]


def make_unknown(wave, case):
    start = uart_frames(wave, "uart_tx", PS_PER_S / case["rate"])[1]
    wire = wave.changes["uart_tx"]
    wave.changes["uart_tx"] = [(time, "x" if time == start else value) for time, value in wire]


def cut_last_frame(wave, case):
    bit_ps = PS_PER_S / case["rate"]
    wave.end = int(uart_frames(wave, "uart_tx", bit_ps)[-1] + 5 * bit_ps)
    for name, wire in wave.changes.items():
        wave.changes[name] = [change for change in wire if change[0] <= wave.end]


# Title, case to corrupt, change, and the check that must fail
WAVEFORM_FAULTS = [
    ("one data bit inverted on uart_tx", "uart_tx_115200", corrupt_uart("uart_tx", 4),
     "sigrok bytes on uart_tx"),
    ("stop bit low on uart_tx", "uart_tx_115200", corrupt_uart("uart_tx", 9), "sigrok warnings"),
    ("capture of uart_tx ends in the last byte", "uart_tx_115200", cut_last_frame,
     "sigrok bytes on uart_tx"),
    ("unknown level on uart_tx", "uart_tx_115200", make_unknown, "unknown levels"),
    ("one data bit inverted on uart_rx", "uart_rx_115200", corrupt_uart("uart_rx", 6),
     "sigrok bytes on uart_rx"),
    ("one bit inverted on spi_mosi", "spi_1mhz", corrupt_spi("spi_mosi", 12),
     "sigrok MOSI messages"),
    ("one bit inverted on spi_miso", "spi_1mhz", corrupt_spi("spi_miso", 34),
     "sigrok MISO messages"),
    ("one SCK pulse missing", "spi_1mhz", remove_clock_pulse, "sigrok MOSI messages"),
    ("one extra SCK pulse after a message", "spi_1mhz", add_clock_pulse,
     "SCK pulses in each message"),
    ("chip select low when the capture starts", "spi_1mhz", select_at_start,
     "sigrok MOSI messages"),
    ("chip select high for one bit", "spi_1mhz", corrupt_spi("spi_cs_n", 12),
     "sigrok MOSI messages"),
]


def run_check(simulator, clk_hz):
    report = Report()
    functional = cases.functional_cases(clk_hz)
    faults = cases.planted_program_faults(clk_hz)
    records = simulator.run_all([case for _, case in functional] + [case for _, case, _ in faults])
    by_name = {case["name"]: case for _, case in functional}

    # One entry per test: title, case, waveform file, and the check that must fail or None
    plan = [(title, case, simulator.vcd(case), None) for title, case in functional]
    for number, (title, name, corrupt, wanted) in enumerate(WAVEFORM_FAULTS):
        wave = Waveform(simulator.vcd(by_name[name]))
        corrupt(wave, by_name[name])
        path = simulator.build / f"corrupted_{number}.vcd"
        wave.write(path)
        plan.append((f"planted waveform fault, {title}", by_name[name], path, wanted))
    plan += [(f"planted program fault, {title}", case, simulator.vcd(case), wanted)
             for title, case, wanted in faults]

    with concurrent.futures.ThreadPoolExecutor(simulator.jobs) as pool:
        results = list(pool.map(lambda entry: evaluate(entry[1], records[entry[1]["name"]],
                                                       entry[2]), plan))
    for (title, case, _, wanted), checks in zip(plan, results):
        report.test(f"{title}, on SM {case['state_machine']}")
        if wanted is None:
            for check in checks:
                report.check(*check)
        else:
            report.check_caught(checks, wanted)
    return report.finish()


def passes(simulator, case):
    """Runs one measurement case. Returns its record, or None if a check fails."""
    record = simulator.run(case)
    checks = evaluate(case, record, simulator.vcd(case))
    return record if all(actual == expected for _, actual, expected in checks) else None


def clock_from_info():
    text = (REPO_DIR / "info.yaml").read_text(encoding="utf-8")
    return int(re.search(r"^\s*clock_hz:\s*(\d+)", text, re.MULTILINE).group(1))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["check", "measure"])
    parser.add_argument("--clk-hz", type=int, default=clock_from_info())
    parser.add_argument("--jobs", type=int, default=min(4, os.cpu_count() or 1))
    parser.add_argument("--state-machine", type=int, choices=range(4),
                        help="run every case on this state machine instead of the one it names")
    parser.add_argument("--gates", action="store_true", help="simulate the gate-level netlist")
    parser.add_argument("--host-dir", default=REPO_DIR / "firmware" / "host",
                        help="folder of program_library.py")
    parser.add_argument("--make-arg", action="append", default=[],
                        help="extra argument for test/Makefile")
    arguments = parser.parse_args()
    simulator = Simulator(arguments)
    try:
        print(f"{sigrok_decode.version()}, clk {arguments.clk_hz} Hz, "
              f"{'gate-level netlist' if arguments.gates else 'RTL'}"
              + ("" if arguments.state_machine is None
                 else f", every case on SM {arguments.state_machine}"))
        simulator.prepare()
        if arguments.mode == "check":
            return run_check(simulator, arguments.clk_hz)
        import measure_protocols
        return measure_protocols.run(simulator, arguments.clk_hz, passes)
    except RuntimeError as error:
        print(f"FAIL: protocol_decode, {error}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
