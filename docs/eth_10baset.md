# eth_10baset

Status: RTL and simulation only. Not connected to `project.v`: integration waits for the run mode
of ADR-004. Not synthesized, so area and timing are estimates from [ethernet.md](ethernet.md).

`src/eth_10baset.sv` is a 10BASE-T Ethernet interface: Manchester transmit and receive, clock
recovery, link integrity (IEEE 802.3 Clause 14), auto-negotiation (Clause 28, base page only),
and a dibit host bus to the RP2350 with an 8-byte FIFO in each direction. The design note, with
the standard values and the reasons for each choice, is [ethernet.md](ethernet.md). This
document describes the RTL as built.

All blocks run on `clk` at 60 MHz: one bit time (100 ns) is 6 cycles. Reset is synchronous and
active low on every block.

## Blocks

| Module | Function |
|---|---|
| `eth_10baset` | Top level of the subsystem; connects the blocks below |
| `eth_timebase` | 1 µs and 1 ms tick pulses for the link timers |
| `eth_tx_bus` | Host bus, host to chip: dibits to bytes, into the TX FIFO |
| `byte_fifo` | First-word fall-through FIFO, 8 entries of 9 bits; one for each direction |
| `eth_tx` | Transmitter: preamble, SFD, data, padding, FCS, start of idle, gap, link pulses |
| `eth_rx_cdr` | Receive clock recovery and Manchester decoding; reports carrier and link pulses |
| `eth_rx` | Frame decoder: SFD search, bytes into the RX FIFO, FCS and size status |
| `eth_rx_bus` | Host bus, chip to host: bytes from the RX FIFO as strobed dibits |
| `eth_link` | Clause 14 link integrity: sends link pulses and decides link pass or fail |
| `eth_autoneg` | Clause 28 auto-negotiation and parallel detection |
| `crc_unit` | CRC-32, one instance in `eth_tx` and one in `eth_rx`; see [crc_unit.md](crc_unit.md) |
| `sync_2ff` | Two-flip-flop synchronizer for each asynchronous input |

## eth_10baset

### Parameters

| Parameter | Default | Function |
|---|---|---|
| `CYCLES_PER_US` | 60 | `clk` cycles per microsecond. Testbenches lower it to run the link timers faster |
| `BREAK_LINK_MS` | 1300 | Clause 28 `break_link_timer` |
| `AUTONEG_WAIT_MS` | 750 | Clause 28 `autoneg_wait_timer` |
| `LINK_FAIL_INHIBIT_MS` | 875 | Clause 28 `link_fail_inhibit_timer` |

### Signals

| Port | Direction | Width | Function |
|---|---|---|---|
| `clk` | in | 1 | 60 MHz clock |
| `rst_n` | in | 1 | Synchronous active-low reset. Restarts auto-negotiation |
| `rd` | in | 1 | Receive comparator output: 1 for a positive differential level, 0 for negative or idle. Asynchronous |
| `td_p`, `td_n` | out | 1 each | Transmit pins. During a frame `td_n` = ~`td_p`; idle both 0; a link pulse is `td_p` high for 6 cycles |
| `tx_data` | in | 2 | Host to chip dibit. Asynchronous |
| `tx_strobe` | in | 1 | Each edge, rising or falling, sends the dibit on `tx_data`. Asynchronous |
| `tx_last` | in | 1 | High with the last dibit of a frame. Asynchronous |
| `tx_ready` | out | 1 | High when the TX FIFO has room for at least 2 more bytes |
| `rx_data` | out | 2 | Chip to host dibit |
| `rx_strobe` | out | 1 | Toggles one cycle after `rx_data` and `rx_last` change |
| `rx_last` | out | 1 | High with the status dibit that ends a received frame |
| `link_up` | out | 1 | High when auto-negotiation or parallel detection has brought the link up |
| `full_duplex` | out | 1 | Negotiated mode; valid while `link_up` is high |
| `tx_error` | out | 1 | Set when a frame is aborted (FIFO underrun, too long, or collision); cleared when the next frame starts |

### Host bus

Transmit: the host sets `tx_data` and `tx_last`, then toggles `tx_strobe` at least 2 cycles
later, with at least 4 cycles between strobe edges. Dibits are packed least significant first,
four to a byte. The host sends the frame from the Destination Address to the end of the data;
the chip adds the preamble, SFD, padding to 60 bytes, and FCS. A frame starts on the line once 4
bytes are queued or a whole frame is queued, so the host must keep up with the line (one byte
every 800 ns) once it starts; `tx_ready` low tells it to wait. A frame that runs out of bytes
before `tx_last` is ended with a wrong FCS and sets `tx_error`.

