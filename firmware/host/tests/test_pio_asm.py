# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""PC tests for the assembler. test_against_pioasm.py checks the same words with pioasm."""

import pytest

import pio_asm

# One line for each supported form, with its pioasm encoding
FORMS = [
    ("jmp 0", 0x0000),
    ("jmp x-- 2", 0x0042),
    ("jmp x--, 2 [31]", 0x1F42),
    ("wait 0 pin 0", 0x2020),
    ("wait 1 pin 31", 0x20BF),
    ("in pins, 1", 0x4001),
    ("in pins, 8 [3]", 0x4308),
    ("out pins, 1", 0x6001),
    ("out pins 8", 0x6008),
    ("push", 0x8020),
    ("push block", 0x8020),
    ("pull", 0x80A0),
    ("pull block [1]", 0x81A0),
    ("set x, 7 [10]", 0xEA27),
    ("set y, 0x1f", 0xE05F),
    ("SET X, 0b101", 0xE025),
]

UNSUPPORTED = [
    ("mov x, y", "does not support 'mov'"),
    ("mov osr, ::isr", "does not support 'mov'"),
    ("irq 4 rel", "does not support 'irq'"),
    ("irq wait 0", "does not support 'irq'"),
    ("nop", "does not support 'nop'"),
    ("jmp !x 0", "does not support 'jmp !x'"),
    ("jmp y-- 0", "does not support 'jmp y--'"),
    ("jmp !y 0", "does not support 'jmp !y'"),
    ("jmp x != y 0", "does not support 'jmp x!=y'"),
    ("jmp x!=y 0", "does not support 'jmp x!=y'"),
    ("jmp pin 0", "does not support 'jmp pin'"),
    ("jmp !osre 0", "does not support 'jmp !osre'"),
    ("wait 1 gpio 3", "does not support 'wait gpio'"),
    ("wait 1 irq 3", "does not support 'wait irq'"),
    ("in x, 1", "does not support 'in x'"),
    ("in null, 8", "does not support 'in null'"),
    ("in isr, 8", "does not support 'in isr'"),
    ("in pins, 32", "in bit count must be 1 to 8, got 32"),
    ("in pins, 0", "in bit count must be 1 to 8, got 0"),
    ("out x, 1", "does not support 'out x'"),
    ("out pindirs, 1", "does not support 'out pindirs'"),
    ("out null, 8", "does not support 'out null'"),
    ("out exec, 8", "does not support 'out exec'"),
    ("out pins, 9", "out bit count must be 1 to 8, got 9"),
    ("push noblock", "does not support 'push noblock'"),
    ("push iffull", "does not support 'push iffull'"),
    ("pull ifempty", "does not support 'pull ifempty'"),
    ("pull ifempty noblock", "does not support 'pull ifempty'"),
    ("set pins, 1", "does not support 'set pins'"),
    ("set pindirs, 1", "does not support 'set pindirs'"),
]

MALFORMED = [
    ("add x, 1", "unknown instruction 'add'"),
    ("jmp", "expected 'jmp target'"),
    ("jmp x--", "has no target"),
    ("jmp nowhere", "jump target 'nowhere' is not a number or a defined name"),
    ("jmp 1", "jump target 1 is outside the program, which has 1 words"),
    ("wait 2 pin 0", "wait polarity must be 0 to 1, got 2"),
    ("wait 0 pin 32", "wait pin index must be 0 to 31, got 32"),
    ("wait 0 pin", "expected 'wait 0|1 pin index'"),
    ("in pins", "expected 'in pins, count'"),
    ("out pins, 1, 2", "expected 'out pins, count'"),
    ("out bogus, 1", "unknown operand 'bogus'"),
    ("set x, 32", "set value must be 0 to 31, got 32"),
    ("set x, -1", "set value must be 0 to 31, got -1"),
    ("set x, (1+2)", "is not a number or a defined name"),
    ("push block block", "expected 'push' or 'push block'"),
    ("push [32]", "delay must be 0 to 31, got 32"),
    ("push [1", "missing ']'"),
    ("push [1] [2]", "only one [delay]"),
    ("push side 1", "'side' needs a .side_set directive"),
]


def assemble_line(line, padding=0):
    """Assembles line as the first instruction, followed by padding instructions."""
    source = ".program t\n%s\n" % line + "push\n" * padding
    return pio_asm.assemble(source)


@pytest.mark.parametrize("line,word", FORMS)
def test_supported_forms(line, word):
    assert assemble_line(line, padding=2).words[0] == word


@pytest.mark.parametrize("line,message", UNSUPPORTED + MALFORMED)
def test_rejected_with_line_number(line, message):
    with pytest.raises(pio_asm.AsmError) as info:
        assemble_line(line)
    assert [e[0] for e in info.value.errors] == [2]
    assert message in str(info.value)


def _error(source):
    with pytest.raises(pio_asm.AsmError) as info:
        pio_asm.assemble(source)
    return str(info.value)


def test_every_error_is_reported():
    text = _error(".program t\nnop\npush\nmov x, y\n")
    assert "line 2:" in text and "line 4:" in text and "line 3:" not in text


def test_program_length_limit():
    assert len(pio_asm.assemble(".program t\n" + "push\n" * 32).words) == 32
    assert "line 34: the program has 33 words" in _error(".program t\n" + "push\n" * 33)
    assert "no instructions" in _error(".program t\n")
    assert "no '.program" in _error("; nothing here\n")


