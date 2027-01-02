# Example programs

The sources and settings are in `program_library.py`. Register values below are for a 60 MHz `clk` and the
default pins. All three programs start at address 0 of their SM.

| Program | Words | `CLKDIV` | `WRAP` | `SIDESET` | `OUT` | `IN` |
|---|---|---|---|---|---|---|
| UART TX, 115,200 baud | 4 | `0x0041` | `0x0300` | `0x110C` | `0x110C` | `0x1000` |
| UART RX, 115,200 baud | 5 | `0x0041` | `0x0400` | `0x0000` | `0x1000` | `0x1003` |
| SPI controller, 1 MHz, 1 byte | 6 | `0x000F` | `0x0500` | `0x0209` | `0x010B` | `0x0004` |

| Program | Default pins |
|---|---|
| UART TX | TX `uo_out[4]` |
| UART RX | RX `ui_in[3]` |
| SPI controller | SCK `uo_out[1]`, CS_N `uo_out[2]`, MOSI `uo_out[3]`, MISO `ui_in[4]` |

## UART TX and UART RX

8 data bits, LSB first, no parity, 1 stop bit, 8 ticks per bit. `CLKDIV` = 65 gives 115,385 baud, 0.16% fast.
The library rejects a baud rate that the divider misses by more than 2%.

UART RX does not check the stop bit, because the hardware has no `jmp pin`. A line held low is received as
`0x00` bytes.

## SPI controller

- Mode 0, MSB first, 4 ticks per bit. The fastest SCK is `clk`/8, 7.5 MHz.
- CS_N goes low for a message of 1 to 5 bytes. The length is fixed when the program is assembled, because the
  hardware cannot test for the end of the data. Each byte takes 6 of the 32 words.
- Every byte sent returns one received byte. If the host does not read them, the SM stalls when the RX FIFO is
  full, with SCK low, and loses nothing.
- SCK, CS_N and MOSI are high from reset until the program starts.

## Credits

- **UART TX** is `uart_tx` from Raspberry Pi's
  [pico-examples](https://github.com/raspberrypi/pico-examples/blob/master/pio/uart_tx/uart_tx.pio), with the
  instructions unchanged.
- **UART RX** is `uart_rx_mini` from
  [pico-examples](https://github.com/raspberrypi/pico-examples/blob/master/pio/uart_rx/uart_rx.pio). The
  original relies on autopush, so a `push` was added.
- **SPI controller** was written for this hardware. It follows the bit timing of `spi_cpha0_cs` from
  [pico-examples](https://github.com/raspberrypi/pico-examples/blob/master/pio/spi/spi.pio), which uses `mov`,
  `jmp !osre` and `pull ifempty` and cannot run here.

pico-examples is Copyright 2020 Raspberry Pi (Trading) Ltd., under the
[BSD 3-Clause license](LICENSES/BSD-3-Clause-pico-examples.txt).
