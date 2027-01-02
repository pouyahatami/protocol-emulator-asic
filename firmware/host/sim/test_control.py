# SPDX-FileCopyrightText: 2026 Pouya Hatami
# SPDX-License-Identifier: Apache-2.0

"""Checks configuration, start, stop and error reporting through the Loader."""

import cocotb

import asic_registers as regs
import program_library as library
from asic_bench import call, start


@cocotb.test()
async def test_every_state_machine_loads_and_configures(dut):
    """Each state machine keeps its own program and configuration after all four are written."""
    _, loader = await start(dut)
    examples = [library.uart_tx(), library.uart_rx(), library.spi_controller(byte_count=5),
                library.uart_tx(baud=9600)]
    for sm, example in enumerate(examples):
        await call(loader.load, sm, example.words)
        await call(loader.configure, sm, example.config)
    for sm, example in enumerate(examples):
        words = await call(loader.read, 64 * sm, len(example.words))
        assert words == example.words
        config = await call(loader.read_registers, regs.sm_register(sm, 0), 5)
        assert config == example.config
        assert not (await call(loader.status, sm))["enabled"]


@cocotb.test()
async def test_start_stop_and_restart(dut):
    """Stop freezes one state machine only. Start restarts it at address 0 with empty FIFOs."""
    bench, loader = await start(dut)
    await call(loader.run, 0, library.uart_tx(baud=9600))
    await call(loader.run, 1, library.uart_tx(baud=9600, tx_pin=regs.UO_OUT + 5))
    await call(loader.send, 0, b"\x00\x00\x00")
    await bench.clocks(9000)
    assert bench.uo_out(4) == 0, "state machine 0 must be sending its start bit"
    await call(loader.stop, 0)
    stopped = await call(loader.status, 0)
    await bench.clocks(9000)
    assert await call(loader.status, 0) == stopped and not stopped["enabled"]
    assert bench.uo_out(4) == 0, "a stopped state machine holds its pins"
    assert (await call(loader.status, 1))["enabled"]

    await call(loader.start, 0)
    status = await call(loader.status, 0)
    assert status["enabled"] and status["pc"] == 0
    assert (await call(loader.read_registers, regs.FSTAT))[0] >> 4 & 1, "TX FIFO must be empty"
    assert bench.uo_out(4) == 1


@cocotb.test()
async def test_configuration_is_locked_while_running(dut):
    """The hardware ignores the write, and the loader refuses to try."""
    _, loader = await start(dut)
    example = library.uart_tx()
    await call(loader.run, 0, example)
    await call(loader.write_registers, regs.sm_register(0, regs.CLKDIV), [1234])
    assert (await call(loader.read_registers, regs.sm_register(0, 0), 5)) == example.config
    try:
        await call(loader.configure, 0, example.config)
    except Exception as exc:  # The bridge passes on the loader's own exception
        assert "state machine 0 is running" in str(exc)
    else:
        assert False, "configure must refuse a running state machine"


@cocotb.test()
async def test_unsupported_instruction_is_reported(dut):
    """mov y, y written past the loader's check sets the hardware flag, which status shows."""
    _, loader = await start(dut)
    await call(loader.write, 0, [0xA042])
    await call(loader.configure, 0, library.uart_tx().config)
    await call(loader.start, 0)
    status = await call(loader.status, 0)
    assert status["unsupported"] and not status["stalled"] and status["pc"] == 0
