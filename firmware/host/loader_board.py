# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""MicroPython driver that loads, configures and runs programs on the ASIC over SPI.

The SPI master is bit-banged on GPIO, because on the Tiny Tapeout demo board v3 the loader pins
do not line up with an RP2 hardware SPI peripheral (see README.md). Nothing in this file has been
run on a board.

The hardware modules (machine, ttboard) are imported only inside the functions that need them,
so the Loader class can be imported and tested on a PC with a fake transfer function.
"""

import time

import asic_registers as regs
import loader_frames
import pio_asm
import spi_mode0

try:
    _sleep_us = time.sleep_us
except AttributeError:
    # CPython, for tests on a PC
    def _sleep_us(us):
        time.sleep(us / 1000000)

# Pin map from ADR-004, as Tiny Tapeout port bit names
LOADER_PINS = {"sclk": "ui_in0", "cs_n": "ui_in1", "mosi": "ui_in2", "miso": "uo_out0"}

# Top module name from info.yaml, used to select the design on the shuttle
PROJECT_NAME = "tt_um_pouyahatami_protocol_emulator"


class LoaderError(Exception):
    """Raised when the ASIC does not hold what was written, or stops making progress."""


def _writer(pin):
    # machine.Pin is written with pin.value(level). A ttboard StandardPin is callable: pin(level)
    value = getattr(pin, "value", None)
    return value if callable(value) else pin


def half_period_us(clk_hz, min_half_us=1):
    """Returns the SCLK half period, in whole microseconds, for a project clock of clk_hz.

    time.sleep_us has a resolution of one microsecond, so the result is rounded up and is at
    least min_half_us
    """
    half_ns = spi_mode0.min_half_period_ns(clk_hz)
    return max(min_half_us, (half_ns + 999) // 1000)


class PinBus:
    """Executes spi_mode0 operations on four pin objects and returns the bytes read on MISO.

    sclk, cs_n and mosi must already be outputs and miso an input. Each SCLK phase lasts
    time.sleep_us(half_us) plus the interpreter time of the pin calls, so it is never shorter
    than half_us as long as sleep_us does not return early. TODO(measure): confirm the SCLK
    period and duty cycle on a board with a logic analyzer
    """

    def __init__(self, sclk, cs_n, mosi, miso, half_us):
        self.half_us = half_us
        self._set = {
            spi_mode0.SCLK: _writer(sclk),
            spi_mode0.CS_N: _writer(cs_n),
            spi_mode0.MOSI: _writer(mosi),
        }
        self._miso = _writer(miso)
        self._set[spi_mode0.SCLK](0)
        self._set[spi_mode0.CS_N](1)
        self._set[spi_mode0.MOSI](0)

    def transfer(self, data):
        bits = []
        set_pin = self._set
        half_us = self.half_us
        read_miso = self._miso
        for op in spi_mode0.transfer_ops(data):
            kind = op[0]
            if kind == spi_mode0.SET:
                set_pin[op[1]](op[2])
            elif kind == spi_mode0.WAIT:
                _sleep_us(half_us * op[1])
            else:
                bits.append(read_miso())
        return spi_mode0.bits_to_bytes(bits)


class Loader:
    """Loads, configures and runs programs through any SPI transfer function.

    transfer(data) must send data in one chip select assertion and return the bytes received.
    max_polls limits how many times in a row a FIFO is polled without any byte moving
    """

    def __init__(self, transfer, max_polls=10000):
        self.transfer = transfer
        self.max_polls = max_polls

    def write(self, addr, words):
        """Writes instruction memory words 0 to 255."""
        self.transfer(loader_frames.write_frame(addr, words))

    def read(self, addr, count):
        """Reads instruction memory words 0 to 255."""
        reply = self.transfer(loader_frames.read_frame(addr, count))
        return loader_frames.parse_read_reply(reply, count)

    def write_registers(self, addr, words):
        self.transfer(loader_frames.write_command(addr, words))

    def read_registers(self, addr, count=1):
        reply = self.transfer(loader_frames.read_command(addr, count))
        return loader_frames.parse_read_reply(reply, count)

    def write_verified(self, addr, words):
        """Writes instruction memory, reads it back and compares."""
        self.write(addr, words)
        errors = loader_frames.compare(addr, words, self.read(addr, len(words)))
        if errors:
            raise LoaderError(
                "%d of %d words differ; first at address %d: wrote %#06x, read %#06x"
                % ((len(errors), len(words)) + errors[0])
            )

    def _enabled(self):
        return self.read_registers(regs.CTRL)[0] & 0x000F

    def _require_stopped(self, sm):
        regs.check_sm(sm)
        if self._enabled() & (1 << sm):
            raise LoaderError("state machine %d is running; stop it first" % sm)

    def load(self, sm, words):
        """Writes a program to the start of a stopped state machine's memory and verifies it."""
        if len(words) > pio_asm.MAX_WORDS:
            raise ValueError("a program has at most %d words" % pio_asm.MAX_WORDS)
        for i, word in enumerate(words):
            if not pio_asm.is_supported(word):
                raise ValueError("word %d, %#06x, is not a supported instruction" % (i, word))
        self._require_stopped(sm)
        self.write_verified(regs.memory_address(sm), words)

    def configure(self, sm, config):
        """Writes CLKDIV, WRAP, SIDESET, OUT and IN of a stopped state machine and verifies them."""
        if len(config) != len(regs.CONFIG_NAMES):
            raise ValueError("expected %d configuration words" % len(regs.CONFIG_NAMES))
        regs.clkdiv_word(config[regs.CLKDIV])
        self._require_stopped(sm)
        self.write_registers(regs.sm_register(sm, regs.CLKDIV), config)
        actual = self.read_registers(regs.sm_register(sm, regs.CLKDIV), len(config))
        for name, wrote, read in zip(regs.CONFIG_NAMES, config, actual):
            if wrote != read:
                raise LoaderError("%s of state machine %d: wrote %#06x, read %#06x"
                                  % (name, sm, wrote, read))

    def start(self, sm):
        """Restarts a state machine at address 0 with empty FIFOs and enables it."""
        bit = 1 << regs.check_sm(sm)
        self.write_registers(regs.CTRL, [self._enabled() | bit | bit << 4])

    def stop(self, sm):
        """Disables a state machine. Its pins, registers and FIFOs keep their values."""
        bit = 1 << regs.check_sm(sm)
        self.write_registers(regs.CTRL, [self._enabled() & ~bit])

    def run(self, sm, example):
        """Stops a state machine, then loads, configures and starts an example on it."""
        self.stop(sm)
        self.load(sm, example.words)
        self.configure(sm, example.config)
        self.start(sm)

    def status(self, sm):
        word = self.read_registers(regs.sm_register(sm, regs.STATUS))[0]
        return {
            "enabled": bool(self._enabled() & (1 << sm)),
            "pc": word & 0x1F,
            "stalled": bool(word & regs.STATUS_STALLED),
            "unsupported": bool(word & regs.STATUS_UNSUPPORTED),
            "tx_overflow": bool(word & regs.STATUS_TX_OVERFLOW),
        }

    def _tx_room(self, sm):
        """Returns how many bytes certainly fit. FSTAT gives only empty and full."""
        flags = self.read_registers(regs.FSTAT)[0] >> sm
        if flags & 0x10:
            return regs.FIFO_DEPTH
        return 0 if flags & 0x01 else 1

    def read_available(self, sm, limit=regs.FIFO_DEPTH):
        """Returns the received bytes that are waiting, at most limit, without blocking."""
        words = self.read_registers(regs.sm_register(sm, regs.RXF), min(limit, regs.FIFO_DEPTH))
        return bytes([w & 0xFF for w in words if w & regs.RXF_VALID])

    def exchange(self, sm, data, count):
        """Sends data and returns count received bytes, moving both FIFOs in turn.

        Both directions are served together because a full RX FIFO stalls the state machine,
        which then stops taking bytes to send
        """
        data = bytes(data)
        sent = 0
        received = b""
        idle_polls = 0
        while sent < len(data) or len(received) < count:
            before = sent + len(received)
            if sent < len(data):
                chunk = data[sent:sent + self._tx_room(sm)]
                if chunk:
                    self.write_registers(regs.sm_register(sm, regs.TXF), list(chunk))
                    sent += len(chunk)
            if len(received) < count:
                received += self.read_available(sm, count - len(received))
            idle_polls = idle_polls + 1 if sent + len(received) == before else 0
            if idle_polls > self.max_polls:
                raise LoaderError(
                    "state machine %d stopped after %d of %d bytes sent and %d of %d received: %r"
                    % (sm, sent, len(data), len(received), count, self.status(sm))
                )
        return received

    def send(self, sm, data):
        """Writes data to the TX FIFO. Returns when the last byte is in the FIFO, not when sent."""
        self.exchange(sm, data, 0)

    def receive(self, sm, count):
        """Waits for count bytes from the RX FIFO."""
        return self.exchange(sm, b"", count)


