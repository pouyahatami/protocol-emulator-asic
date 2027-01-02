# Host loader, assembler and example programs

Software for the RP2350 on the demo board. It loads programs into the ASIC over SPI, configures and
starts the state machines (SMs), and moves bytes through their FIFOs.

**Status:** tested in simulation only. Nothing here has run on a demo board. No program can run on the
chip until the SMs are connected in `src/project.v`.

- [ASSEMBLER.md](ASSEMBLER.md): instruction syntax and error rules
- [PROGRAMS.md](PROGRAMS.md): UART TX, UART RX and SPI controller, with register settings and credits
- `docs/spec/host-interface.md` (pull request 10): the SPI format and register map used here

## Files

| File | Function |
|---|---|
| `loader_board.py` | Bit-banged SPI master, demo board setup and the `Loader` class |
| `loader_menu.py` | Serial console menu |
| `program_library.py` | Example programs and their register settings |
| `pio_asm.py` | Assembler |
| `asic_registers.py` | Register addresses and fields. The only file to change if the map changes |
| `loader_frames.py`, `spi_mode0.py` | SPI frames, and the pin sequence that sends them |

All six run on the board and on a PC. Only `loader_board.py` touches hardware.

## Use on the board

The board needs the Tiny Tapeout MicroPython firmware with the `ttboard` SDK.

```sh
mpremote cp asic_registers.py loader_board.py loader_frames.py loader_menu.py pio_asm.py \
  program_library.py spi_mode0.py :
```

```python
import loader_menu
loader_menu.main()          # project clock 60 MHz by default
```

Without the menu:

```python
import loader_board, program_library

tt = loader_board.prepare_ttboard(60000000)
loader = loader_board.from_ttboard(tt)
loader.run(0, program_library.uart_tx(baud=115200))
loader.send(0, b"Hello")
```

## Loader functions

| Function | Behavior |
|---|---|
| `run(sm, example)` | Stop, load, configure and start |
| `load(sm, words)` | Writes the program at address 64 × `sm` and reads it back |
| `configure(sm, config)` | Writes `CLKDIV`, `WRAP`, `SIDESET`, `OUT` and `IN` and reads them back |
| `start(sm)` | Restarts at address 0 with empty FIFOs. Other SMs keep running |
| `stop(sm)` | Disables the SM. Its pins and FIFOs keep their values |
| `send(sm, data)`, `receive(sm, count)` | Wait until every byte has moved through the FIFO |
| `exchange(sm, data, count)` | Sends and receives together. Use it for SPI |
| `read_available(sm)` | Returns waiting bytes without blocking |
| `status(sm)` | Enabled, program counter, stalled, unsupported instruction, TX overflow |

- `load` and `configure` refuse a running SM. `load` also refuses any word the hardware does not support.
- `configure` refuses a `CLKDIV` below 2. The instruction SRAM answers one clock late, so a faster SM
  would execute the previous instruction (open issue in `control-fsm.md`).
- A failure raises `LoaderError` with the first difference, or with the SM status when no byte moves.

## SPI pins and timing

| Signal | ASIC pin | GPIO on demo board v3 |
|---|---|---|
| SCLK | `ui_in[0]` | 17 |
| CS_N | `ui_in[1]` | 18 |
| MOSI | `ui_in[2]` | 19 |
| MISO | `uo_out[0]` | 33 |

- The GPIO numbers are from [`GPIOMapTTDBv3`](https://github.com/TinyTapeout/tt-micropython-firmware/blob/main/src/ttboard/pins/gpio_map_dbv3.py),
  read 2026-11-28. They do not line up with an RP2 SPI peripheral, so the SPI master is bit-banged.
- Each SCLK phase lasts at least 8 `clk` (ADR-003), rounded up to whole microseconds: 1 µs at 60 MHz.
- MISO is read just before each SCLK rising edge. In simulation at the fastest legal SCLK it was stable
  for 6 `clk` before and 3 `clk` after that edge.

## Known limits

- **Receive rate:** at 115,200 baud the 4-byte RX FIFO fills in 347 µs. Reading 4 bytes takes 6 SPI
  words, at least 192 µs at 1 µs per SCLK phase, plus interpreter time that has not been measured. The
  board may therefore lose bytes in long continuous reception. A PIO-based SPI master would fix this.
- **Pin numbers:** `ui_in` is 0 to 7, `uo_out` 8 to 15 and `uio` 16 to 23. No accepted specification fixes
  this order yet. It is set in one place, `asic_registers.py`.
- **`uio` outputs:** the SMs cannot drive `uio` yet, because their output enables are always 0.
- **DIP switches:** the switches on `ui_in[2:0]` must not pull those pins high while SPI is in use.

## Tests

| Command, from `firmware/host/` | Checks |
|---|---|
| `python -m pytest tests` | Assembler, register words, loader and menu against a model |
| `PIOASM=/path/to/pioasm python -m pytest tests` | The same, plus every supported word against pioasm |
| `micropython tests/micropython_smoke.py` | The board modules under MicroPython |
| `make -C sim memory` | Loader against the top level on this branch |
| `make -C sim -j4 system` | Assembler against the decoder, and the examples on real SMs |
| `make -C sim top TOP_SM=0 TOP_SRC=/path/to/src` | Each example on one SM of another top level, using only the chip pins |

The simulations need cocotb 2.0.1 and Icarus Verilog 12. CI runs the first command and
`memory`. The others run locally.

`system` needs RTL that is not on `main` yet. `sim/fetch_rtl.sh` copies it from two fixed commits:
`fd4024a` (`add-host-registers`, pull request 10) and `7fafd09` (`pio-sm-rx`). `sim/system_harness.sv`
connects it to the four SRAMs:

- An enabled SM owns its SRAM port. The host must stop an SM before it writes that SM's memory.
- The pin outputs of the four SMs are joined with an AND, because undriven pins stay at 1.

With `TOP_SRC`, the tests drive that top level instead of the harness. `top` needs only one connected SM;
`uart`, `spi` and `control` need all four. `top` fails on pull request 10, where no SM is connected.

The harness is for tests only and does not define how the chip will connect the SMs. When both branches
have merged, delete the script and point `sim/Makefile` at `src/`.
