# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

# Runs the board modules under MicroPython, without pytest. From firmware/host/:
#   micropython tests/micropython_smoke.py

import sys

sys.path.insert(0, ".")
sys.path.insert(0, "tests")

import loader_board
import loader_menu
import pio_asm
import program_library
from fake_asic import FakeAsic


class Pin:
    def __init__(self):
        self.level = 0

    def value(self, *args):
        if args:
            self.level = args[0]
        return self.level


asic = FakeAsic()
loader = loader_board.Loader(asic.transfer)
for sm, (name, build) in enumerate(program_library.EXAMPLES):
    example = build()
    loader.run(sm, example)
    assert asic.mem[64 * sm:64 * sm + len(example.words)] == example.words, name
    assert asic.config[sm] == example.config, name
    assert loader.exchange(sm, bytes(range(9)), 9) == bytes(range(9)), name
assert program_library.uart_tx().words == [0x9FA0, 0xF727, 0x6001, 0x0642]

try:
    pio_asm.assemble(".program t\npush\nmov x, y\nin pins, 32\n")
except pio_asm.AsmError as exc:
    assert [number for number, _ in exc.errors] == [3, 4]
    assert "does not support 'mov'" in str(exc)
else:
    raise AssertionError("mov was accepted")

commands = iter(["run uart_rx 0", "status 0", "send 0 4a", "recv 0", "test", "bogus", "quit"])
loader_menu.run(loader, read_line=lambda _: next(commands))

pins = [Pin() for _ in range(4)]
bus = loader_board.PinBus(pins[0], pins[1], pins[2], pins[3], loader_board.half_period_us(60000000))
assert bus.transfer(bytes([0, 3, 1, 1, 0, 0])) == bytes(6)
print("PASS: micropython_smoke")
