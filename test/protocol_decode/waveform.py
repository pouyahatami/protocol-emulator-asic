# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Reads the protocol wires of a VCD file, measures their timing and writes corrupted copies.

See docs/protocol_decode.md. Times are integers in the time unit of the file, 1 ps.
"""

import bisect
import re

PS_PER_S = 10**12


class Waveform:
    """The value changes of the single-bit wires in one VCD file."""

    def __init__(self, path):
        self.changes = {}
        self.end = 0
        names = {}
        now = 0
        with open(path, encoding="ascii") as file:
            text = file.read()
        header, _, body = text.partition("$enddefinitions $end")
        timescale = re.search(r"\$timescale\s+(\S+?)\s*([a-z]+)\s+\$end", header)
        if timescale is None or timescale.groups() != ("1", "ps"):
            raise ValueError(f"{path}: the timescale must be 1ps")
        for code, name in re.findall(r"\$var\s+\w+\s+1\s+(\S+)\s+(\S+)\s+\$end", header):
            names.setdefault(code, []).append(name)
            self.changes[name] = []
        for token in body.split():
            if token[0] == "#":
                now = int(token[1:])
            elif token[0] in "01xzXZ" and token[1:] in names:
                for name in names[token[1:]]:
                    wire = self.changes[name]
                    if not wire or wire[-1][1] != token[0].lower():
                        wire.append((now, token[0].lower()))
        self.end = now

    def level(self, name, time):
        """Returns the level at a time. A change at that time has already happened."""
        wire = self.changes[name]
        index = bisect.bisect_right(wire, time, key=lambda change: change[0]) - 1
        return wire[index][1] if index >= 0 else "x"

    def edges(self, name, level, first=0, last=None):
        """Returns the times in first..last at which the wire changes from 0 or 1 to level."""
        last = self.end if last is None else last
        wire = self.changes[name]
        return [time for (_, before), (time, after) in zip(wire, wire[1:])
                if after == level and before in "01" and first <= time <= last]

    def unknown_levels(self, names, first):
        """Returns (wire, time) for each time from first on that a wire is not 0 or 1."""
        found = []
        for name in names:
            if self.level(name, first) not in "01":
                found.append((name, first))
            found += [(name, time) for time, value in self.changes[name]
                      if time > first and value not in "01"]
        return found

    def write(self, path):
        """Writes the wires to a new VCD file."""
        codes = {name: chr(ord("!") + i) for i, name in enumerate(self.changes)}
        events = sorted((time, codes[name], value) for name, wire in self.changes.items()
                        for time, value in wire)
        with open(path, "w", encoding="ascii", newline="\n") as file:
            file.write("$timescale 1ps $end\n$scope module tb $end\n")
            for name, code in codes.items():
                file.write(f"$var wire 1 {code} {name} $end\n")
            file.write("$upscope $end\n$enddefinitions $end\n")
            last = None
            for time, code, value in events:
                if time != last:
                    file.write(f"#{time}\n")
                    last = time
                file.write(f"{value}{code}\n")
            file.write(f"#{self.end}\n")

    def invert(self, name, first, last):
        """Inverts one wire from first up to last, as a glitch or a wrong bit would."""
        flipped = {"0": "1", "1": "0"}
        times = {time for time, _ in self.changes[name] if first < time < last}
        points = [(time, value) for time, value in self.changes[name]
                  if time < first or time > last]
        points += [(time, flipped[self.level(name, time)]) for time in times | {first}]
        points.append((last, self.level(name, last)))
        merged = []
        for time, value in sorted(points):
            if not merged or merged[-1][1] != value:
                merged.append((time, value))
        self.changes[name] = merged


def uart_frames(wave, name, bit_time):
    """Returns the start edge of each 8N1 frame, given the nominal bit time."""
    starts = []
    for time in wave.edges(name, "0"):
        if not starts or time >= starts[-1] + 9.5 * bit_time:
            starts.append(time)
    return starts


def measure_uart(wave, name, baud):
    """Compares every edge in every frame with the ideal position for the nominal baud rate.

    period_error is the relative error of the average bit. worst_edge is the largest distance of an
    edge from its ideal position, in bits, counted from the start edge of its frame
    """
    bit_time = PS_PER_S / baud
    worst_edge = 0.0
    periods = []
    for start in uart_frames(wave, name, bit_time):
        edges = sorted(wave.edges(name, "0", start + 1, start + int(9.5 * bit_time))
                       + wave.edges(name, "1", start + 1, start + int(9.5 * bit_time)))
        for time in edges:
            bits = round((time - start) / bit_time)
            if bits:
                worst_edge = max(worst_edge, abs((time - start) / bit_time - bits))
        if edges and round((edges[-1] - start) / bit_time):
            periods.append((edges[-1] - start) / round((edges[-1] - start) / bit_time))
    if not periods:
        return None
    period = max(periods, key=lambda value: abs(value - bit_time))
    return {"bit_ps": period, "period_error": period / bit_time - 1, "worst_edge": worst_edge}


def chip_selects(wave):
    """Returns the (fall, rise) times of each complete chip select frame."""
    falls = wave.edges("spi_cs_n", "0")
    rises = wave.edges("spi_cs_n", "1")
    return [(fall, min(rise for rise in rises if rise > fall)) for fall in falls
            if any(rise > fall for rise in rises)]


def measure_spi(wave):
    """Measures the clock and the MOSI setup and hold times around each rising SCK edge."""
    periods, high_times, setups, holds = [], [], [], []
    mosi = [time for time, _ in wave.changes["spi_mosi"]]
    for fall, rise in chip_selects(wave):
        clocks = wave.edges("spi_sclk", "1", fall, rise)
        falling = wave.edges("spi_sclk", "0", fall, rise)
        # Between bytes the clock pauses while the program moves data, so only bits of the same
        # byte give a period
        periods += [after - before for i, (before, after) in enumerate(zip(clocks, clocks[1:]))
                    if i % 8 != 7]
        for clock in clocks:
            high_times += [min(t for t in falling if t > clock) - clock] if any(
                t > clock for t in falling) else []
            before = [time for time in mosi if time <= clock]
            after = [time for time in mosi if time > clock]
            if before:
                setups.append(clock - before[-1])
            if after:
                holds.append(after[0] - clock)
    if not periods:
        return None
    return {"period_ps": max(periods), "period_min_ps": min(periods),
            "high_ps": min(high_times, default=0), "setup_ps": min(setups, default=0),
            "hold_ps": min(holds, default=0)}
