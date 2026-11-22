# pio_sm synthesis on IHP SG13CMOS5L

Measured on 2026-11-16. This is a Yosys logic synthesis result. It is not placement,
routing, or signoff timing.

- RTL: `pio_sm` and the modules it instantiates, read with the yosys-slang plugin.
  Instruction memory and the TX FIFO are outside the module, so they are not included.
- Tool: Yosys 0.71+39 (ABC for mapping).
- Library: `sg13cmos5l_stdcell_slow_1p08V_125C.lib`, revision 0.1.4, from the `dev`
  branch of IHP-Open-PDK. Slow corner, 1.08 V, 125 °C.
- Clock target: 20 ns, the 50 MHz clock in `info.yaml`.
- Mapping: `synth`, `dfflibmap`, then `abc -liberty -D 20000`. Primary inputs were
  driven by `sg13cmos5l_buf_1`, and each combinational output was loaded with 10 fF.
  ABC reported wire load `none`, so the delay is cell delay only.

## Result

| | |
|---|---|
| Cells | 1,004, of which 69 are `sg13cmos5l_dfrbpq_1` flip-flops |
| Cell area | 12,311 µm², of which 3,380 µm² (27%) is the flip-flops |
| Longest path | 4.795 ns, 21 cells, from input `clkdiv[1]` to an internal mux |

The 8×4 allocation is about 32 × 167 µm × 108 µm = 577,152 µm², from the tile size
stated in `info.yaml`. The mapped cells are 2.1% of that area, before routing, filler,
memory, and the host interface.

The path is 15.2 ns inside the 20 ns clock before a capturing flip-flop's setup time.
`sg13cmos5l_dfrbpq_1` setup at this corner is 0.19 ns at the fastest slew in the
liberty table and 0.83 ns at the slowest. The path still fits. It starts at `clkdiv`,
which the spec holds constant while `enable = 1`, and every register-to-register path
is shorter than it.
