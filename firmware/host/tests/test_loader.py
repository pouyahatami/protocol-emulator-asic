# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""PC tests for the Loader class and the menu, against a word-level model of the ASIC."""

import pytest

import loader_board
import loader_menu
import program_library as library
from fake_asic import FakeAsic


@pytest.fixture
def asic():
    return FakeAsic()


@pytest.fixture
def loader(asic):
    return loader_board.Loader(asic.transfer, max_polls=5)


@pytest.mark.parametrize("sm", range(4))
def test_run_loads_configures_and_starts(asic, loader, sm):
    example = library.uart_tx()
    loader.run(sm, example)
    assert asic.mem[64 * sm:64 * sm + 4] == example.words
    assert asic.config[sm] == example.config
    assert asic.enable == 1 << sm and asic.restarts == [sm]


def test_start_and_stop_leave_other_state_machines_alone(asic, loader):
    loader.run(0, library.uart_tx())
    loader.run(2, library.uart_rx())
    assert asic.enable == 0b0101 and asic.restarts == [0, 2]
    loader.stop(0)
    assert asic.enable == 0b0100 and asic.restarts == [0, 2]


def test_running_state_machine_is_protected(asic, loader):
    example = library.uart_tx()
    loader.run(1, example)
    with pytest.raises(loader_board.LoaderError, match="state machine 1 is running"):
        loader.load(1, example.words)
    with pytest.raises(loader_board.LoaderError, match="state machine 1 is running"):
        loader.configure(1, example.config)
    loader.load(0, example.words)


def test_bad_programs_never_reach_the_asic(asic, loader):
    with pytest.raises(ValueError, match="word 1, 0xa042, is not a supported instruction"):
        loader.load(0, [0x8020, 0xA042])
    with pytest.raises(ValueError, match="at most 32 words"):
        loader.load(0, [0x8020] * 33)
    with pytest.raises(ValueError, match="clocks per tick"):
        loader.configure(0, [1, 0x1F00, 0, 0x1000, 0x1000])
    assert asic.mem == [0] * 256


def test_readback_mismatch_reported():
    loader = loader_board.Loader(FakeAsic(corrupt=66).transfer)
    with pytest.raises(loader_board.LoaderError, match="address 66"):
        loader.load(1, library.uart_tx().words)


@pytest.mark.parametrize("count", [0, 1, 4, 5, 23])
def test_exchange_moves_every_byte_without_overflow(asic, loader, count):
    loader.start(3)
    data = bytes(range(100, 100 + count))
    assert loader.exchange(3, data, count) == data
    assert not loader.status(3)["tx_overflow"]


def test_exchange_reports_a_stuck_state_machine():
    loader = loader_board.Loader(FakeAsic(echo=False).transfer, max_polls=5)
    with pytest.raises(loader_board.LoaderError, match="4 of 6 bytes sent and 0 of 6 received"):
        loader.exchange(0, bytes(6), 6)


def test_menu(asic, loader, capsys):
    commands = iter([
        "run uart_tx 0", "send 0 4a4b", "recv 0", "recv 0", "status 0", "read 0 2", "stop 0",
        "run nothing 0", "run uart_tx 9", "send 0 4", "test", "bogus", "", "quit",
    ])
    loader_menu.run(loader, read_line=lambda _: next(commands))
    out = capsys.readouterr().out
    assert "uart_tx is running on state machine 0" in out
    assert "\n4a 4b\nnone\n" in out
    assert "  0: 0x9fa0" in out
    assert out.count("error:") == 3
    assert "all 256 words verified" in out
    assert asic.mem[200] == 0xC837 and asic.enable == 0
