# Radio parameter experiments: bandwidth and MCS (T15)

How throughput and latency change with the cell bandwidth and the MCS, on 4G and 5G, and a 4G vs. 5G comparison at the same bandwidth.

## Method

`./scripts/t15_experiments.sh` runs 13 settings one after another. Each run starts the network with one setting changed, then 50 pings and 2 × 15 s TCP each way (`measure.sh`), and stops it. Radio metrics are medians while the test in that direction was running: from the eNB's JSON report (4G) and the gNB's metrics table (5G).

Run [`results/t15/20261209-175506`](../results/t15/20261209-175506/summary.csv). Same PC as the baselines (i7-1355U, no VM). All other settings as in `config/4g` and `config/5g`; the `ogstun` queue is 5000 packets, so 5G has no downlink retransmits from it (`docs/5g_uplink_gain.md`).

| Setting | 4G | 5G |
|---|---|---|
| 5 MHz | 25 PRB | not possible with srsUE |
| 10 MHz | 50 PRB | 52 PRB, 11.52 MHz sample rate, CORESET#0 index 6 |
| 20 MHz | 100 PRB | 106 PRB (the baseline) |
| MCS cap | `--scheduler.pdsch_max_mcs` / `pusch_max_mcs` | `pdsch` / `pusch --max_ue_mcs` |

5G at 10 MHz needs two changes besides the bandwidth: CORESET#0 index 12 does not fit 10 MHz (the gNB accepts 0–2 and 6–9), and at 23.04 MHz srsUE finds the SSB but cannot decode the MIB (CRC errors), so both sides run at 11.52 MHz. 4G at 15 MHz is not possible over ZMQ here: its 15.36 MHz sample rate is not a whole fraction of the 23.04 MHz base rate.

## Bandwidth

| Run | TCP DL (Mbps) | TCP UL (Mbps) | DL MAC (Mbps) | UL MAC (Mbps) | DL / UL MCS | Ping avg (ms) |
|---|---|---|---|---|---|---|
| 4G 5 MHz | 15.4 | 8.5 | 18.1 | 9.9 | 28 / 23 | 31.1 |
| 4G 10 MHz | 32.3 | 19.3 | 36.6 | 22.5 | 28 / 23 | 30.0 |
| 4G 20 MHz | 64.1 | 43.6 | 75.1 | 50.0 | 28 / 24 | 32.4 |
| 5G 10 MHz | 26.7 | 32.6 | 29.0 | 36.2 | 28 / 28 | 27.2 |
| 5G 20 MHz | 49.9 | 46.5 | 59.0 | 75.4 | 28 / 28 | 30.0 |

- Throughput grows in proportion to the bandwidth: 4G doubles from 5 to 10 and from 10 to 20 MHz; 5G goes from 26.7 to 49.9 Mbps downlink.
- The MCS is at its maximum in every run: the ZMQ link has no noise (4G UL SNR ~109 dB, 5G PUSCH SINR 42.6 dB), so only the bandwidth limits throughput.
- 4G uplink MCS stays at 23–24 because 64-QAM is off for the uplink (see below).

## MCS cap (10 MHz)

| Max MCS | 4G TCP DL | 4G TCP UL | 5G TCP DL | 5G TCP UL |
|---|---|---|---|---|
| 28 (no cap) | 32.3 | 19.3 | 26.7 | 32.6 |
| 20 | 17.1 | 16.2 | 15.7 | 19.4 |
| 10 | 6.9 | 6.7 | 6.4 | 8.0 |
| 5 | 3.7 | 3.3 | 3.4 | 4.4 |

All in Mbps. The scheduler kept to each cap (median DL and UL MCS equal to the cap in every run). Throughput drops faster than the MCS number: MCS 20 is still 64-QAM but with more error-correction bits, MCS 10 is 16-QAM, and MCS 5 is QPSK. This is what a UE further from the cell would see; here the cap stands in for a worse channel, since the ZMQ link itself is perfect. The 4G uplink changes little from no cap to MCS 20 (19.3 to 16.2 Mbps) because, with 64-QAM off, it was already near MCS 23. At MCS 5, TCP retransmits rise (70–90 per run on 4G and ~64 on the 5G uplink) as queues fill at the low rate.

## 64-QAM uplink on 4G

`config/4g/sib.conf` has `enable_64_qam = false`, and srsUE only uses 64-QAM in the uplink as a category 5 UE. With both changed (a copy of `sib.conf` with it on, and `--rrc.ue_category=5`):

| 4G 10 MHz | UL MCS | UL MAC (Mbps) | TCP UL (Mbps) |
|---|---|---|---|
| 16-QAM (config/4g) | 23 | 22.5 | 19.3 |
| 64-QAM, category 5 | 28 | 32.2 | 27.7 |

The 4G uplink gains 44%. Downlink is unchanged (31.8 Mbps).

## 4G vs. 5G at the same bandwidth

| | 4G 10 MHz | 5G 10 MHz | 4G 20 MHz | 5G 20 MHz |
|---|---|---|---|---|
| TCP DL (Mbps) | 32.3 | 26.7 | 64.1 | 49.9 |
| TCP UL (Mbps) | 19.3 (27.7 with 64-QAM) | 32.6 | 43.6 (16-QAM) | 46.5 |
| Ping avg (ms) | 30.0 | 27.2 | 32.4 | 30.0 |

- **Downlink: 4G is ahead at the same bandwidth** (about 20–30% more TCP and MAC throughput), even though both run at MCS 28 with no errors. The 5G downlink MAC rate (59 Mbps at 20 MHz) is also lower than the 5G uplink's (75 Mbps). A likely reason is the srsUE setup: the gNB has to use the fallback DCI format 1_0 and the common search space (`gnb.yaml`), which limits the downlink configuration; more of each slot may go to control and reference signals. Not investigated further.
- **Uplink: 5G is ahead** of 4G as configured, and still ahead of 4G with 64-QAM at 10 MHz (32.6 against 27.7 Mbps).
- **Latency is the same (~27–32 ms) in every run**, whatever the bandwidth, MCS, or generation. It is set by the ZMQ radio and srsUE's timing, not by the radio settings, so it is not a 4G vs. 5G result.

These are results of this setup (ZMQ, srsUE, one PC), not of 4G vs. 5G in general: real 5G gains come from wider carriers, 256-QAM, MIMO, and shorter slots, which srsUE over ZMQ does not use here.

## 256-QAM on 5G: not possible with srsUE

The `5g_qam256` run failed at start-up: the gNB refuses the 256-QAM table because the downlink uses the fallback DCI format (`256QAM MCS table cannot be used for PDSCH with fallback DCI format in SearchSpace#2`). srsUE needs that fallback format, so 256-QAM cannot be tested with it.
