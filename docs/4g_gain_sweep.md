# 4G gain sweep: the ZMQ gains do not limit 4G (T24)

After the 5G uplink turned out to be limited by srsUE's `tx_gain` (`docs/5g_uplink_gain.md`), we checked whether 4G has the same problem. `config/4g` uses high gains: `tx_gain = 80` on the UE and the eNB, `rx_gain = 40` on the eNB. With ZMQ, srsRAN 4G multiplies the samples by both (`srsRAN_4G/lib/src/phy/rf/rf_zmq_imp.c`).

## Test

`./scripts/gain_sweep_4g.sh`: for each gain, start 4G with the eNB and UE `tx_gain` both set to it, then 50 pings and 2 × 15 s TCP each way (`measure.sh`). The radio metrics are medians from the eNB's JSON report (`--expert.report_json_enable`) while data was flowing. Same PC as the other baselines (i7-1355U, no VM), 10 MHz cell.

Run [`results/4g_gain_sweep/20261209-164731`](../results/4g_gain_sweep/20261209-164731/summary.csv):

| `tx_gain` (dB) | UL PUSCH RSSI (dB) | UL SNR (dB) | UL MCS | UL MAC (Mbps) | TCP UL (Mbps) | DL CQI | DL MCS | DL MAC (Mbps) | TCP DL (Mbps) |
|---|---|---|---|---|---|---|---|---|---|
| 80 | 73.9 | 109.0 | 23.1 | 22.5 | 19.3 | 15 | 28 | 36.6 | 31.5 |
| 50 | 44.0 | 109.0 | 23.1 | 22.5 | 19.7 | 15 | 28 | 36.6 | 32.3 |
| 30 | 23.9 | 109.0 | 23.1 | 22.5 | 19.3 | 15 | 28 | 36.6 | 31.1 |
| 10 | 4.0 | 108.9 | 23.1 | 22.5 | 19.1 | 15 | 28 | 36.6 | 31.7 |
| 1 | -5.1 | 108.9 | 23.1 | 22.5 | 19.2 | 15 | 28 | 36.6 | 31.6 |

## Result

The gain changes the received level (RSSI follows it dB for dB) and nothing else. SNR, MCS, MAC rate, and TCP rate are the same at every gain, within run-to-run noise.

The reason is that srsRAN 4G passes the samples as floating-point numbers end to end, so a large value is not clipped or distorted. The SNR of ~109 dB is what a channel with no noise looks like. The srsRAN Project gNB, by contrast, flags the 5G uplink as overloaded (`ovl`) at high gain and its SINR drops.

Both directions are already at the cell's limit: DL at CQI 15 / MCS 28 (36.6 Mbps at MAC), UL at the highest MCS without 64-QAM (22.5 Mbps at MAC). So the 4G baselines are not hurt by the gains, and `config/4g` stays as it is. The 4G uplink is limited by 64-QAM being off in `sib.conf` (T15).
