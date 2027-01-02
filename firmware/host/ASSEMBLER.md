# Assembler

`pio_asm.py` assembles pioasm syntax for the instructions that `src/pio/pio_sm_decode.sv` supports.
Everything else is an error with a line number.

```sh
python3 pio_asm.py file.pio [program]
```

## Why not pioasm

pioasm accepts every RP2040 instruction, including `mov` and `irq`, which this hardware does not have. A
separate checker would be needed, and every user would have to install or build pioasm. The Python
assembler gives one clear error and also runs on the board. pioasm is still the reference: for all 6,720
supported words, in six side-set settings, both give the same output (pioasm 2.2.0).

## Instructions

| Instruction | Operands |
|---|---|
| `jmp target`, `jmp x-- target` | Label or address |
| `wait 0\|1 pin index` | Index 0 to 31, relative to the `IN` base pin |
| `in pins, count` | 1 to 8 bits |
| `out pins, count` | 1 to 8 bits |
| `push`, `pull` | Optional `block`. Both always block |
| `set x, value`, `set y, value` | 0 to 31 |

- `side value` and `[delay]` can follow any instruction. They share 5 bits: with `.side_set n`, the largest
  delay is 2^(5−*n*) − 1, or 2^(4−*n*) − 1 with `opt`.
- A program has at most 32 words, because jump addresses are 5 bits.
- `nop` is not available, because it is encoded as `mov y, y`. Use a delay instead.

## Directives

`.program`, `.side_set count [opt]`, `.wrap_target`, `.wrap`, `.define name value`, `.origin 0` and
`.pio_version 0`. Labels, `public`, comments and `% c-sdk { %}` blocks work as in pioasm. Expressions are
not supported.

## Errors

All errors in a program are reported at once. The unmodified `spi_cpha0_cs` from pico-examples gives:

```text
spi.pio:110: error: the hardware does not support 'mov'
spi.pio:112: error: the hardware does not support 'jmp !osre'; supported: jmp target, jmp x-- target
spi.pio:114: error: the hardware does not support 'nop', which is encoded as 'mov y, y'; add a delay such as [1] to the instruction before it
spi.pio:116: error: the hardware does not support 'pull ifempty'; supported: pull, pull block
```
