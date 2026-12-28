# host_regs

`src/host_regs.sv` holds the registers that the host reads and writes over SPI, and a TX and an RX
FIFO for each of the four state machines (SMs). The bootloader decodes the SPI command and drives the
register bus. The register map and the rules for the host are in
[`spec/host-interface.md`](spec/host-interface.md).

## Signals

Every multi-bit SM port is an array with one entry for each SM.

| Port | Direction | Width | Function |
|---|---|---|---|
| `clk`, `rst_n` | in | 1 | Clock, and synchronous active-low reset |
| `reg_addr` | in | 8 | Low byte of the host address |
| `reg_wen` | in | 1 | Write `reg_wdata` at the next rising edge |
| `reg_wdata` | in | 16 | Write data |
| `reg_load` | in | 1 | The SPI slave takes `reg_rdata` at the next rising edge |
| `reg_sent` | in | 1 | The host has received every bit of the word loaded last |
| `reg_rdata` | out | 16 | Read data, combinational from `reg_addr` |
| `reg_addr_hold` | out | 1 | `reg_addr` is a FIFO, so a burst must not increase the address |
| `sm_enable` | out | 4 | `CTRL[3:0]` |
| `sm_rst_n` | out | 4 | Low while `rst_n` is low, and for one clock after a restart |
| `sm_clkdiv` to `sm_in_shift_right` | out | See the RTL | Configuration. Constant while `sm_enable` is high |
| `sm_pc`, `sm_stalled`, `sm_unsupported` | in | 5, 1, 1 per SM | Read by the host in `STATUS` |
| `txf_data`, `txf_empty`, `txf_pop` | out, out, in | 8, 1, 1 per SM | SM side of the TX FIFO |
| `rxf_data`, `rxf_push`, `rxf_full` | in, in, out | 8, 1, 1 per SM | SM side of the RX FIFO |

## Timing

- A write takes effect at the rising edge that samples `reg_wen`. A new enable bit is visible to the
  SM in the next cycle.
- A restart is registered: `sm_rst_n` is low in the cycle after the write.
- Reads have no latency. The bootloader loads a register word one cycle after the SPI word before it
  ends, the same delay as the first word of a memory read.

## Received bytes are removed late

A memory read fetches one word ahead, and the last fetched word is discarded. Doing that on `RXF`
would lose a byte in every transfer. So a read has two steps: `reg_load` hands the word to the SPI
slave, and `reg_sent` removes the byte once the host has all 16 bits.

`rx_byte_loaded_q` records at `reg_load` whether the word holds a byte. Without it, a byte that
arrives while an empty word is being sent would be removed without being read.

## Verification

`test/host_regs/host_regs_tb.sv` checks the module alone, and runs in Icarus Verilog with
`make test-host-regs` or in Questa with `vsim -do run.do`. `test/bootloader/bootloader_tb.sv` checks
it behind the bootloader, and `test/test.py` through the pins of the top level.