def from_gpio(sclk_gpio, cs_n_gpio, mosi_gpio, miso_gpio, clk_hz, min_half_us=1):
    """Builds a Loader on raw RP2 GPIO numbers. clk_hz is the frequency of the project clock."""
    from machine import Pin

    bus = PinBus(
        Pin(sclk_gpio, Pin.OUT, value=0),
        Pin(cs_n_gpio, Pin.OUT, value=1),
        Pin(mosi_gpio, Pin.OUT, value=0),
        Pin(miso_gpio, Pin.IN),
        half_period_us(clk_hz, min_half_us),
    )
    return Loader(bus.transfer)


def from_ttboard(tt, clk_hz=None, min_half_us=1):
    """Builds a Loader on the ADR-004 pins of a ttboard DemoBoard.

    tt must be in RPMode.ASIC_RP_CONTROL, so that the RP2 drives ui_in. clk_hz defaults to the
    frequency the SDK reports for its own project clock. TODO(measure): check that the PWM
    output matches tt.auto_clocking_freq; a lower actual clk would break the ADR-003 limit
    """
    if clk_hz is None:
        if not getattr(tt, "is_auto_clocking", False):
            raise ValueError("the project clock is not running; call tt.clock_project_PWM first")
        clk_hz = int(tt.auto_clocking_freq)
    # tt.pins.pin_<name> is the raw machine.Pin behind each ttboard pin
    pins = [getattr(tt.pins, "pin_" + LOADER_PINS[k]) for k in ("sclk", "cs_n", "mosi", "miso")]
    bus = PinBus(pins[0], pins[1], pins[2], pins[3], half_period_us(clk_hz, min_half_us))
    return Loader(bus.transfer)


def prepare_ttboard(clk_hz, project=PROJECT_NAME):
    """Selects the design, starts its clock and resets it. Returns the DemoBoard object.

    Reset stops every state machine and empties the FIFOs. rst_n is held low for at least 10 clk
    periods, more than the two the synchronous reset needs
    """
    from ttboard.demoboard import DemoBoard
    from ttboard.mode import RPMode

    tt = DemoBoard.get()
    tt.mode = RPMode.ASIC_RP_CONTROL
    # TODO(shuttle): check the attribute name once the design is on a shuttle; ttboard names
    # projects by their macro name
    getattr(tt.shuttle, project).enable()
    tt.clock_project_PWM(clk_hz)
    tt.reset_project(True)
    _sleep_us(max(1, (10 * 1000000 + clk_hz - 1) // clk_hz))
    tt.reset_project(False)
    _sleep_us(max(1, (10 * 1000000 + clk_hz - 1) // clk_hz))
    return tt
