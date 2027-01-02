# 10BASE-T Ethernet

Status: design note. The design is implemented in RTL and tested in simulation only; the RTL as
built is described in [eth_10baset.md](eth_10baset.md), and the places where it differs from this
note are marked. Values from IEEE 802.3 are confirmed against the primary source; every other
number is a design choice or an estimate and is labelled as one.

## Decisions this design follows

| Decision | Source |
|---|---|
| `clk` = 60 MHz. A bit is 6 cycles and a Manchester half-bit is 3 cycles | ADR-006, research repository |
| Drive the cable directly: magnetics, RJ45 jack, transmit buffer and receive comparator on a board. No RMII, no PHY chip | Project owner, 2026-12-08 |
| Full duplex, negotiated with Clause 28 auto-negotiation | Project owner, 2026-12-09 |
| Frame data streams through small FIFOs over a host bus, not from an on-chip frame buffer | Project owner, 2026-12-09 |
| CRC32 reuses `crc_unit` at `MAX_CRC_WIDTH` = 32 | Project owner, 2026-12-09 |

## Requirements from IEEE 802.3

Source: IEEE Std 802.3-2022, read 2026-12-09.

| Requirement | Value | Clause |
|---|---|---|
| Signaling rate | 10 Mb/s ±0.01% (±100 ppm) | 7.3.2 |
| Manchester coding | First half of each bit is the complement of the bit, second half is the bit: a 1 rises at mid-bit, a 0 falls | 7.3.1.1 |
| Preamble | 7 octets of `10101010` | 3.2.1 |
| Start frame delimiter (SFD) | `10101011` | 3.2.2 |
| Bit order | Each octet least significant bit first, except the FCS | 3.3 |
| FCS | CRC32, `G(x)` = `0x04C11DB7`, first 32 bits complemented, result complemented, sent `x^31` first | 3.2.9 |
| Frame size | 64 to 1518 octets, destination address through FCS | 4.4.2 |
| Interpacket gap | 96 bit times (9.6 µs) | 4.4.2 |
| Link test pulse | One positive pulse (TD+ above TD−), width 100 ns typical | 14.2.1.1, Table 28-1 |
| Link pulse interval when idle | 16 ms ± 8 ms | 14.2.1.1 |
| Link loss | No pulse or data for 50 to 150 ms | 14.2.1.7 |
| Link test min / max | Pulses closer than 2 to 7 ms ignored; pulses further apart than 25 to 150 ms not consecutive | 14.2.1.7 |
| Link restore count `lc_max` | 2 to 10 consecutive pulses | 14.2.1.7 |
| Start of idle (TP_IDL) | Starts with a positive level after the last transition; shape set by Figure 14-11 | 14.3.1.2.1 |
| Receive jitter tolerance | Zero crossings up to ±13.5 ns from ideal | 14.3.1.3.1 |
| Receive squelch | Reject signals below 300 mV peak | 14.3.1.3.2 |
| Idle detection | Within 2.3 bit times of the last low-to-high transition | 14.3.1.3.3 |
| Transmit amplitude | 2.2 to 2.8 V peak differential into 100 Ω | 14.3.1.2.1 |
| Jabber limit | Transmit cut off after 20 to 150 ms | 14.2.1.6 |
| FLP burst | 17 clock pulses 125 µs ± 14 µs apart; a data 1 is a pulse 62.5 µs ± 7 µs after a clock pulse | 28.2.1.1 |
| FLP burst interval | 5.7 to 22.3 ms (`transmit_link_burst_timer`) | Table 28-9 |
| Base page | `D0`–`D15` = S0–S4, A0–A6, XNP, RF, Ack, NP; sent `D0` first | 28.2.1.2 |
| Selector for IEEE 802.3 | S[4:0] = `00001` | Annex 28A |
| Abilities | A0 = 10BASE-T, A1 = 10BASE-T full duplex | Annex 28B.2 |
| Ability match | 3 consecutive matching words, ignoring Ack | 28.3.1 |
| After acknowledge | Send the word 6 to 8 more times | 28.2.1.2.5 |
| Parallel detection | A partner that sends only link pulses gets half duplex | 28.2.3.1, Note 2 |
| Clause 28 timers | Table below | Table 28-9 |

