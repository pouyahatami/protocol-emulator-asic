# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Assembler for the instruction subset in src/pio/pio_sm_decode.sv, in pioasm syntax.

Anything the state machine hardware does not support is an error that names the line. Pure
Python with no hardware imports, so the same file runs under CPython and MicroPython. See
ASSEMBLER.md for the syntax.
"""

# Jump addresses and the program counter are 5 bits
MAX_WORDS = 32

_OP_JMP, _OP_WAIT, _OP_IN, _OP_OUT, _OP_PUSH_PULL, _OP_SET = 0, 1, 2, 3, 4, 7

# RP2040 operands that this hardware lacks, listed so that the error can say so
_OTHER_JMP = ("!x", "!y", "y--", "x!=y", "pin", "!osre")
_OTHER_WAIT = ("gpio", "irq", "jmppin")
_OTHER_IN = ("x", "y", "null", "isr", "osr", "status")
_OTHER_OUT = ("x", "y", "null", "pindirs", "pc", "isr", "exec")
_OTHER_SET = ("pins", "pindirs")
_OTHER_PUSH_PULL = ("iffull", "ifempty", "noblock")


class AsmError(ValueError):
    """Raised with every error found. errors is a list of (line number, message)."""

    def __init__(self, errors):
        self.errors = errors
        super().__init__("\n".join(["line %d: %s" % e for e in errors]))


class _Problem(Exception):
    """One error on the line being processed."""


class Program:
    """The words of one program and the register settings that its source fixes."""

    def __init__(self, name):
        self.name = name
        self.words = []
        self.wrap_bottom = 0
        self.wrap_top = 0
        self.sideset_count = 0
        self.sideset_opt = 0
        self.labels = {}


def is_supported(word):
    """Returns True if pio_sm_decode accepts the word. Mirrors its legal_* terms."""
    op = (word >> 13) & 7
    args = word & 0xFF
    kind = args >> 5
    low = args & 0x1F
    if op == _OP_JMP:
        return kind in (0, 2)
    if op == _OP_WAIT:
        return (kind & 3) == 1
    if op in (_OP_IN, _OP_OUT):
        return kind == 0 and 1 <= low <= 8
    if op == _OP_PUSH_PULL:
        return args in (0x20, 0xA0)
    if op == _OP_SET:
        return kind in (1, 2)
    return False


def _clean_lines(source):
    """Returns (line number, text) without comments, blank lines and '% language {' blocks."""
    out = []
    in_comment = False
    in_block = False
    number = 0
    for text in source.split("\n"):
        number += 1
        if in_block:
            in_block = not text.strip().startswith("%}")
            continue
        kept = ""
        while text:
            if in_comment:
                end = text.find("*/")
                if end < 0:
                    break
                text = text[end + 2:]
                in_comment = False
                continue
            starts = [i for i in (text.find(";"), text.find("//"), text.find("/*")) if i >= 0]
            if not starts:
                kept += text
                break
            first = min(starts)
            kept += text[:first] + " "
            if text[first:first + 2] != "/*":
                break
            text = text[first + 2:]
            in_comment = True
        kept = kept.strip()
        if kept.startswith("%"):
            in_block = True
        elif kept:
            out.append((number, kept))
    return out


def _is_name(text):
    if not text or text[0] in "0123456789":
        return False
    for char in text:
        if not (char == "_" or "a" <= char <= "z" or "A" <= char <= "Z" or "0" <= char <= "9"):
            return False
    return True


def _value(text, symbols, what, low, high):
    """Returns the integer that text stands for, checked against low..high."""
    if text in symbols:
        value = symbols[text]
    else:
        try:
            value = int(text, 0)
        except ValueError:
            raise _Problem("%s '%s' is not a number or a defined name" % (what, text))
    if value < low or value > high:
        raise _Problem("%s must be %d to %d, got %d" % (what, low, high, value))
    return value


def _reject(instruction, operand, known, supported):
    if operand in known:
        raise _Problem("the hardware does not support '%s %s'; supported: %s"
                       % (instruction, operand, supported))
    raise _Problem("unknown operand '%s' for '%s'; supported: %s"
                   % (operand, instruction, supported))


def _expect_count(tokens, count, form):
    if len(tokens) != count:
        raise _Problem("expected '%s'" % form)


def _encode_jmp(args, symbols, length):
    if not args:
        raise _Problem("expected 'jmp target' or 'jmp x-- target'")
    condition = "".join(args[:-1]).lower()
    if condition not in ("", "x--"):
        _reject("jmp", condition, _OTHER_JMP, "jmp target, jmp x-- target")
    if args[-1].lower() == "x--" or args[-1].lower() in _OTHER_JMP and args[-1] not in symbols:
        raise _Problem("'jmp %s' has no target" % args[-1])
    target = _value(args[-1], symbols, "jump target", 0, MAX_WORDS - 1)
    if target >= length:
        raise _Problem("jump target %d is outside the program, which has %d words"
                       % (target, length))
    return (0x40 if condition else 0x00) | target


def _encode_wait(args, symbols):
    if len(args) >= 2 and args[1].lower() != "pin":
        _reject("wait", args[1].lower(), _OTHER_WAIT, "wait 0|1 pin index")
    _expect_count(args, 3, "wait 0|1 pin index")
    polarity = _value(args[0], symbols, "wait polarity", 0, 1)
    return (polarity << 7) | 0x20 | _value(args[2], symbols, "wait pin index", 0, 31)


def _encode_shift(name, args, symbols, others):
    if args and args[0].lower() != "pins":
        _reject(name, args[0].lower(), others, "%s pins, count" % name)
    _expect_count(args, 2, "%s pins, count" % name)
    # The shift registers are 8 bits, so 32-bit RP2040 counts have no equivalent
    return _value(args[1], symbols, "%s bit count" % name, 1, 8)


def _encode_push_pull(name, args):
    for arg in args:
        if arg.lower() != "block":
            _reject(name, arg.lower(), _OTHER_PUSH_PULL, "%s, %s block" % (name, name))
    if len(args) > 1:
        raise _Problem("expected '%s' or '%s block'" % (name, name))
    return 0xA0 if name == "pull" else 0x20


def _encode_set(args, symbols):
    if args and args[0].lower() not in ("x", "y"):
        _reject("set", args[0].lower(), _OTHER_SET, "set x, value and set y, value")
    _expect_count(args, 2, "set x|y, value")
    dest = 1 if args[0].lower() == "x" else 2
    return (dest << 5) | _value(args[1], symbols, "set value", 0, 31)


def _encode_operation(name, args, symbols, length):
    """Returns the word with its delay and side-set field 0."""
    if name == "jmp":
        return (_OP_JMP << 13) | _encode_jmp(args, symbols, length)
    if name == "wait":
        return (_OP_WAIT << 13) | _encode_wait(args, symbols)
    if name == "in":
        return (_OP_IN << 13) | _encode_shift(name, args, symbols, _OTHER_IN)
    if name == "out":
        return (_OP_OUT << 13) | _encode_shift(name, args, symbols, _OTHER_OUT)
    if name in ("push", "pull"):
        return (_OP_PUSH_PULL << 13) | _encode_push_pull(name, args)
    if name == "set":
        return (_OP_SET << 13) | _encode_set(args, symbols)
    if name == "nop":
        raise _Problem("the hardware does not support 'nop', which is encoded as 'mov y, y'; "
                       "add a delay such as [1] to the instruction before it")
    if name in ("mov", "irq"):
        raise _Problem("the hardware does not support '%s'" % name)
    raise _Problem("unknown instruction '%s'" % name)


def _split_suffix(text):
    """Returns (tokens, side value or None, delay or None) as text."""
    delay = None
    start = text.find("[")
    if start >= 0:
        end = text.find("]", start)
        if end < 0:
            raise _Problem("missing ']' after the delay")
        delay = text[start + 1:end].strip()
        text = text[:start] + " " + text[end + 1:]
    if "[" in text or "]" in text:
        raise _Problem("an instruction can have only one [delay]")
    tokens = text.replace(",", " ").split()
    side = None
    for i in range(1, len(tokens)):
        if tokens[i].lower() in ("side", "sideset", "side_set"):
            if i + 2 != len(tokens):
                raise _Problem("expected one value after '%s'" % tokens[i])
            side = tokens[i + 1]
            tokens = tokens[:i]
            break
    return tokens, side, delay


def _encode_field(program, side, delay, symbols):
    """Returns the 5-bit delay and side-set field."""
    count, opt = program.sideset_count, program.sideset_opt
    delay_bits = 5 - count - opt
    field = 0
    if side is not None:
        if count == 0:
            raise _Problem("'side' needs a .side_set directive")
        field = _value(side, symbols, "side-set value", 0, (1 << count) - 1) << delay_bits
        if opt:
            field |= 0x10
    elif count and not opt:
        raise _Problem("every instruction needs 'side', because .side_set has no 'opt'")
    if delay is not None:
        field |= _value(delay, symbols, "delay", 0, (1 << delay_bits) - 1)
    return field


def _side_set(program, args, symbols):
    if program.words:
        raise _Problem(".side_set must come before the first instruction")
    options = [a.lower() for a in args[1:]]
    if "pindirs" in options:
        raise _Problem("the hardware does not support side-set on pindirs")
    if not args or options not in ([], ["opt"]):
        raise _Problem("expected '.side_set count' or '.side_set count opt'")
    opt = len(options)
    program.sideset_count = _value(args[0], symbols, "side-set count", 1, 5 - opt)
    program.sideset_opt = opt


def _define(args, symbols):
    if args and args[0].lower() == "public":
        args = args[1:]
    if len(args) != 2 or not _is_name(args[0]):
        raise _Problem("expected '.define name value'; expressions are not supported")
    if args[0] in symbols:
        raise _Problem("'%s' is already defined" % args[0])
    symbols[args[0]] = _value(args[1], symbols, "value", -0x80000000, 0xFFFFFFFF)


def _directive(program, state, args, symbols):
    """Handles a directive inside a program. program.words holds one entry per instruction."""
    name = args[0].lower()
    args = args[1:]
    here = len(program.words)
    if name == ".side_set":
        _side_set(program, args, symbols)
    elif name == ".define":
        _define(args, symbols)
    elif name == ".wrap_target":
        if "bottom" in state:
            raise _Problem("only one .wrap_target is allowed")
        state["bottom"] = here
    elif name == ".wrap":
        if "top" in state:
            raise _Problem("only one .wrap is allowed")
        if here == 0:
            raise _Problem(".wrap must follow an instruction")
        state["top"] = here - 1
    elif name == ".origin":
        # A restarted state machine always begins at address 0 of its own memory
        if args != ["0"]:
            raise _Problem("the hardware always starts at address 0, so only '.origin 0' is "
                           "supported")
    elif name == ".pio_version":
        if [a.lower() for a in args] not in (["0"], ["rp2040"]):
            raise _Problem("only PIO version 0 (RP2040) syntax is supported")
    else:
        raise _Problem("directive '%s' is not supported" % name)


def _split_programs(lines, errors):
    """Returns (lines before the first .program, [(name, line number, lines)])."""
    common = []
    programs = []
    for number, text in lines:
        tokens = text.split()
        if tokens[0].lower() == ".program":
            if len(tokens) != 2 or not _is_name(tokens[1]):
                errors.append((number, "expected '.program name'"))
                tokens = [".program", "?"]
            programs.append((tokens[1], number, []))
        elif programs:
            programs[-1][2].append((number, text))
        else:
            common.append((number, text))
    return common, programs


def _take_label(text, program, symbols):
    """Records a leading 'name:' or 'public name:' and returns the rest of the line."""
    colon = text.find(":")
    if colon < 0:
        return text
    tokens = text[:colon].split()
    if len(tokens) == 2 and tokens[0].lower() == "public":
        tokens = tokens[1:]
    elif len(tokens) > 1:
        # A colon inside an operand, as in 'mov osr, ::isr'
        return text
    if len(tokens) != 1 or not _is_name(tokens[0]):
        raise _Problem("'%s' is not a valid label" % text[:colon])
    if tokens[0] in symbols:
        raise _Problem("'%s' is already defined" % tokens[0])
    symbols[tokens[0]] = program.labels[tokens[0]] = len(program.words)
    return text[colon + 1:].strip()


def assemble(source, name=None):
    """Assembles one program and returns a Program. Raises AsmError with every error found.

    name selects a program when the source holds more than one. The others are not checked
    """
    errors = []
    symbols = {}
    common, programs = _split_programs(_clean_lines(source), errors)
    if errors:
        raise AsmError(errors)
    found = [p for p in programs if name is None or p[0] == name]
    if not found:
        raise AsmError([(1, "no '.program %s' in the source" % (name or "name"))])
    if len(found) > 1:
        raise AsmError([(found[1][1], "the source has more than one matching program; give one "
                                      "of these names: %s" % ", ".join([p[0] for p in found]))])
    program_name, program_line, lines = found[0]
    program = Program(program_name)

    for number, text in common:
        try:
            tokens = text.replace(",", " ").split()
            if tokens[0].lower() not in (".define", ".pio_version"):
                raise _Problem("'%s' must come after .program" % tokens[0])
            _directive(program, {}, tokens, symbols)
        except _Problem as problem:
            errors.append((number, str(problem)))

    # First pass: directives and labels. Each instruction reserves one word
    state = {}
    instructions = []
    for number, text in lines:
        try:
            if text[0] != ".":
                text = _take_label(text, program, symbols)
            if not text:
                continue
            if text[0] == ".":
                _directive(program, state, text.replace(",", " ").split(), symbols)
            else:
                instructions.append((number, text))
                program.words.append(0)
        except _Problem as problem:
            errors.append((number, str(problem)))

    length = len(program.words)
    if length == 0 and not errors:
        errors.append((program_line, "program '%s' has no instructions" % program_name))
    if length > MAX_WORDS:
        errors.append((instructions[MAX_WORDS][0], "the program has %d words; the hardware runs "
                                                   "at most %d" % (length, MAX_WORDS)))
    program.wrap_bottom = state.get("bottom", 0)
    program.wrap_top = state.get("top", max(length - 1, 0))
    if length and program.wrap_bottom >= length:
        errors.append((program_line, ".wrap_target must come before an instruction"))

    # Second pass: encoding, now that every label is known
    for i in range(length):
        number, text = instructions[i]
        try:
            tokens, side, delay = _split_suffix(text)
            if not tokens:
                raise _Problem("expected an instruction")
            word = _encode_operation(tokens[0].lower(), tokens[1:], symbols, length)
            word |= _encode_field(program, side, delay, symbols) << 8
            if not is_supported(word):
                raise _Problem("internal error: %#06x is not a supported word" % word)
            program.words[i] = word
        except _Problem as problem:
            errors.append((number, str(problem)))

    if errors:
        raise AsmError(sorted(errors))
    return program


def main(argv):
    if len(argv) not in (2, 3):
        print("usage: pio_asm.py file.pio [program]")
        return 2
    with open(argv[1]) as source_file:
        source = source_file.read()
    try:
        program = assemble(source, argv[2] if len(argv) == 3 else None)
    except AsmError as exc:
        for number, message in exc.errors:
            print("%s:%d: error: %s" % (argv[1], number, message))
        return 1
    print("; %s: %d words, wrap %d to %d, side-set %d%s" % (
        program.name, len(program.words), program.wrap_top, program.wrap_bottom,
        program.sideset_count, " opt" if program.sideset_opt else ""))
    for word in program.words:
        print("%04x" % word)
    return 0


if __name__ == "__main__":
    import sys

    sys.exit(main(sys.argv))
