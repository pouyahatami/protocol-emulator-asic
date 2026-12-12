# crc_unit

Status: proposed. Not yet connected to an engine. The engine, its instruction set, and the
configuration registers that drive this block do not exist yet.

`src/crc_unit.sv` is a bit-serial CRC register. Firmware feeds it one decoded bit at a time, and
`crc_ok` reports whether the frame arrived without error. Polynomial, width, start value, and
residue are inputs, so the same block computes USB CRC5, USB CRC16, CAN CRC15, and other CRCs up
to `MAX_CRC_WIDTH` bits.

The block exists because a PIO-style instruction set has no XOR. A receiver must check a CRC
before it answers. For example, a USB receiver must not send ACK for a data packet with a bad
CRC16, and it has about 7 bit times (about 280 `clk` cycles at 60 MHz) to decide. See
`protocol-emulator-research/architecture/usb-low-speed-pmod.md` in the research repository.

## Parameters

| Parameter | Default | Function |
|---|---|---|
| `MAX_CRC_WIDTH` | 16 | Register width in flip-flops; the largest CRC the block computes |
| `WIDTH_BITS` | `$clog2(MAX_CRC_WIDTH + 1)` | Width of `crc_width`. Do not override |

## Signals

| Port | Direction | Width | Function |
|---|---|---|---|
| `clk` | in | 1 | Clock |
| `rst_n` | in | 1 | Synchronous active-low reset; clears the register to 0 |
| `crc_width` | in | `WIDTH_BITS` | CRC width in bits, 1 to `MAX_CRC_WIDTH`: 5 for CRC5, 15 for CRC15, 16 for CRC16. 0 is not allowed |
| `generator_poly` | in | `MAX_CRC_WIDTH` | Generator polynomial in normal (non-reflected) form, without its top term |
| `crc_init_value` | in | `MAX_CRC_WIDTH` | Value loaded into the register by `crc_start` |
| `expected_remainder` | in | `MAX_CRC_WIDTH` | Register value that an error-free frame leaves after its CRC field |
| `crc_start` | in | 1 | Load `crc_init_value` at the next rising edge. Takes priority over `bit_valid` |
| `bit_valid` | in | 1 | Shift `bit_in` into the register at the next rising edge |
| `bit_in` | in | 1 | Next data bit, in the order it is sent on the wire |
| `crc_ok` | out | 1 | High when the register equals `expected_remainder` within the configured width |
| `crc_value` | out | `MAX_CRC_WIDTH` | The register. A transmitter sends its complement as the CRC field |

## Operation

At each rising edge, in priority order:

1. `rst_n` low: the register becomes 0.
2. `crc_start` high: the register becomes `crc_init_value`, masked to the configured width.
3. `bit_valid` high: the register shifts by one bit:

   ```
   xor_generator_poly = bit_in ^ crc[crc_width - 1]
   crc                = ((crc << 1) ^ (xor_generator_poly ? generator_poly : 0)) & width_mask
   ```

4. Otherwise the register holds its value.

The register, `crc_q`, is internal; bits at and above the configured width are always 0. `crc_ok`
is combinational from the register, so it shows the effect of a bit one cycle after the edge that
samples it.

### Bit order

Feed bits in wire order. The polynomial division is defined on the bit stream as it is sent, so
the block needs no reflected mode:

- USB sends each field least significant bit first. The firmware shifts bits in as it decodes
  them.
- CAN sends each field most significant bit first, which is also the order on the wire.

USB documents often give reflected constants, such as `0xA001` for CRC16 and `0xB001` for its
residue. They describe the same CRC for a register that shifts right. This block shifts left, so
it uses the normal forms, `0x8005` and `0x800D`.

### Receive check

Pulse `crc_start` before the first protected bit, then feed every protected bit followed by the
received CRC field. Do not separate the CRC field from the data. An error-free frame leaves the
fixed residue in the register, so `crc_ok` is high. A frame with a single-bit error never leaves
the residue.

For USB, the firmware pulses `crc_start` after the 8 PID bits and feeds only decoded bits, with
stuffed bits already removed. It tests `crc_ok` when it detects end of packet. The receiver does
not need to know where the data ends and the CRC field begins, because a data packet has no length
field.