Clause 28 timers and the values chosen for this design (choice, inside each range):

| Timer | Range | Chosen |
|---|---|---|
| `break_link_timer` | 1200–1500 ms | 1300 ms |
| `autoneg_wait_timer` | 500–1000 ms | 750 ms |
| `link_fail_inhibit_timer` | 750–1000 ms | 875 ms |
| `flp_test_min_timer` | 5–25 µs | 15 µs |
| `flp_test_max_timer` | 165–185 µs | 175 µs |
| `data_detect_min_timer` | 15–47 µs | 31 µs |
| `data_detect_max_timer` | 78–100 µs | 89 µs |
| `nlp_test_min_timer` | 5–7 ms | 6 ms |
| `nlp_test_max_timer` | 50–150 ms | 100 ms |
| `transmit_link_burst_timer` | 5.7–22.3 ms | 14 ms |
| Clause 14 `link_loss` | 50–150 ms | 100 ms |
| Clause 14 `link_test_min` / `link_test_max` | 2–7 ms / 25–150 ms | 4 ms / 100 ms |
| Clause 14 `lc_max` | 2–10 | 3 |

Not yet confirmed: the exact start-of-idle waveform in Figure 14-11 and the link pulse template
in Figure 14-13 are drawings that could not be extracted as text. This design holds TD+ high for
**300 ns (18 cycles)** after the last transition (proposed) and must be checked against the figure.

## Division of work

At 60 MHz a half-bit is 3 cycles and a byte is 48 cycles. Anything that acts per half-bit or per
bit is fixed-function hardware. Anything that acts per frame stays with the host, and later with
the programmable engine.

| Fixed-function hardware | Host or engine firmware |
|---|---|
| Manchester encode and decode, receive clock recovery | Frame contents: addresses, Length/Type, ARP, ICMP, UDP |
| Preamble and SFD: generated on transmit, detected and removed on receive | Address filtering of received frames |
| FCS: appended on transmit, checked on receive | Retries and higher-layer timeouts |
| Padding to 64 octets, interpacket gap, size limits | Deciding what to send and when |
| Link pulses, link integrity, auto-negotiation | Reading link state and acting on it |
| Byte FIFOs and the host bus handshake | Keeping the FIFOs fed at 1.25 MB/s each way |

How this fits the programmable-engine goal: every block is a general helper with a byte interface.
The Manchester coder and clock recovery also serve other Manchester protocols, the 32-bit
`crc_unit` serves any CRC up to 32 bits, and the FIFOs are plain byte queues. Today the host bus
feeds them; the engine can feed the same FIFO ports later without changing the blocks.

## Block diagram

```
                 host bus (uio)                              cable side
  RP2350 ──tx dibits──> eth_tx_bus ─> tx_fifo ─> eth_tx ──┬─> TD+ uo_out[1]
                                                  │  ^     └─> TD− uo_out[2]
                                       crc_unit(32)  │
                                                     │ pulse request
                         eth_timebase ─> eth_link / eth_autoneg
                                                     ^ pulse events
  RP2350 <─rx dibits── eth_rx_bus <─ rx_fifo <─ eth_rx <─ eth_rx_cdr <── RD ui_in[7]
                                                  │
                                       crc_unit(32)
```

## Pin map