def test_side_set_and_delay_share_the_field():
    """Each side-set setting, with the largest side value and the largest delay left over."""
    for count in range(1, 6):
        for opt in (0, 1):
            if count + opt > 5:
                continue
            delay_max = (1 << (5 - count - opt)) - 1
            side_max = (1 << count) - 1
            header = ".program t\n.side_set %d%s\n" % (count, " opt" if opt else "")
            word = pio_asm.assemble(
                header + "push side %d [%d]" % (side_max, delay_max)).words[0]
            assert word == 0x9F20
            assert "delay must be" in _error(header + "push side 0 [%d]" % (delay_max + 1))
            assert "side-set value must be" in _error(header + "push side %d" % (side_max + 1))
            if opt:
                assert pio_asm.assemble(header + "push").words == [0x8020]
            else:
                assert "every instruction needs 'side'" in _error(header + "push")


@pytest.mark.parametrize("line,message", [
    (".side_set 6", "side-set count must be 1 to 5"),
    (".side_set 5 opt", "side-set count must be 1 to 4"),
    (".side_set 1 pindirs", "does not support side-set on pindirs"),
    (".origin 4", "only '.origin 0' is supported"),
    (".pio_version 1", "only PIO version 0"),
    (".word 0xa042", "'.word' is not supported"),
    (".fifo tx", "'.fifo' is not supported"),
    (".wrap", ".wrap must follow an instruction"),
])
def test_rejected_directives(line, message):
    assert "line 2: " in _error(".program t\n%s\npush side 0\n" % line)
    assert message in _error(".program t\n%s\npush side 0\n" % line)


def test_wrap_labels_and_defines():
    program = pio_asm.assemble("""
    .define COUNT 7
    .program t
    .define public GAP 3
        set x, COUNT
    .wrap_target
    public loop:  jmp x-- loop [GAP]   // comment
        push    /* a comment
        over lines */
    .wrap
        jmp loop
    """)
    assert program.words == [0xE027, 0x0341, 0x8020, 0x0001]
    assert (program.wrap_bottom, program.wrap_top) == (1, 2)
    assert program.labels == {"loop": 1}


def test_default_wrap_is_the_whole_program():
    program = pio_asm.assemble(".program t\npull\npush\n")
    assert (program.wrap_bottom, program.wrap_top) == (0, 1)


def test_duplicates_rejected():
    assert "'a' is already defined" in _error(".program t\na:\npush\na:\npull\n")
    assert "only one .wrap is" in _error(".program t\npush\n.wrap\npull\n.wrap\n")
    assert "only one .wrap_target" in _error(".program t\n.wrap_target\npush\n.wrap_target\npull")
    assert ".wrap_target must come before" in _error(".program t\npush\n.wrap_target\n")


def test_selects_one_program_and_skips_sdk_blocks():
    source = (".program a\npush\n% c-sdk {\nint mov(void);\n%}\n.program b\nmov x, y\n")
    assert pio_asm.assemble(source, "a").words == [0x8020]
    assert "does not support 'mov'" in str(_raises(source, "b"))
    assert "a, b" in _error(source)


def _raises(source, name):
    with pytest.raises(pio_asm.AsmError) as info:
        pio_asm.assemble(source, name)
    return info.value


def _disassemble(word, count, opt):
    """Returns pioasm text for a supported word, written independently of the encoder."""
    op, field, args = word >> 13, word >> 8 & 31, word & 255
    delay_bits = 5 - count - opt
    text = {
        0: "jmp %s%d" % ("x-- " if args & 0x40 else "", args & 31),
        1: "wait %d pin %d" % (args >> 7, args & 31),
        2: "in pins, %d" % (args & 31),
        3: "out pins, %d" % (args & 31),
        4: "pull" if args & 0x80 else "push",
        7: "set %s, %d" % ("x" if args >> 5 == 1 else "y", args & 31),
    }[op]
    if count and (not opt or field & 16):
        text += " side %d" % (field >> delay_bits & ((1 << count) - 1))
    return text + " [%d]" % (field & ((1 << delay_bits) - 1))


def supported_words(count, opt):
    """Returns every word that the hardware accepts and that source can express.

    The number of words is a multiple of 32, so that chunks of 32 allow every jump target
    """
    words = [w for w in range(0x10000) if pio_asm.is_supported(w)]
    if opt:
        # Without the enable bit the side-set bits are ignored, and source cannot set them
        side_bits = ((1 << count) - 1) << (8 + 5 - count - 1)
        words = [w for w in words if w & 0x1000 or not w & side_bits]
    return words + words[:-len(words) % 32]


def word_source(name, words, count, opt):
    header = ".side_set %d%s\n" % (count, " opt" if opt else "") if count else ""
    body = "\n".join(_disassemble(w, count, opt) for w in words)
    return ".program %s\n%s%s\n" % (name, header, body)


@pytest.mark.parametrize("count,opt", [(0, 0), (1, 0), (1, 1), (2, 0), (2, 1), (5, 0)])
def test_every_supported_word_round_trips(count, opt):
    """Every word the hardware accepts can be written in source and assembles to itself."""
    words = supported_words(count, opt)
    assert len(words) % 32 == 0
    for start in range(0, len(words), 32):
        chunk = words[start:start + 32]
        assert pio_asm.assemble(word_source("t", chunk, count, opt)).words == chunk


def test_command_line(tmp_path, capsys):
    good = tmp_path / "good.pio"
    good.write_text(".program t\n.side_set 1\npull side 1\n")
    assert pio_asm.main(["pio_asm.py", str(good)]) == 0
    assert capsys.readouterr().out == "; t: 1 words, wrap 0 to 0, side-set 1\n90a0\n"
    bad = tmp_path / "bad.pio"
    bad.write_text(".program t\nnop\n")
    assert pio_asm.main(["pio_asm.py", str(bad)]) == 1
    assert "bad.pio:2: error: the hardware does not support 'nop'" in capsys.readouterr().out
