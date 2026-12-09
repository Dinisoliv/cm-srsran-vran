# 5G link problems: srsUE tx_gain over ZMQ, and ogstun drops (T10)

The first 5G baseline gave ~9 Mbps TCP uplink, half of 4G's ~19.6 Mbps on the same PC. The cause was the UE's transmit gain, not the radio stack or the CPU.

## Symptom

gNB metrics (`metrics: autostart_stdout_metrics: true` in `config/5g/gnb.yaml`, table in `/tmp/srsran-5g/gnb.out`) during a TCP uplink test with `tx_gain = 50`:

| Column | Value | Meaning |
|---|---|---|
| `bsr` | 700k | The UE always had data queued: not a buffer-report problem |
| `ok` / `nok` | ~1000 / ~0 per s | Every uplink slot used, almost no decoding errors |
| `pusch` | 0.6 dB | Uplink SINR seen by the gNB: very low for a channel with no noise |
| `rsrp` | `ovl` | Uplink received at or above full scale (RSRP ≥ 0 dBFS) |
| `mcs` | 7 | Link adaptation follows the SINR, so the MCS stays low: ~14 Mbps at MAC |

## Cause

With ZMQ the "radio" is just sample values on a TCP socket:

- **srsUE applies `tx_gain`:** it multiplies every transmitted sample by 10^(gain/20). At 50 dB that is ×316 (`srsRAN_4G/lib/src/phy/rf/rf_zmq_imp.c`).
- **The gNB's ZMQ radio ignores gains:** `set_rx_gain()` and `set_tx_gain()` do nothing (`srsRAN_Project/lib/radio/zmq/radio_session_zmq_impl.cpp`), so `rx_gain` in `gnb.yaml` cannot compensate.

The uplink arrives far above full scale and is distorted, which shows up as low SINR. The downlink is not affected: the gNB transmits at a normal level (CQI 15, MCS 28).

srsUE ignores `tx_gain` values of 0 or below and uses `rx_gain` instead (`srsRAN_4G/lib/src/radio/radio.cc`), so 1 is the lowest real setting.

## Test

For each `tx_gain`: start gNB and srsUE, 15 s TCP uplink with iperf3, median of the gNB metrics while the UE was backlogged. Same PC (i7-1355U, 12 threads, no VM).

| `tx_gain` (dB) | `rsrp` (dBFS) | PUSCH SINR (dB) | UL MCS | UL MAC rate (Mbps) | TCP UL (Mbps) |
|---|---|---|---|---|---|
| 50 | ovl | 0.6 | 7 | 14.0 | 8.6 |
| 20 | ovl | 3.7 | 11 | 19.4 | 11.5 |
| 10 | ovl | 12.0 | 15 | 30.9 | 20.6 |
| 5 | -0.6 | 26.1 | 28 | 75.4 | 44.3 |
| 1 | -4.5 | 42.6 | 28 | 75.4 | 45.2 |

Each 10 dB less gain raises the SINR by roughly 10 dB until the signal drops below full scale. From 5 dB down, the MCS is at its maximum (28) and the uplink is no longer limited by the signal. CPU use was similar in all runs (gNB ~200%, srsUE ~85–105% of one core, spread over several threads), so the CPU was not the limit.

## Fix

`tx_gain = 1` in `config/5g/ue.conf`: 4.5 dB below full scale, the highest SINR, and MCS 28.

## Baseline after the fix

`SERVER_IP=10.45.0.1 ./scripts/measure.sh 5g`, run [`results/5g/20261204-154132`](../results/5g/20261204-154132/summary.csv): 100 pings, 3 × 20 s TCP each way. 4G on the same PC for reference ([`results/4g/20261202-172419`](../results/4g/20261202-172419/summary.csv)).

| | 4G (10 MHz, srsEPC) | 5G before fix (`tx_gain = 50`) | 5G after fix (`tx_gain = 1`) |
|---|---|---|---|
| Ping avg (min–max) | 31.8 ms (19.0–43.3) | 30.1 ms (19.8–40.3) | 29.7 ms (19.3–46.7) |
| TCP downlink | 31.7 Mbps | 48.3 Mbps | 50.7 Mbps |
| TCP uplink | 19.6 Mbps | 9.2 Mbps | **47.8 Mbps** |

The uplink went up ~5×. These are results of this setup (cell bandwidth, srsUE, ZMQ, one PC), not of 4G vs 5G in general.

## Downlink retransmits: the `ogstun` queue

The 5G downlink had ~1000 TCP retransmits per 20 s run (against ~25 on 4G), with no radio errors (`nok` 0, CQI 15, MCS 28). The packets are dropped on `ogstun`, the interface between the host and the Open5GS UPF, before they reach the radio.

`ogstun` has a 500-packet transmit queue (`qlen 500`). During TCP bursts it fills up faster than the UPF reads it, and the kernel drops the extra packets: `tx_dropped` in `ip -s link show ogstun` rises while the `fq_codel` queue itself reports no drops.

Test: one 20 s TCP downlink run (`sudo ip netns exec ue1 iperf3 -c 10.45.0.1 -R -t 20`) with each queue size, counting new `tx_dropped` on `ogstun`.

| `ogstun` txqueuelen | New `ogstun` drops | TCP retransmits (`Retr`) | TCP downlink |
|---|---|---|---|
| 500 (default) | 1013 | 1013 | 50.3 Mbps |
| 5000 | 0 | 0 | 49.9 Mbps |

Every retransmit was one of these drops. A bigger queue (`sudo ip link set ogstun txqueuelen 5000`) removes them, but the throughput stays the same: the radio link is the limit, and TCP recovered from the drops without slowing down. `scripts/start_5g.sh` sets the queue to 5000 (`OGSTUN_QLEN` to change it), so later 5G runs have no retransmits from this; runs before that change, such as the baseline above, have ~1000.

## Still open

- **TCP gets ~45 Mbps out of a ~75 Mbps MAC rate.** The UE keeps reporting a full buffer, so the gNB grants every slot at MCS 28. The gap may be MAC padding (the MAC rate counts the whole grant) or TCP itself (RTT rose to ~60 ms under load). Not tested further.
- **4G may have the same effect.** `config/4g/ue.conf` and `enb.conf` also use high gains with ZMQ; 4G uplink uses 16-QAM at most (no 64-QAM in `sib.conf`), so it was not investigated.