Receive: the chip sends every byte from the Destination Address through the FCS as four dibits,
one every 12 cycles, then one status dibit with `rx_last` high: bit 0 is 1 when the FCS is
correct, bit 1 is 1 when the size is valid (64 to 1518 octets, whole octets, no FIFO overflow).
There is no backpressure; the host must sample every strobe edge.

## eth_timebase

| Port | Direction | Width | Function |
|---|---|---|---|
| `tick_us` | out | 1 | One-cycle pulse every `CYCLES_PER_US` cycles |
| `tick_ms` | out | 1 | One-cycle pulse every `US_PER_MS` (1000) microsecond ticks, on a `tick_us` cycle |

## byte_fifo

Parameters `WIDTH` (9) and `DEPTH` (8). Storage is flip-flops without reset; pointers reset.

| Port | Direction | Width | Function |
|---|---|---|---|
| `write_en`, `write_data` | in | 1, `WIDTH` | Write an entry. A write while full is dropped |
| `read_en` | in | 1 | Remove the oldest entry. A read while empty is ignored |
| `read_data` | out | `WIDTH` | The oldest entry, valid while not empty |
| `empty`, `full` | out | 1 each | FIFO state |
| `level` | out | `$clog2(DEPTH) + 1` | Number of entries |

## eth_tx_bus and eth_rx_bus

`eth_tx_bus` passes each host pin through its own `sync_2ff`, so a dibit set up before its strobe
edge arrives with it. It detects both strobe edges, samples the dibit one cycle after the edge,
and writes `{last, byte}` to the TX FIFO after the fourth dibit or a dibit with `tx_last`. Strobe
edges in the first 3 cycles after reset are ignored, while the synchronizers still show their
reset value.

`eth_rx_bus` reads `{is_status, byte}` entries from the RX FIFO. A data entry is sent as four
dibits and a status entry as one, each held for `DIBIT_CYCLES` (12) cycles: data changes at count
0 and the strobe toggles at count 1. One byte every 48 cycles is exactly the line rate.

## eth_tx

States: `IDLE`, `PULSE`, `HEADER` (56 preamble bits and the SFD), `DATA`, `FCS`, `GAP`.

| Port | Direction | Width | Function |
|---|---|---|---|
| `link_up`, `full_duplex` | in | 1 each | A frame starts only with `link_up` high |
| `carrier` | in | 1 | From `eth_rx_cdr`. In half duplex a frame waits for no carrier, and carrier during a frame aborts it |
| `fifo_empty`, `fifo_read_data`, `fifo_read` | | | TX FIFO read side, `{last, byte}` |
| `frame_available` | in | 1 | At least 4 bytes or one whole frame queued |
| `pulse_request` | in | 1 | Request one link pulse; held pending until `IDLE` |
| `frame_end` | out | 1 | One-cycle pulse after the last FCS bit; restarts the link pulse interval |
| `tx_error` | out | 1 | See the top level |

- Each bit is 6 cycles: 3 cycles of the complement of the bit, then 3 of the bit (IEEE 802.3
  7.3.1.1). The pins are registered.
- Data goes out least significant bit first. Frames shorter than 60 bytes are padded with zeros.
- The FCS is the complement of the CRC register, bit 31 first. An aborted frame (FIFO underrun,
  more than `MAX_DATA_BYTES` (1514) bytes, or a half-duplex collision) ends at the next byte or
  bit boundary with the register sent uncomplemented, so the receiver sees a wrong FCS.
- After the last bit `td_p` stays high for `END_HOLD_CYCLES` (18, 300 ns), then both pins are low.
  The next frame starts no sooner than `GAP_CYCLES` (576, 9.6 µs) after the last bit.
- A link pulse is `td_p` high for `PULSE_CYCLES` (6, 100 ns) with `td_n` low.

## eth_rx_cdr

| Port | Direction | Width | Function |
|---|---|---|---|
| `rd` | in | 1 | Receive comparator output, asynchronous |
| `bit_valid`, `bit_value` | out | 1 each | One decoded bit per bit time while carrier is on |
| `carrier` | out | 1 | High from the 4th mid-bit edge of a burst until the burst ends |
| `link_pulse` | out | 1 | One-cycle pulse when a burst of at most 3 edges ends: a link pulse or one FLP pulse |

