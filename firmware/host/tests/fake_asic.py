# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Word-level model of the host interface, for tests without a simulator."""

import asic_registers as regs
import loader_frames as lf


class FakeAsic:
    """Follows docs/spec/host-interface.md. A running state machine echoes TX bytes to RX."""

    def __init__(self, corrupt=None, echo=True):
        self.mem = [0] * lf.DEPTH
        self.config = [[1, 0x1F00, 0, 0x1000, 0x1000] for _ in range(4)]
        self.enable = 0
        self.restarts = []
        self.tx = [[] for _ in range(4)]
        self.rx = [[] for _ in range(4)]
        self.overflow = [False] * 4
        self.corrupt = corrupt
        self.echo = echo

    def _flags(self, fifos, test):
        return sum(1 << n for n in range(4) if test(fifos[n]))

    def _read(self, addr):
        if addr < 0x100:
            return self.mem[addr] ^ (1 if addr == self.corrupt else 0)
        if addr == regs.CTRL:
            return self.enable
        if addr == regs.FSTAT:
            return (self._flags(self.tx, lambda f: len(f) == 4)
                    | self._flags(self.tx, lambda f: not f) << 4
                    | self._flags(self.rx, lambda f: len(f) == 4) << 8
                    | self._flags(self.rx, lambda f: not f) << 12)
        sm, offset = (addr >> 4 & 15) - 1, addr & 15
        if offset < 5:
            return self.config[sm][offset]
        if offset == regs.STATUS:
            return 0x400 if self.overflow[sm] else 0
        if offset == regs.RXF:
            return 0x8000 | self.rx[sm].pop(0) if self.rx[sm] else 0
        return 0

    def _write(self, addr, word):
        if addr < 0x100:
            self.mem[addr] = word
            return
        if addr == regs.CTRL:
            self.enable = word & 15
            for sm in range(4):
                if word >> 4 & 1 << sm:
                    self.restarts.append(sm)
                    self.tx[sm], self.rx[sm], self.overflow[sm] = [], [], False
            return
        sm, offset = (addr >> 4 & 15) - 1, addr & 15
        if offset < 5 and not self.enable >> sm & 1:
            self.config[sm][offset] = word
        elif offset == regs.TXF:
            if len(self.tx[sm]) == 4:
                self.overflow[sm] = True
            else:
                self.tx[sm].append(word & 0xFF)

    def transfer(self, data):
        words = lf.bytes_to_words(data)
        reply = [0] * len(words)
        addr = words[1]
        for i in range(2, len(words)):
            if words[0] == lf.OPCODE_WRITE:
                self._write(addr, words[i])
            else:
                reply[i] = self._read(addr)
            if addr < 0x110 or addr & 15 not in (regs.TXF, regs.RXF):
                addr = addr & 0xFF00 | (addr + 1) & 0xFF
        for sm in range(4):
            if self.echo and self.enable >> sm & 1:
                while self.tx[sm] and len(self.rx[sm]) < 4:
                    self.rx[sm].append(self.tx[sm].pop(0))
        return lf.words_to_bytes(reply)
