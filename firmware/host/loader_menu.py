# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Serial menu that runs the example programs and moves bytes through the FIFOs.

Run on the board from the MicroPython REPL:

    import loader_menu
    loader_menu.main()

Nothing in this file has been run on a board.
"""

import loader_board
import loader_frames
import program_library
import asic_registers as regs

HELP = """Commands, where sm is a state machine from 0 to 3:
  run <example> <sm>     load, configure and start an example with its default settings
  stop <sm>              stop a state machine
  status <sm>            show the program counter and flags
  send <sm> <hex>        send bytes, for example: send 0 48656c6c6f
  recv <sm>              show the received bytes that are waiting
  read <address> <n>     show n instruction memory words
  test                   write and verify all 256 memory words; stops every state machine
  help                   show this list and the examples
  quit                   leave the menu"""


def pattern_word(addr):
    # The upper byte is the address and the lower byte its complement, so a word written to
    # the wrong address or with swapped bytes is visible on readback
    return (addr & 0xFF) << 8 | ~addr & 0xFF


def memory_test(loader):
    for sm in range(regs.SM_COUNT):
        loader.stop(sm)
    loader.write_verified(0, [pattern_word(a) for a in range(loader_frames.DEPTH)])


def _parse_hex(text):
    if len(text) % 2:
        raise ValueError("expected two hex digits for each byte")
    return bytes([int(text[i:i + 2], 16) for i in range(0, len(text), 2)])


def _to_hex(data):
    return " ".join(["%02x" % byte for byte in data]) or "none"


def show_help(clk_hz):
    print(HELP)
    print("Examples:")
    for name, build in program_library.EXAMPLES:
        print("  %-16s %s" % (name, build(clk_hz).description))


def execute(loader, parts, clk_hz):
    """Runs one command, given as a list of words. Returns False for an unknown command."""
    command, args = parts[0], parts[1:]
    if command == "run" and len(args) == 2:
        examples = dict(program_library.EXAMPLES)
        if args[0] not in examples:
            raise ValueError("no example named %s" % args[0])
        loader.run(int(args[1]), examples[args[0]](clk_hz))
        print("%s is running on state machine %s" % (args[0], args[1]))
    elif command == "stop" and len(args) == 1:
        loader.stop(int(args[0]))
    elif command == "status" and len(args) == 1:
        print(loader.status(int(args[0])))
    elif command == "send" and len(args) == 2:
        loader.send(int(args[0]), _parse_hex(args[1]))
    elif command == "recv" and len(args) == 1:
        print(_to_hex(loader.read_available(int(args[0]))))
    elif command == "read" and len(args) == 2:
        addr, count = int(args[0], 0), int(args[1], 0)
        for i, word in enumerate(loader.read(addr, count)):
            print("%3d: %#06x" % (addr + i, word))
    elif command == "test" and not args:
        memory_test(loader)
        print("all %d words verified" % loader_frames.DEPTH)
    else:
        return False
    return True


def run(loader, clk_hz=program_library.DEFAULT_CLK_HZ, read_line=input):
    """Reads commands until quit. read_line is a parameter so that a PC test can feed commands."""
    show_help(clk_hz)
    while True:
        parts = read_line("asic> ").split()
        if not parts:
            continue
        if parts[0] == "quit":
            return
        try:
            if parts[0] == "help" or not execute(loader, parts, clk_hz):
                show_help(clk_hz)
        except (ValueError, loader_board.LoaderError) as exc:
            print("error: %s" % exc)


def main(clk_hz=program_library.DEFAULT_CLK_HZ):
    tt = loader_board.prepare_ttboard(clk_hz)
    run(loader_board.from_ttboard(tt, clk_hz), clk_hz)
