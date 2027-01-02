# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""PC tests for the frame builder, the SPI pin sequence and the clock limits."""

import pytest

import loader_board
import loader_frames as lf
import spi_mode0


def test_write_frame_bytes():
    """Opcode 0x0002, address, then data, each word most significant byte first."""
    frame = lf.write_frame(5, [0x1234, 0xABCD])
    assert frame == bytes([0x00, 0x02, 0x00, 0x05, 0x12, 0x34, 0xAB, 0xCD])


def test_read_frame_bytes():
    """Opcode 0x0003, address, then one zero dummy word per word read."""
    frame = lf.read_frame(254, 2)
    assert frame == bytes([0x00, 0x03, 0x00, 0xFE, 0x00, 0x00, 0x00, 0x00])


def test_length_one_bursts():
    assert lf.write_frame(17, [0xBEEF]) == bytes([0x00, 0x02, 0x00, 0x11, 0xBE, 0xEF])
    assert lf.read_frame(17, 1) == bytes([0x00, 0x03, 0x00, 0x11, 0x00, 0x00])


def test_register_commands_reach_the_register_page():
    assert lf.write_command(0x0118, [0x55]) == bytes([0x00, 0x02, 0x01, 0x18, 0x00, 0x55])
    assert lf.read_command(0x0101, 1) == bytes([0x00, 0x03, 0x01, 0x01, 0x00, 0x00])


def test_parse_read_reply_drops_header_slots():
    reply = bytes([0xFF, 0xFF, 0xFF, 0xFF, 0x12, 0x34, 0x56, 0x78])
    assert lf.parse_read_reply(reply, 2) == [0x1234, 0x5678]


def test_parse_read_reply_length_checked():
    with pytest.raises(lf.FrameError):
        lf.parse_read_reply(bytes(6), 2)


def test_full_memory_frame():
    assert lf.DEPTH == 256
    words = list(range(lf.DEPTH))
    frame = lf.write_frame(0, words)
    assert len(frame) == 2 * (2 + 256)
    assert lf.bytes_to_words(frame) == [lf.OPCODE_WRITE, 0] + words


@pytest.mark.parametrize(
    "addr,count",
    [(-1, 1), (lf.DEPTH, 1), (0, 0), (0, lf.DEPTH + 1), (lf.DEPTH - 1, 2), (128, 129)],
)
def test_out_of_range_bursts_rejected(addr, count):
    with pytest.raises(lf.FrameError):
        lf.write_frame(addr, [0] * max(count, 0))
    with pytest.raises(lf.FrameError):
        lf.read_frame(addr, count)


def test_wrap_only_when_allowed():
    """The RTL wraps from word 255 to word 0; the builder allows that only on request."""
    frame = lf.write_frame(lf.DEPTH - 1, [1, 2], allow_wrap=True)
    assert lf.bytes_to_words(frame) == [lf.OPCODE_WRITE, lf.DEPTH - 1, 1, 2]


@pytest.mark.parametrize("word", [-1, 0x10000, 1.0, None])
def test_bad_words_rejected(word):
    with pytest.raises(lf.FrameError):
        lf.write_frame(0, [word])


def test_odd_byte_count_rejected():
    with pytest.raises(lf.FrameError):
        lf.bytes_to_words(bytes(3))


def test_compare_reports_wrapped_addresses():
    assert lf.compare(255, [1, 2], [1, 3]) == [(0, 2, 3)]


def _edges(ops):
    """Replays the operations and returns the pin levels and MISO sample points."""
    level = {spi_mode0.SCLK: None, spi_mode0.CS_N: None, spi_mode0.MOSI: None}
    time = 0
    events = []
    for op in ops:
        if op[0] == spi_mode0.SET:
            old = level[op[1]]
            level[op[1]] = op[2]
            if op[1] == spi_mode0.SCLK and old == 0 and op[2] == 1:
                events.append(("rise", time, level[spi_mode0.MOSI], level[spi_mode0.CS_N]))
            elif op[1] == spi_mode0.CS_N and old != op[2]:
                events.append(("cs", time, op[2], None))
        elif op[0] == spi_mode0.WAIT:
            time += op[1]
        else:
            events.append(("sample", time, None, None))
    return events, level, time


def test_mode0_ops_send_msb_first_with_cs_low():
    data = bytes([0xA5, 0x3C])
    events, final, _ = _edges(spi_mode0.transfer_ops(data))
    rises = [e for e in events if e[0] == "rise"]
    assert len(rises) == 16
    sent = [e[2] for e in rises]
    expected = [(b >> i) & 1 for b in data for i in range(7, -1, -1)]
    assert sent == expected
    assert all(e[3] == 0 for e in rises), "CS_N must be low at every SCLK rising edge"
    assert final[spi_mode0.SCLK] == 0 and final[spi_mode0.CS_N] == 1


def test_mode0_ops_timing_in_half_periods():
    events, _, end = _edges(spi_mode0.transfer_ops(bytes([0x81])))
    cs = [e for e in events if e[0] == "cs"]
    rises = [e for e in events if e[0] == "rise"]
    samples = [e for e in events if e[0] == "sample"]
    assert cs[0][2] == 0 and cs[1][2] == 1
    assert rises[0][1] - cs[0][1] >= 1, "CS_N must fall a half period before SCLK rises"
    # Each MISO sample is taken at the end of the low phase, at the time of the rising edge
    assert [s[1] for s in samples] == [r[1] for r in rises]
    assert [b[1] - a[1] for a, b in zip(rises, rises[1:])] == [2] * 7
    assert cs[1][1] - rises[-1][1] >= 2, "CS_N must rise a half period after the last fall"
    assert end - cs[1][1] >= 2, "CS_N must stay high for a whole SCLK period"


def test_bits_to_bytes():
    assert spi_mode0.bits_to_bytes([1, 0, 1, 0, 0, 1, 0, 1]) == bytes([0xA5])
    with pytest.raises(ValueError):
        spi_mode0.bits_to_bytes([1, 0])


@pytest.mark.parametrize(
    "clk_hz,half_ns,half_us",
    [(60_000_000, 134, 1), (50_000_000, 160, 1), (3_000_000, 2667, 3), (1_000_000, 8000, 8)],
)
def test_sclk_rate_limit(clk_hz, half_ns, half_us):
    """ADR-003: SCLK at most clk/16, so each half period lasts at least 8 clk periods."""
    assert spi_mode0.min_half_period_ns(clk_hz) == half_ns
    assert loader_board.half_period_us(clk_hz) == half_us
    assert loader_board.half_period_us(clk_hz) * 1000 * clk_hz >= 8 * 1_000_000_000


class FakePin:
    def __init__(self, log, name, level=0):
        self.log, self.name, self.level = log, name, level

    def value(self, *args):
        if args:
            self.level = args[0]
            self.log.append((self.name, args[0]))
            return None
        return self.level


def test_pin_bus_runs_ops_and_collects_miso():
    log = []
    bus = loader_board.PinBus(
        FakePin(log, "sclk"), FakePin(log, "cs_n"), FakePin(log, "mosi"),
        FakePin(log, "miso", 1), half_us=0,
    )
    assert bus.transfer(bytes([0x00, 0x02])) == bytes([0xFF, 0xFF])
    assert log.count(("sclk", 1)) == 16
