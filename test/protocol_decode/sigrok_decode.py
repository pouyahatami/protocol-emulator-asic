# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Runs the sigrok UART and SPI decoders on a VCD file. See docs/protocol_decode.md."""

import os
from pathlib import Path
import re
import subprocess

# The simulator writes 1 ps steps. One sample in 1000 gives sigrok 1 GHz, over 100 samples in the
# shortest bit that the chip sends
DOWNSAMPLE = 1000

SPI_CHANNELS = "clk=spi_sclk:mosi=spi_mosi:miso=spi_miso:cs=spi_cs_n"


def _run(arguments):
    command = [os.environ.get("SIGROK_CLI", "sigrok-cli")] + arguments
    try:
        done = subprocess.run(command, capture_output=True, text=True, check=False, timeout=300)
    except FileNotFoundError as error:
        raise RuntimeError(f"{command[0]} is not installed, see docs/protocol_decode.md") from error
    # sigrok-cli reports some errors, such as a wrong channel name, with exit status 0
    if done.returncode != 0 or done.stderr.strip():
        raise RuntimeError(f"{' '.join(command)} failed: {done.stderr.strip()}")
    return done.stdout


def version():
    """Returns the version lines of sigrok-cli and its two libraries."""
    lines = _run(["--version"]).splitlines()
    wanted = re.compile(r"^(sigrok-cli|- (libsigrok|libsigrokdecode)) \S+")
    return ", ".join(wanted.match(line).group(0).lstrip("- ") for line in lines
                     if wanted.match(line))


def prepare_vcd(vcd_path):
    """Writes the copy of a simulator VCD file that sigrok reads, and returns its path.

    libsigrok 0.5.2 returns no samples, with exit status 0, when a file has sections between the
    header and the first timestamp, as Icarus writes. It also reads every wire as 0 before the
    first timestamp, which looks like a chip select. The copy leaves out those sections and counts
    time from the first timestamp. The value changes and the times between them stay the same
    """
    text = Path(vcd_path).read_text(encoding="ascii")
    header, end_mark, body = text.partition("$enddefinitions $end")
    first_time = body.index("#")
    skipped = re.sub(r"\$comment.*?\$end|\$dumpall|\$end", "", body[:first_time], flags=re.DOTALL)
    if skipped.strip():
        raise RuntimeError(f"{vcd_path} has value changes before the first timestamp")
    path = Path(vcd_path).with_suffix(".sigrok.vcd")
    start = int(re.match(r"#(\d+)", body[first_time:]).group(1))
    changes = re.sub(r"^#(\d+)", lambda time: f"#{int(time.group(1)) - start}",
                     body[first_time:], flags=re.MULTILINE)
    path.write_text(f"{header}{end_mark}\n{changes}", encoding="ascii")
    return path


def _annotations(vcd_path, decoder, annotation_class):
    """Returns the texts of one annotation class, in time order."""
    name = decoder.split(":")[0]
    output = _run(["-I", f"vcd:downsample={DOWNSAMPLE}", "-i", str(vcd_path), "-P", decoder,
                   "-A", f"{name}={annotation_class}"])
    prefix = f"{name}-1:"
    for line in output.splitlines():
        if not line.startswith(prefix):
            raise RuntimeError(f"unexpected sigrok output: {line!r}")
    return [line[len(prefix):].strip() for line in output.splitlines()]


def decode_uart(vcd_path, wire, baud):
    """Decodes 8N1 frames, LSB first. Returns the bytes and the framing problems."""
    # The transmit and receive inputs of the decoder are identical, so one is enough
    path = prepare_vcd(vcd_path)
    decoder = f"uart:tx={wire}:baudrate={baud}"
    data = bytes(int(text, 16) for text in _annotations(path, decoder, "tx-data"))
    return data, _annotations(path, decoder, "tx-warnings") + _annotations(path, decoder,
                                                                          "tx-break")


def decode_spi(vcd_path):
    """Decodes mode 0, MSB first. Returns the MOSI and MISO messages and the warnings."""
    path = prepare_vcd(vcd_path)
    decoder = f"spi:{SPI_CHANNELS}:cpol=0:cpha=0:bitorder=msb-first"
    mosi = [bytes.fromhex(text) for text in _annotations(path, decoder, "mosi-transfer")]
    miso = [bytes.fromhex(text) for text in _annotations(path, decoder, "miso-transfer")]
    return mosi, miso, _annotations(path, decoder, "warnings")
