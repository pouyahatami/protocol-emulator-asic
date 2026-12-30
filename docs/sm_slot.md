# sm_slot

`src/sm_slot.sv` holds one state machine (`pio_sm`) and connects it to its instruction SRAM. The
behavior and the open decisions are in [`spec/pin-interface.md`](spec/pin-interface.md).

- **Owner multiplexer:** while `enable` is high, the slot reads the SRAM on every clock at the PC,
  and `host_dout` is 0. While `enable` is low, the host signals from `imem_port` reach the macro
  unchanged.
- **Divider limit:** `clkdiv` values 0 and 1 are replaced by 2, because the SRAM answers one clock
  after the address.
- **Write data:** goes from `imem_port` to the macro directly, because the slot only gates the
  enables.

The macros stay in `src/project.v`, because `src/config.json` places them by their instance names.

## Start of a program

| Clock edge | Enable only | Restart and enable in one `CTRL` write |
|---|---|---|
| 0 | `enable` rises | `enable` rises, and `rst_n` is low for one clock |
| 1 | The SRAM samples the PC. `pio_sm` enters EXEC | The PC becomes 0. The SRAM samples the old PC |
| 2 | | The SRAM samples PC 0. `pio_sm` enters EXEC |

In both cases the instruction at the PC is on the SRAM output in the first clock of EXEC, so
`unsupported` is never set by an old word.

## Area and timing

Local results for the whole chip with four slots, not from the GDS workflow.

| | |
|---|---|
| One slot after synthesis | 20,000 µm², slow corner, without its SRAM |
| Whole design after layout | 150,024 µm² of standard cells and 60,962 µm² of SRAM, 17.5% of the core |
| Worst setup slack at 50 MHz | 5.35 ns at 1.08 V and 125 °C, from an SRAM output to a flip-flop |
| Worst hold slack | 0.09 ns at 1.32 V and -40 °C |

Yosys 0.66 with the slang reader, LibreLane 3.1.0.dev3, 2026-12-28.

## Verification

`test/sm_slot/sm_slot_tb.sv` runs the slot with the IHP SRAM model: in Icarus Verilog with
`make test-sm-slot`, or in Questa from its folder with `vsim -do run.do`.
