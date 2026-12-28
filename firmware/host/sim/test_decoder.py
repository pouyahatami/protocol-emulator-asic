# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Checks the assembler's rules against the state machine's instruction decoder."""

import cocotb
from cocotb.triggers import Timer

import pio_asm


@cocotb.test()
async def test_every_word_is_judged_the_same(dut):
    """For all 65,536 words, pio_asm.is_supported equals the decoder's legality output."""
    dut.sideset_count.value = 0
    dut.sideset_opt.value = 0
    supported = 0
    for word in range(0x10000):
        dut.instr.value = word
        await Timer(1, "ns")
        accepted = int(dut.unsup_instr.value) == 0
        assert pio_asm.is_supported(word) == accepted, f"{word:#06x}: decoder accepts: {accepted}"
        supported += accepted
    dut._log.info("%d of 65536 words are supported", supported)
    assert supported == 6720


@cocotb.test()
async def test_side_set_and_delay_reach_the_decoder(dut):
    """Every side-set value and delay written in source is what the decoder extracts."""
    for count in range(6):
        for opt in (0, 1):
            if count + opt > 5 or count == 0 and opt:
                continue
            dut.sideset_count.value = count
            dut.sideset_opt.value = opt
            header = ".program t\n"
            if count:
                header += ".side_set %d%s\n" % (count, " opt" if opt else "")
            for side in [None] * (count == 0 or opt) + list(range(1 << count)) * (count > 0):
                for delay in range(1 << (5 - count - opt)):
                    line = "push [%d]" % delay
                    if side is not None:
                        line += " side %d" % side
                    dut.instr.value = pio_asm.assemble(header + line).words[0]
                    await Timer(1, "ns")
                    decoded = [int(s.value) for s in (dut.side_en, dut.delay_val, dut.side_val)]
                    assert decoded[:2] == [side is not None, delay], (count, opt, line)
                    assert side is None or decoded[2] == side, (count, opt, line)