The pins below belong to Ethernet only while Ethernet mode is on; how that mode is entered is an
open decision (see [Integration](#integration)). The SPI loader pins (`ui_in[2:0]`, `uo_out[0]`)
and the UART-to-USB pair (`ui_in[3]`, `uo_out[4]`) are not used.

| Pin | Direction | Signal | Function |
|---|---|---|---|
| `ui_in[7]` | in | `rd` | Receive data from the board comparator: 1 when RD+ is above RD− by more than the comparator threshold |
| `uo_out[1]` | out | `td_p` | Transmit, positive side |
| `uo_out[2]` | out | `td_n` | Transmit, negative side. Low when `td_p` is high during data; both low when idle |
| `uo_out[3]` | out | `tx_ready` | TX FIFO can take at least one more byte |
| `uo_out[5]` | out | `link_up` | Link established (Clause 28 FLP LINK GOOD, or parallel detection complete) |
| `uo_out[6]` | out | `full_duplex` | Valid while `link_up`: 1 full duplex, 0 half duplex |
| `uo_out[7]` | out | `tx_error` | Last transmitted frame was cut short (underrun or too long); cleared when the next frame starts |
| `uio[1:0]` | in | `tx_data` | Transmit dibit from the host, bit 0 first on the wire |
| `uio[2]` | in | `tx_strobe` | Each edge (rising or falling) delivers one dibit |
| `uio[3]` | in | `tx_last` | High with the last dibit of a frame |
| `uio[5:4]` | out | `rx_data` | Receive dibit to the host, bit 0 first on the wire |
| `uio[6]` | out | `rx_strobe` | Each edge delivers one dibit |
| `uio[7]` | out | `rx_last` | High with the status dibit that ends a frame |

`uio_oe` is `8'b1111_0000` in Ethernet mode. `ui_in[6:4]` and the remaining pins stay free.

## Host bus

Both directions carry 2 bits per transfer. One byte is four transfers, least significant dibit
first. At line rate each direction moves 5 million dibits per second, so a strobe edge arrives at
most every 200 ns, which is 12 cycles. Full duplex runs both directions at once.

### Transmit (RP2350 to chip)

- The host sets `tx_data` and `tx_last`, then at least 20 ns later toggles `tx_strobe`. It holds
  `tx_data` and `tx_last` until the next toggle.
- All three inputs pass through two-flop synchronizers with equal delay. The chip detects the
  strobe edge and samples the data one cycle later.
- The host may send while `tx_ready` is high. `tx_ready` falls when the FIFO has room for fewer
  than 2 bytes, so the host can finish the byte in progress after it sees the fall (design choice).
- A frame is Destination Address through the end of the data. The chip adds the preamble, SFD, any
  padding and the FCS. `tx_last` marks the last dibit of the last byte.
- Minimum strobe spacing: 4 cycles (67 ns) between edges, set by the synchronizer and edge detector
  (design choice; the host is expected to run near 200 ns).

### Receive (chip to RP2350)

- The chip sets `rx_data` and `rx_last`, then one cycle later toggles `rx_strobe`. They hold until
  the next toggle, at least 4 cycles later.
- The host samples on each `rx_strobe` edge. There is no backpressure: the line does not wait. If
  the RX FIFO overflows, the frame is marked bad.
- A frame is delivered from the Destination Address through the FCS, then one status transfer with
  `rx_last` high. Status bit 0: FCS correct. Status bit 1: size valid (64 to 1518 octets, whole
  octets, no FIFO overflow).

## Blocks

Reset is synchronous and active low on every block, as in the existing RTL. How `ena` gates the
subsystem is left to top-level integration.

### eth_timebase

Divides `clk` into a 1 µs tick (60 cycles) and a 1 ms tick (1000 µs ticks). All Ethernet timers
count these ticks, so no timer needs more than 11 bits. Ticks are single-cycle pulses. Reset clears
both counters. Accuracy is that of `clk`.

### eth_tx

Transmit state machine and Manchester encoder.

| State | Length | Output |
|---|---|---|
| `IDLE` | Until a frame is ready | Both pins low, except link pulses from `eth_link` or `eth_autoneg` |
| `PREAMBLE` | 56 bits, 336 cycles | `1010...` |
| `SFD` | 8 bits, 48 cycles | `10101011` |
| `DATA` | 8 bits per byte, 48 cycles per byte | Bytes from `tx_fifo`, LSB first; zero padding up to 60 bytes |
| `FCS` | 32 bits, 192 cycles | Complement of the CRC register, bit 31 first |
| `END` | 18 cycles (300 ns, proposed) | `td_p` high, `td_n` low, then both low |
| `GAP` | At least 576 cycles (96 bit times) from the end of the last bit | Both pins low |

- **Encoding:** each bit is 6 cycles. Cycles 0–2 drive the complement of the bit, cycles 3–5 the
  bit. `td_n` is the complement of `td_p` while a frame is sent. Both pins come from flip-flops, so
  they change on the same edge with no glitches.
- **Start:** a frame starts in `IDLE` when the FIFO holds at least 4 bytes or holds a byte with
  `tx_last`, and `link_up` is high. The preamble and SFD take 384 cycles, so the host has 6.4 µs to
  get ahead before the first data byte is needed.
- **Stall:** none. The line cannot pause. If the FIFO is empty when a data byte is needed and
  `tx_last` has not been seen, the frame is ended at once with an inverted FCS so that receivers
  drop it, and `tx_error` is set. The same happens after 1514 data bytes without `tx_last`.
- **Half duplex:** when `full_duplex` is 0, a frame does not start while `eth_rx` reports carrier,
  and if carrier appears during a frame the frame is ended with an inverted FCS and `tx_error` set.
  The host retries. No automatic backoff (design choice).
- **Jabber:** the 1514-byte cut-off limits a transmission to about 1.2 ms, well under the 20 ms
  jabber limit.
- **Link pulses:** `eth_link` and `eth_autoneg` request a pulse; `eth_tx` emits it only in `IDLE`
  or `GAP`, as `td_p` high for 6 cycles (100 ns). The end of each frame restarts the link pulse
  interval, as Clause 14 requires a silence period after a packet.
- **CRC:** a `crc_unit` instance with `MAX_CRC_WIDTH` = 32, polynomial `0x04C11DB7`, start value
  `0xFFFFFFFF`, is fed every data and padding bit in wire order. The FCS is the complement of its
  register, sent bit 31 first. This needs one change to `crc_unit`: a `crc_value` output.
- **Reset:** `IDLE`, pins low, `tx_error` clear.

### eth_rx_cdr: receive clock recovery

The key risk in the design. See [Receive timing](#receive-timing) for the analysis.

- **Sampling:** `rd` goes into two 2-flop synchronizers, one clocked on the rising edge of `clk`
  and one on the falling edge. Each `clk` cycle therefore gives two samples 8.33 ns apart.
- **Edges:** comparing consecutive samples gives each edge's time in 8.33 ns ticks, 12 ticks per
  bit, and its direction.
- **Phase tracking:** a register holds the predicted time of the next mid-bit edge, with 1/8-tick
  resolution. An edge within the accept window around the prediction is a mid-bit edge: its
  direction is the bit (rising = 1), and the prediction moves by one quarter of the error. Edges
  outside the window are bit-boundary edges and are ignored.
- **Acquisition:** the preamble has only mid-bit edges (`1010...`), so the first edge sets the
  phase and the next 8 edges use full correction, then quarter correction (design choice).
- **Window:** −2.5 to +3.5 ticks around the prediction (design choice, see the analysis).
- **Carrier and end:** carrier is on from the first edge. If no mid-bit edge arrives by 2 bit times
  after the last one (24 ticks), carrier ends. This is within the 2.3 bit times of 14.3.1.3.3.
- **Output:** one decoded bit per bit time, with a valid strobe, plus `carrier`.
- **Link pulses:** a link pulse is a single edge pair with no further edges. It sets carrier for
  under 2 bit times and decodes no SFD, so `eth_rx` discards it. `eth_link` sees it separately.
- **Reset:** no carrier, phase cleared.

**As built, this proposal changed** after simulation (see
[eth_10baset.md](eth_10baset.md#eth_rx_cdr)):

- Quarter-gain tracking of mid-bit edges failed. With every edge at ±13.5 ns the phase wandered
  past the margin and lock was lost; with duty-cycle skew on a run of ones the phase followed the
  late mid-bit edges until boundary edges fell inside the window. The built tracker corrects on
  every edge, boundary edges against the boundary phase, with a gain that halves from 1 to 1/64
  as edges accumulate. Acquisition takes the first 16 edges as mid-bit edges.
- Each edge's time is the midpoint between the two samples around it, so the window is symmetric:
  ±3 ticks (±25 ns), with the same margin as the −2.5 to +3.5 tick window.
- Bits are the level a quarter bit after the mid-bit edge, released only when a mid-bit edge
  confirms them, instead of the edge direction. A missed edge no longer drops a bit.
- Carrier comes on at the 4th mid-bit edge, not the first, so a link pulse never raises carrier
  and cannot look like a collision in half duplex. `eth_rx_cdr` reports link pulses itself.
- Carrier ends 14 cycles (2.33 bit times) after the last mid-bit edge, so one missed edge does not
  end a frame.

### eth_rx

Frame decoder after clock recovery.

- Waits for carrier, then hunts for `...1011` at the end of the preamble: two consecutive 1s after
  an alternating run of at least 6 bits ends the preamble (design choice; 14.2.1.2 allows up to 5
  bits lost at the start).
- Assembles bytes LSB first and writes each to `rx_fifo` with a second `crc_unit` (32 bits, same
  configuration) fed every bit after the SFD, including the FCS.
- At end of carrier: the FCS is correct when the CRC register equals the residue `0xC704DD7B`
  (normal form). Size is valid when the byte count is 64 to 1518, there is no partial byte, and the
  FIFO did not overflow. Both bits go out as the status transfer.
- A frame longer than 1518 octets stops writing to the FIFO and is marked bad.
- **Stall:** none; one byte every 48 cycles at most.
- **Reset:** waiting for carrier, counters clear.

### tx_fifo and rx_fifo

Byte queues of 8 entries, each 9 bits (data and a last flag for transmit; data and a status marker
for receive). First-word fall-through, one write and one read per cycle.

- 8 bytes is 6.4 µs of line time, the slack the host has for a pause (design choice; sized for the
  RP2350 with PIO and DMA, to be checked in Phase 3).
- Boundaries: a write to a full FIFO is dropped and flagged (receive: overflow, frame marked bad;
  transmit: cannot happen if the host obeys `tx_ready`). A read from an empty FIFO returns nothing
  and, in `eth_tx`, is an underrun.
- **Reset:** empty.

### Host bus interfaces

`eth_tx_bus` synchronizes `tx_data`, `tx_strobe` and `tx_last`, detects strobe edges, packs four
dibits into a byte and writes it to `tx_fifo`. `eth_rx_bus` reads `rx_fifo`, splits each byte into
four dibits and toggles `rx_strobe` every 12 cycles, so it keeps up with line rate exactly (design
choice). Both reset to idle with the strobe output low.

### eth_link: Clause 14 link integrity

- **Transmit:** while the link is up, or while parallel detection is in progress, requests a link
  pulse every 16 ms (16 ms ± 8 ms allowed), restarted by the end of each transmitted frame.
- **Receive:** counts link pulses and frames. Pulses closer than 4 ms are ignored, pulses more
  than 100 ms apart are not consecutive, 3 consecutive pulses or a frame give link pass, and 100 ms
  with neither gives link fail.
- **Output:** `link_status` (fail, ready, ok) to `eth_autoneg`.
- **Reset:** link fail, timers clear.

### eth_autoneg: Clause 28 auto-negotiation

Base page only. No next pages, no remote fault.

- **Our base page:** selector `00001`, A0 = 1 (10BASE-T), A1 = 1 (10BASE-T full duplex), all other
  bits 0 except Ack. As a 16-bit word with `D0` in bit 0: `0x0061`, or `0x4061` with Ack.
- **FLP transmit:** a burst of 17 clock pulses 125 µs apart, with a data pulse 62.5 µs after a
  clock pulse for each 1 bit, `D0` first. Bursts every 14 ms. Each pulse is a 100 ns request to
  `eth_tx`.
- **FLP receive:** pulse arrival times are measured in µs ticks. A pulse 31 to 89 µs after a clock
  pulse is a data 1; no pulse by 89 µs is a data 0, and the next pulse is a clock pulse. A gap
  over 175 µs ends the burst. A gap under 15 µs is noise and is ignored. A burst with 16 data bits
  gives a received word.
- **Matching:** keeps the last 3 received words. `ability_match` when the 3 match ignoring Ack;
  `acknowledge_match` when the 3 match and have Ack set; `consistency_match` when the
  acknowledged word equals the word that gave `ability_match`.

| State | Action | Exit |
|---|---|---|
| `TRANSMIT_DISABLE` | Send nothing for 1300 ms | Timer done |
| `ABILITY_DETECT` | Send bursts with Ack = 0; receive | `ability_match` → `ACK_DETECT`; `link_status` ready from `eth_link` with no FLPs seen → `LINK_STATUS_CHECK` |
| `ACK_DETECT` | Send bursts with Ack = 1 | `acknowledge_match` and `consistency_match` → `COMPLETE_ACK`; mismatch → `TRANSMIT_DISABLE` |
| `COMPLETE_ACK` | Send 6 more bursts with Ack = 1 | Done → `FLP_LINK_GOOD_CHECK` |
| `FLP_LINK_GOOD_CHECK` | Resolve: both have A1 → full duplex; else both have A0 → half duplex; else restart. Enable data, send link pulses | `link_status` ok → `FLP_LINK_GOOD`; 875 ms → `TRANSMIT_DISABLE` |
| `FLP_LINK_GOOD` | `link_up` = 1 | `link_status` fail → `TRANSMIT_DISABLE` |
| `LINK_STATUS_CHECK` | Partner sends only link pulses (parallel detection) | Still ready after 750 ms → `link_up` = 1, half duplex; fail → `ABILITY_DETECT` |

- **Reset:** `TRANSMIT_DISABLE`, so a reset always restarts negotiation, as a link break would.

### crc_unit change

`crc_unit` is already parameterized and works at `MAX_CRC_WIDTH` = 32 without RTL change to the
shift logic. Two changes are needed:

- A `crc_value` output equal to the register, so the transmitter can send the FCS.
- Tests at width 32 with the Ethernet constants.

The two Ethernet instances have constant configuration inputs, so synthesis removes the width
mask and the configuration multiplexers (expected, not yet synthesized). USB use at width 16 is
unchanged.

## Receive timing

The receiver must tell a mid-bit edge from a bit-boundary edge. Ideal mid-bit edges are 100 ns
apart; a boundary edge sits halfway between them, 50 ns from each. Each edge can be up to ±13.5 ns
from ideal (14.3.1.3.1), and sampling adds a delay of up to one sample period.

**Re-locking on every edge (as fpga4fun and the jeddfadhley entry do) cannot meet ±13.5 ns.**
The reference is then the previous edge, which also carries jitter. Worst case, a boundary edge
comes 50 + 27 = 77 ns after the reference and the next mid-bit edge 100 − 27 = 73 ns after it,
before quantization. No threshold separates them. Per-edge re-lock works up to about ±8 ns at
60 MHz single-edge sampling, which matches the ±8 ns the jeddfadhley entry tested.

**A tracked phase reference with two samples per cycle meets it on paper** (estimate):

| Edge, relative to the predicted mid-bit time M | Earliest | Latest, after 8.33 ns sampling delay |
|---|---:|---:|
| Boundary edge before M | M − 63.5 ns | M − 28.2 ns |
| Mid-bit edge | M − 13.5 ns | M + 21.8 ns |
| Boundary edge after M | M + 36.5 ns | M + 71.8 ns |

An accept window from M − 21 ns to M + 29 ns (−2.5 to +3.5 ticks) leaves about 7 ns of margin on
each side, which covers the phase-tracking error. With single-edge sampling at 16.7 ns the
margin shrinks to about 3 ns each side, which is why both clock edges are used. Clock drift of
±100 ppm at each end moves the phase by 0.02 ns per bit, which the tracker follows easily.

These numbers are hand calculations. Phase 3 must confirm them in simulation with a link partner
model that applies ±100 ppm offset (plus the testbench clock's +40 ppm) and ±13.5 ns jitter.

The TSE entry reports its 10BASE-T receive as blocked partly by "DPLL limits". This design's
recovery is a DPLL of the same kind, so this analysis and its tests are the first thing to check
in Phase 3.

**Simulation result.** The proposed quarter-gain tracker failed: with every edge at ±13.5 ns it
lost lock. The built tracker (see [eth_rx_cdr](#eth_rx_cdr-receive-clock-recovery)) decodes
1518-octet frames without error at ±100 ppm with ±13.5 ns of uniform jitter, duty-cycle skew,
or every edge at −13.5 or +13.5 ns. Beyond the limit it stays error-free up to 18 ns uniform,
16.5 ns skew, and 15.5 ns at the extremes. It does not meet the 18 ns decoder evaluation of
B.1.4.2, which is informative; see [eth_10baset.md](eth_10baset.md#clock-recovery-margin).

## Board requirements

These are outside the ASIC but the design depends on them. All are proposed, none built.

- **Transmit buffer.** The pins cannot be assumed to drive 2.2 to 2.8 V into a 100 Ω load through
  a transformer; that needs about 25 mA. A buffer (for example a 74LVC-family gate pair) drives
  the transformer through series resistors. Drive strength of the Tiny Tapeout IHP pads is not
  checked.
- **Receive comparator.** A fast comparator across RD+ and RD− with a small positive offset and
  hysteresis, so that 0 V idle reads as a steady 0 and the 300 mV squelch is approximated.
  Comparator delay variation adds to the jitter budget.
- **Waveform.** A two-level digital driver will not meet the pre-equalized template of
  Figure 14-10. Other projects report that switches accept such a signal; that is not verified.
- **Polarity.** RD+ must reach the comparator's positive input. There is no automatic polarity
  correction.
- **Demo board.** The DIP switches on `ui_in` must be off.

## Integration

Today `project.v` is a scaffold that uses every pin for direct SRAM access; the SPI loader and
bootloader are not yet connected at the top level. Ethernet needs its pins in a mode of their own.
The project owner chose the second option below on 2026-12-09:

- **A mode pin**, for example `ui_in[6]`: high gives the Ethernet pins to Ethernet, low keeps the
  scaffold. Simple and testable now; costs one input.
- **The run mode of ADR-004**, entered by an SPI command or a mode pin. Not yet implemented, so
  Ethernet would wait for it.

Either way, the Ethernet blocks are built and tested as one subsystem, `eth_10baset`, with its own
testbench, before they are connected to the top level.

## Area estimate

Estimate, not synthesized. Flip-flop counts are from the block descriptions above.

| Block | Flip-flops |
|---|---:|
| `eth_timebase` | 20 |
| `eth_tx` | 45 |
| `crc_unit` × 2 | 64 |
| `eth_rx_cdr` | 30 |
| `eth_rx` | 30 |
| FIFOs × 2 (8 × 9 bits plus pointers) | 160 |
| Host bus interfaces | 25 |
| `eth_link` | 35 |
| `eth_autoneg` | 150 |
| **Total** | **about 560** |

Assuming about 50 µm² per flip-flop and as much again for logic (assumption, not measured for
IHP sg13g2), that is about 56,000 µm², roughly 10% of the 8x4 tile area of about 577,000 µm².

## Verification plan (Phase 3)

One testbench per module, `<module>_tb.sv`, smallest first:

1. `crc_unit_tb`: width 32 with Ethernet test vectors and the `0xC704DD7B` residue; existing
   tests unchanged.
2. `eth_timebase_tb`: tick periods.
3. `eth_tx_tb`: preamble, SFD, LSB-first data, padding to 60 bytes, FCS against a reference, end
   of frame, gap, underrun, too-long frame, link pulse placement.
4. `eth_rx_cdr_tb`: lock on preamble, decode at ±100 ppm (+40 ppm testbench offset) and ±13.5 ns
   jitter, end of carrier, link pulse not decoded.
5. `eth_rx_tb`: good frame, bad FCS, short frame, long frame, partial byte, overflow.
6. FIFO and host bus testbenches: full, empty, back-to-back strobes at minimum spacing.
7. `eth_link_tb`: pulse interval, link pass after 3 pulses, link fail after 100 ms of silence.
8. `eth_autoneg_tb`: against a partner model that sends FLPs (full duplex result), a partner that
   sends only NLPs (half duplex), a partner with no common ability, and link loss.
9. `eth_10baset_tb`: transmit looped into receive, and full duplex with both directions at once.

Long timers (1300 ms) would make simulation slow; testbenches shorten them through parameters.
As built, no test runs the real values (see open decisions).

Results will be reported as simulation results only.

## Open decisions

Decided by the project owner on 2026-12-09:

1. Ethernet mode is entered through the run mode of ADR-004; integration into `project.v` waits
   for it.
2. Start-of-idle hold: 300 ns. Still not checked against Figure 14-11, which could not be
   extracted from the PDF.
3. Half-duplex fallback: kept (defer and abort, host retries).
4. FIFO depth: 8 bytes each way.

Still open:

1. The link pulse template (Figure 14-13) and the transmit waveform need the board design.
2. The long Clause 28 timers have not been simulated at their real values (1300 ms is about 78
   million cycles); testbenches shorten them.
