# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Compares the assembler with Raspberry Pi's pioasm. Set PIOASM to the pioasm program to run it."""

import json
import os
import subprocess

import pytest

import pio_asm
import program_library as library
from test_pio_asm import FORMS, supported_words, word_source

PIOASM = os.environ.get("PIOASM")

pytestmark = pytest.mark.skipif(not PIOASM, reason="PIOASM is not set")


def pioasm_programs(source, tmp_path):
    """Returns {program name: words} from pioasm's JSON output."""
    path = tmp_path / "source.pio"
    path.write_text(source)
    result = subprocess.run([PIOASM, "-o", "json", str(path)], capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    programs = json.loads(result.stdout)["programs"]
    return {p["name"]: [int(i["hex"], 16) for i in p["instructions"]] for p in programs}


def test_supported_forms(tmp_path):
    source = "".join(".program p%d\n%s\npush\npush\n" % (i, line)
                     for i, (line, _) in enumerate(FORMS))
    programs = pioasm_programs(source, tmp_path)
    assert [programs["p%d" % i][0] for i in range(len(FORMS))] == [word for _, word in FORMS]


@pytest.mark.parametrize("count,opt", [(0, 0), (1, 0), (1, 1), (2, 0), (2, 1), (5, 0)])
def test_every_supported_word(count, opt, tmp_path):
    words = supported_words(count, opt)
    chunks = [words[i:i + 32] for i in range(0, len(words), 32)]
    source = "".join(word_source("p%d" % i, chunk, count, opt) for i, chunk in enumerate(chunks))
    programs = pioasm_programs(source, tmp_path)
    assert len(programs) == len(chunks)
    for i, chunk in enumerate(chunks):
        assert programs["p%d" % i] == chunk


def test_example_programs(tmp_path):
    sources = [library.UART_TX_SOURCE, library.UART_RX_SOURCE]
    sources += [library.spi_controller_source(n) for n in range(1, 6)]
    for source in sources:
        (words,) = pioasm_programs(source, tmp_path).values()
        assert pio_asm.assemble(source).words == words
