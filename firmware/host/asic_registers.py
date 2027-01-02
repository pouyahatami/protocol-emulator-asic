# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Address map and register fields of docs/spec/host-interface.md.

Pure Python with no hardware imports. If the register map changes, only this file changes.
"""

SM_COUNT = 4
WORDS_PER_SM = 64
FIFO_DEPTH = 4

CTRL = 0x0100
FSTAT = 0x0101

# Offsets in the register block of one state machine
CLKDIV = 0
WRAP = 1
SIDESET = 2
OUT = 3
IN = 4
STATUS = 5
TXF = 8
RXF = 9

CONFIG_NAMES = ("CLKDIV", "WRAP", "SIDESET", "OUT", "IN")

STATUS_STALLED = 1 << 8
STATUS_UNSUPPORTED = 1 << 9
STATUS_TX_OVERFLOW = 1 << 10

RXF_VALID = 1 << 15

# The instruction SRAM answers one clock after its address, so at 0 or 1 clocks per tick a state
# machine would execute the previous instruction. See the open issue in control-fsm.md
MIN_CLKDIV = 2
MAX_CLKDIV = 0xFFFF

# Pin numbers of the 24-bit state machine pin bus. No accepted specification fixes this order
# yet, so every program takes its numbers from these three values
UI_IN = 0
UO_OUT = 8
UIO = 16


def check_sm(sm):
    if not isinstance(sm, int) or sm < 0 or sm >= SM_COUNT:
        raise ValueError("state machine %r is outside 0..%d" % (sm, SM_COUNT - 1))
    return sm


def memory_address(sm):
    """Returns the first instruction memory address of a state machine."""
    return WORDS_PER_SM * check_sm(sm)


def sm_register(sm, offset):
    return 0x0110 + 0x10 * check_sm(sm) + offset


def _field(name, value, low, high):
    if not isinstance(value, int) or value < low or value > high:
        raise ValueError("%s must be %d to %d, got %r" % (name, low, high, value))
    return value


def clkdiv_word(clocks_per_tick):
    return _field("clocks per tick", clocks_per_tick, MIN_CLKDIV, MAX_CLKDIV)


def wrap_word(bottom, top):
    return _field("wrap top", top, 0, 31) << 8 | _field("wrap bottom", bottom, 0, 31)


def sideset_word(base, count, opt):
    _field("side-set count", count, 0, 5 - _field("side-set opt", opt, 0, 1))
    return opt << 12 | count << 8 | _field("side-set base", base, 0, 23)


def out_word(base, count, shift_right):
    return (_field("OUT shift right", shift_right, 0, 1) << 12
            | _field("OUT count", count, 0, 8) << 8 | _field("OUT base", base, 0, 23))


def in_word(base, shift_right):
    return _field("IN shift right", shift_right, 0, 1) << 12 | _field("IN base", base, 0, 23)


def configuration(program, clkdiv, sideset_base=0, out_base=0, out_count=0, out_shift_right=1,
                  in_base=0, in_shift_right=1):
    """Returns the CLKDIV, WRAP, SIDESET, OUT and IN words for an assembled program."""
    return [
        clkdiv_word(clkdiv),
        wrap_word(program.wrap_bottom, program.wrap_top),
        sideset_word(sideset_base, program.sideset_count, program.sideset_opt),
        out_word(out_base, out_count, out_shift_right),
        in_word(in_base, in_shift_right),
    ]