Operation:

1. **Sampling.** `rd` is sampled on both edges of `clk`, through a falling-edge flip-flop and two
   `sync_2ff` with equal latency. Each cycle gives two samples 8.33 ns apart (a tick).
2. **Edges.** An edge is a change between consecutive rising-edge samples; the falling-edge sample
   tells which half of the cycle it was in, and its time is taken as the midpoint between the two
   samples around it. A pulse shorter than one tick is ignored.
3. **Phase.** The phase register counts 1/8-tick units with 6 more fraction bits: a bit time is
   96 units, phase 0 is the predicted mid-bit edge and phase 48 the predicted boundary.
4. **Acquisition.** The first 16 edges of a burst are all taken as mid-bit edges; in the
   preamble there are no others.
5. **Tracking.** After that, an edge within ±24 units (±3 ticks, ±25 ns) of phase 0 is a mid-bit
   edge, and any other edge a boundary edge, compared with phase 48. Every edge corrects the
   phase by its error times a gain that starts at 1 and halves at 2, 4, 8, 16, and 32 edges, down
   to 1/64. Using boundary edges as well as mid-bit edges cancels duty-cycle skew: rising and
   falling edges always alternate.
6. **Bits.** Each bit is the level at the first sample at or after phase 20 units, about a
   quarter bit after the mid-bit edge. A bit is released only when a mid-bit edge has been seen
   in it. One bit without an edge is held back and released with the next bit, so one missed edge
   loses nothing, and the bits sampled during the idle hold at the end of a frame are never
   released.
7. **End of burst.** A burst ends 14 cycles (2.33 bit times) after the last mid-bit edge. Edges
   in the next 24 cycles are ignored, so the end of the transmitter's idle hold does not start a
   new burst.

## eth_rx

| Port | Direction | Width | Function |
|---|---|---|---|
| `bit_valid`, `bit_value`, `carrier` | in | 1 each | From `eth_rx_cdr` |
| `fifo_level` | in | `$clog2(FIFO_DEPTH) + 1` | RX FIFO level |
| `fifo_write`, `fifo_write_data` | out | 1, 9 | RX FIFO write side, `{is_status, byte}` |
| `frame_start` | out | 1 | One-cycle pulse when an SFD is found |

- The SFD is two 1s in a row after an alternating run of at least 6 bits.
- Bytes are written only while the FIFO has more than one free entry, so the status entry always
  fits. A byte that does not fit sets the overflow flag. Writing stops at `MAX_BYTES` (1518).
- At the end of carrier the status entry `{1, 000000, size_ok, crc_ok}` is written. `crc_ok`:
  the CRC register equals the residue `0xC704DD7B`. `size_ok`: 64 to 1518 octets, whole octets,
  no overflow.

## eth_link

| Port | Direction | Width | Function |
|---|---|---|---|
| `tick_ms` | in | 1 | Millisecond tick |
| `link_pulse`, `frame_seen` | in | 1 each | Received link pulse; received frame (`frame_start`) |
| `restart` | in | 1 | Forces link fail; from `eth_autoneg` on entering `TRANSMIT_DISABLE` |
| `nlp_enable` | in | 1 | Send link pulses |
| `tx_frame_end` | in | 1 | Restarts the link pulse interval |
| `pulse_request` | out | 1 | One link pulse every `NLP_INTERVAL_MS` (16) while enabled |
| `link_pass` | out | 1 | Link integrity state |

- In link fail, a pulse less than `LINK_TEST_MIN_MS` (4) after the previous one restarts the
  count, so FLP bursts never count. A pulse more than `LINK_TEST_MAX_MS` (100) after the previous
  one starts a new count. `LC_MAX` (3) pulses, or one frame, give link pass.
- In link pass, `LINK_LOSS_MS` (100) with no pulse and no frame gives link fail.

## eth_autoneg

| Port | Direction | Width | Function |
|---|---|---|---|
| `tick_us`, `tick_ms` | in | 1 each | Timer ticks |
| `link_pulse`, `link_pass` | in | 1 each | From `eth_rx_cdr` and `eth_link` |
| `pulse_request` | out | 1 | One FLP pulse, to `eth_tx` |
| `link_restart`, `nlp_enable` | out | 1 each | To `eth_link` |
| `link_up`, `full_duplex` | out | 1 each | Result |

