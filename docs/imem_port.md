# imem_port

`src/imem_port.sv` joins the four `RM_IHPSG13_1P_64x16_c2` instruction SRAMs, `i_imem0` to `i_imem3`, into one 256-word by 16-bit memory with a single access port. The bootloader drives the port with `ADDR_WIDTH = 8`, so the host loads all four macros through one address space.

There is one macro per state machine. A single-port macro does one access per clock, so state machines that share a macro cannot each fetch an instruction every clock. With one macro each, every state machine can. An enabled state machine reads its own macro directly, through the owner multiplexer in [`sm_slot`](sm_slot.md); `imem_port` is the load path only. The macro side of `imem_port` therefore connects to the four slots, not to the macros. The IHP library has no macro smaller than 64x16.

## Address map

| `addr[7:6]` | Words | Macro |
|---|---|---|
| 0 | 0 to 63 | `i_imem0` |
| 1 | 64 to 127 | `i_imem1` |
| 2 | 128 to 191 | `i_imem2` |
| 3 | 192 to 255 | `i_imem3` |

`addr[5:0]` is the word address inside the selected macro. A burst that runs past the last word of one macro continues in the next, and a burst past word 255 wraps to word 0.

## Signals

| Port | Direction | Width | Function |
|---|---|---|---|
| `clk` | in | 1 | Clock, shared with all four macros |
| `rst_n` | in | 1 | Synchronous active-low reset; clears the read bank register |
| `men`, `wen`, `ren` | in | 1 each | Memory enable, write enable, and read enable, with the same meaning as the macro pins |
| `addr` | in | 8 | Word address |
| `din` | in | 16 | Write data |
| `dout` | out | 16 | Read data |
| `mem0_men` to `mem3_men` | out | 1 each | Memory enable of `i_imem0` to `i_imem3`. At most one is high: `memN_men = men && (addr[7:6] == N)` |
| `mem_wen`, `mem_ren` | out | 1 each | Write and read enable, connected to all four macros |
| `mem_addr` | out | 6 | `addr[5:0]`, connected to all four macros |
| `mem_din` | out | 16 | `din`, connected to all four macros |
| `mem0_dout` to `mem3_dout` | in | 16 each | Read data from `i_imem0` to `i_imem3` |

The write enable, read enable, address, and write data are shared. A macro whose memory enable is low ignores them.

## Timing

The decode from `addr` to the macro inputs is combinational, so an access is sampled at the same rising edge as with a single macro.

The read latency is one clock cycle, the same as a single macro. Each macro registers its output: after the rising edge that samples a read, `A_DOUT` holds the word read and keeps it until the next read of that macro.

`dout` is selected by `read_bank_q`, a copy of `addr[7:6]` registered at each rising edge that samples a read (`men` and `ren` high). `read_bank_q` does not change on a write or an idle cycle, so `dout` keeps showing the last word read. Updating it on every access would be wrong: a write to another macro would switch `dout` to that macro's old output.

## Reset

Reset clears `read_bank_q`, so `dout` shows `i_imem0`'s output. The macro contents and outputs are not reset. Each word is undefined until written, and `dout` is undefined until the first read.

## Verification

`test/imem_port/imem_port_tb.sv` checks the decode of all four macros, reads that move to a different macro every cycle, every macro boundary including word 255 to word 0, and `dout` holding through writes to every other macro and through idle cycles. `test/bootloader/bootloader_tb.sv` runs the bootloader through `imem_port`, including bursts across words 63/64, 127/128 and 191/192. Run each from its folder with `vsim -do run.do`. The cocotb tests in `test/test.py` load and read back all 256 words through the top level.