The configuration inputs must not change between `crc_start` and the `crc_ok` test.

### Transmit

Feed the protected bits as for a receive check, then read `crc_value` and send its complement,
bit `crc_width - 1` first. Do not feed the CRC field into the register. USB and Ethernet both send
the complement this way. `eth_tx` uses it for the Ethernet FCS.

## Configurations

Values from the CRC catalogue, confirmed by a Python reference model. The testbench covers all
four rows. CRC-32 needs an instance with `MAX_CRC_WIDTH` = 32:

| CRC | `crc_width` | `generator_poly` | `crc_init_value` | `expected_remainder` | Catalogue check value for `"123456789"` |
|---|---|---|---|---|---|
| CRC-5/USB (tokens) | 5 | `0x05` | `0x1F` | `0x0C` | `0x19` |
| CRC-16/USB (data packets) | 16 | `0x8005` | `0xFFFF` | `0x800D` | `0xB4C8` |
| CRC-15/CAN | 15 | `0x4599` | `0x0000` | `0x0000` | `0x059E` |
| CRC-32 (Ethernet FCS) | 32 | `0x04C11DB7` | `0xFFFFFFFF` | `0xC704DD7B` | `0xCBF43926` |

The catalogue check value for USB is the complemented and bit-reversed register, because USB
inverts the CRC before it sends it. The USB residues, `01100` and `1000000000001101`, match the
reference RTL and the Python model. Still to confirm against USB 2.0 §8.3.5.

## Verification

`test/crc_unit/crc_unit_tb.sv` is self-checking. From the repository root, `make test-crc-unit`
runs it in Icarus Verilog, and `make test` runs it after the cocotb suite. Either target fails
unless the testbench prints its `PASS` summary. In Questa, run it from `test/crc_unit/` with
`vsim -do run.do`. It reads the register
through the hierarchy as `crc_unit_instance.crc_q`. It tests `crc_ok` only at end of packet,
after the sent CRC field, because the receiver samples it only there. It checks:

- reset clears the register, including during use;
- `crc_start` loads `crc_init_value` and takes priority over `bit_valid`;
- the register holds while `bit_valid` is low;
- CRC16 over `"123456789"` and its residue after the sent CRC;
- CRC5 over a token with address `0x15` and endpoint `0xE`, and its residue after the sent CRC5
  field `0x1D`;
- CRC15 over a classic CAN standard data frame with identifier `0x123` and data bytes
  `0x11 0x22`, and its residue `0x0000` after the sent CRC15 field `0x04B7`. A bit-serial
  reference model that reproduces the catalogue value `0x059E` gives `0x04B7`;
- CRC32 over `"123456789"` on a second instance with `MAX_CRC_WIDTH` = 32, read through
  `crc_value`: the complemented, bit-reversed register equals the catalogue value `0xCBF43926`,
  and the message followed by its FCS leaves the residue `0xC704DD7B` (IEEE 802.3 3.2.9);
- for CRC16, CRC5, CRC15, and CRC32, a single flipped data bit leaves `crc_ok` low.

## Open questions

- How the engine drives `crc_start` and `bit_valid`: a dedicated instruction, a side-effect bit in an
  instruction, or automatically from the ISR shift.
- `crc_ok` needs a condition code in the branch instruction. Reserve one when the ISA is defined.
- Whether the run-time width and polynomial are worth their area compared with fixed USB CRCs.
  Synthesis has not been run.

## References

- Bit-serial CRC with the polynomial as an input port:
  [suoglu/Sequential-CRC-Generator](https://github.com/suoglu/Sequential-CRC-Generator), `crc_dynamic`.
- USB CRC5 and CRC16 in RTL, with residue `0x800D`:
  [ulixxe/usb_cdc](https://github.com/ulixxe/usb_cdc), `usb_cdc/sie.v`.
- Serial USB CRC checker with a residue comparison:
  [valentyusb `RxCrcChecker`](https://mithro-valentyusb.readthedocs.io/en/latest/usbcore.rx.html).
- USB receive check in software, with the reflected residue `0xb001`:
  [Pico-PIO-USB](https://github.com/sekigon-gonnoc/Pico-PIO-USB), `src/pio_usb.c`.