- Base page `BASE_PAGE` = `0x0061`: selector `00001`, A0 (10BASE-T), A1 (10BASE-T full duplex).
  Ack is bit 14.
- An FLP burst is 33 slots of 62.5 µs (`CYCLES_PER_US` × 125 / 2 cycles): clock pulses in even
  slots and data bit `Dk` in slot 2k + 1, `D0` first. Bursts start every `BURST_INTERVAL_MS`
  (14).
- Receive: after a clock pulse, a pulse 31 to 89 µs later is a data 1; a pulse later than 89 µs
  is the next clock pulse after a data 0; pulses closer than 15 µs are ignored; 175 µs without a
  pulse ends the burst. A burst with 16 data bits is a word. The last 3 words are kept.
- States as in [ethernet.md](ethernet.md#eth_autoneg-clause-28-auto-negotiation), with these
  details: `ABILITY_DETECT` goes to `LINK_STATUS_CHECK` when `link_pass` is high and no FLP
  burst (2 or more pulses) has arrived for `FLP_SILENCE_MS` (100); `ACK_DETECT` and the
  partner going quiet for `FLP_SILENCE_MS` go back to `TRANSMIT_DISABLE`; `COMPLETE_ACK` goes to
  `TRANSMIT_DISABLE` instead of `FLP_LINK_GOOD_CHECK` when there is no common ability.
- Link pulses are sent in `FLP_LINK_GOOD_CHECK`, `FLP_LINK_GOOD`, and `LINK_STATUS_CHECK`.

## Verification

All results are from simulation. Nothing is synthesized or tested in hardware.

| Testbench | Simulator | What it checks |
|---|---|---|
| `eth_timebase_tb` | Icarus | Tick periods, alignment, reset |
| `byte_fifo_tb` | Icarus | Fill, drop on full, order, ignore on empty, simultaneous read and write |
| `eth_tx_bus_tb` | Questa | Dibit packing, `tx_last`, minimum strobe spacing, partial byte, strobe high at reset |
| `eth_rx_bus_tb` | Questa | Dibit order, data stable at strobe edges, status dibit, line-rate spacing |
| `eth_tx_tb` | Questa | Line decoded against an independent CRC-32: frame, padding, gap, start of idle, underrun, too long, link pulses, half-duplex defer and collision, no frame without link |
| `eth_rx_cdr_tb` | Questa | Link partner model in real time: ±100 ppm (plus the testbench's +40 ppm), uniform jitter, duty-cycle skew, every edge at ±13.5 ns, runs of ones, the B.1.4.2 pulse train, end of carrier, link pulse |
| `eth_rx_tb` | Questa | Good frame, bad CRC, short frame, 1518 and 1519 octets, partial octet, shortened preamble, FIFO overflow, carrier without SFD |
| `eth_link_tb` | Questa | Link pass from pulses or a frame, missing link pulses, FLP bursts rejected, pulses too far apart, restart, pulse transmit and restart by frame end |
| `eth_autoneg_tb` | Icarus | Negotiation against full-duplex, half-duplex-only, legacy (link pulses only), and no-common-ability partners; words sent; missing link pulses |
| `eth_10baset_tb` | Questa | Two instances with 120 ppm clock difference and ±13.5 ns line jitter: negotiation, full-duplex traffic both ways, padding, bad CRC from underrun, link loss and recovery |

### Clock recovery margin

`eth_rx_cdr_tb` test 10 reports bit errors beyond the 13.5 ns limit of 14.3.1.3.1 without
checking them. Three frames of 4064 bits each, partner at +100 ppm:

| Jitter model | Error-free up to | Fails at |
|---|---|---|
| Uniform on every edge | 18 ns | 20 ns |
| Duty-cycle skew (rising late, falling early) | 16.5 ns | 17.5 ns |
| Every edge independently at −J or +J | 15.5 ns | 16.5 ns |

The informative decoder evaluation of B.1.4.2 uses 18 ns of skew on a 5 MHz pulse train. This
design does not meet it: with sampling every 8.33 ns, 18 ns of skew leaves less than half a tick
for the phase error. The normative 13.5 ns of 14.3.1.3.1 is met with 2 to 4.5 ns
to spare, depending on the model. Above about 16.7 ns of skew the high pulse in a run of ones
becomes shorter than one `clk` cycle and is filtered as a glitch.
