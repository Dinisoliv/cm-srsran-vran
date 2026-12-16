# Charts for the slides (T30)

`make_charts.py` reads the measurement results in `results/` and writes one PNG per chart to [`charts/`](charts/) (200 dpi, light background, sized for a 16:9 slide). Each chart prints its data source under the plot.

```bash
python3 analysis/make_charts.py                       # every chart
python3 analysis/make_charts.py voice_jitter t15_4g_vs_5g
ANALYSIS_REFS="origin/T29-free5gc" python3 analysis/make_charts.py   # also data from a branch not merged yet
```

Needs Python 3 with matplotlib and numpy. A chart whose data is not in the checkout is skipped with a message; `ANALYSIS_REFS` makes it read those files from the named git refs instead.

## Main slides

| Chart | Slide | Shows | Data |
|---|---|---|---|
| `t15_4g_vs_5g` | 4G vs 5G | TCP throughput at 5, 10 and 20 MHz: the bandwidth decides | `results/t15/` |
| `t15_5g_potential` | 4G vs 5G | Calculated peak rates (TBS formula, `analysis/tbs.py`): the measured 5G downlink, then each limit of srsUE removed, 4G like for like, and a real 100 MHz cell | `results/t15/`, TS 38.214 / 36.213 |
| `t13_latency_sr` | Latency | Ping with a 20 ms and a 5 ms scheduling-request period | `docs/radio_layers.md` (read by hand) |
| `t17_noise` | Link adaptation | MCS and throughput against SNR; downlink with OLLA cap 4 and 15 | `docs/t17_channel_noise.md` (tables from `results/t17_noise/`) |
| `t16_saturation` | Many UEs | Delivered vs offered rate and ping as UEs are added | `results/5g_saturation/equal/` |
| `t16_priority` | Many UEs | UE1 with ARP 1 keeps its rate and delay past saturation | `results/5g_saturation/` |
| `voice_jitter` | QoS | Voice jitter next to TCP, mean and min–max of 3 runs: 4G, 5G one flow, 256 KB RLC queue, 5QI 1 flow | `results/4g/20261213-151846`, `results/t34_voice_qos/`, `results/rlc_queue/` |
| `rlc_queue` | QoS | The gNB's RLC queue size against TCP throughput, ping under load, voice jitter and video loss (6.2 MB to 64 KB) | `results/rlc_queue/20261212-175431` |
| `t26_slices` | QoS | Two slices: slice 2 held at 5 Mbit/s, slice 1 gets the rest | `results/slices/` |
| `t25_edge_cloud` | Services | Page load and video start against added delay, 4G and 5G on one PC | `results/edge_cloud/*/20261213-*` |
| `t22_cu_du` | Open RAN | One gNB vs CU + DU: same service, more CPU | `results/cu_du_split/` |
| `t29_free5gc` | Two 5G cores | Open5GS vs free5GC: same data plane; signalling time cold (2 PCs) and warm | `results/5g/20261212-172429`, `results/5g_free5gc/`, `results/t29_signalling/ubuntu/` |
| `reproducibility` | Reproducibility | The same 4G baseline on four PCs (Mac VM, Ubuntu native, Ubuntu with the Docker setup, Fedora) and in powersave | `results/4g/` |

## Backup slides

| Chart | Shows | Data |
|---|---|---|
| `t35_soak` | Always-on network: ping per minute for both UEs over a 30-minute soak, with a UE killed on purpose and the watchdog's restart | `results/always_on/20261216-184001` |
| `t15_mcs_cap` | TCP throughput with the maximum MCS capped | `results/t15/` |
| `t20_web` | Page load and video start on 4G and 5G (the +0 ms point of `t25_edge_cloud`) | `results/web/` |
| `t18_cpu` | CPU per process: the software radio uses it, the core does not | `results/4g/20261210-111629`, `results/5g/20261210-112740` |
| `t10_uplink_gain` | 5G uplink SINR and throughput against srsUE's `tx_gain` | `docs/5g_uplink_gain.md` (read by hand) |
| `t21_qos_cap` | AMBR not enforced; `tc` on `ogstun` holds the cap | `results/5g_qos_cap/` |
| `t19_core_4g` | 4G on srsEPC and on Open5GS, same PC | `results/4g/20261207-183021`, `results/4g_open5gs/` |
| `t24_gain_sweep` | 4G throughput against the UE's `tx_gain`: flat | `results/4g_gain_sweep/` |

## Notes

- Three charts take their numbers from a doc, not a results file: T13 (ping read from the terminal), T17 (one gNB metrics line per noise level, with the stale lines after a link loss left out) and the T10 uplink-gain fix. The chart's source line says so.
- Runs from different PCs are compared on purpose in `reproducibility`. In `voice_jitter` only the RLC-queue bar comes from another PC (Fedora, T29); the other three are from one PC. Every other chart compares runs taken on one PC in one session.
- `voice_jitter`'s 4G run has 2 valid voice-with-TCP runs: the first one's iperf3 client lost its connection.
- `analysis/t29_signalling.py <pcap> <core> ...` times each registration in a core capture and writes the `summary.csv` that `t29_free5gc` reads. It needs tshark; the chart does not.
- Colours follow the entity: 4G blue and 5G orange everywhere; the other comparisons take the next colours of the same validated palette in a fixed order.

## Remarks for the slides

- **4G vs 5G (`t15_4g_vs_5g`).** The comparison is fair (same PC, bandwidth and MCS, no errors), but limited: it compares what this setup can do, not the two technologies. 5G's downlink is lower here because srsUE needs the fallback grant format (DCI 1_0, only the 96 RBs of CORESET#0 at 20 MHz) and the slot carries 3 DMRS symbols. With the full band and 1 DMRS symbol the TBS formula gives 84 Mbit/s, above 4G's 75 (docs/t15_radio_experiments.md). What makes real 5G faster cannot be used with srsUE over ZMQ: carriers wider than 20 MHz, 256-QAM, MIMO. Say this on the slide, not only when asked.
- `t15_5g_potential` shows this: the measured 5G rate, then each missing feature added with the TBS formula (TS 38.214), which reproduces T15's measured block exactly. Without srsUE's limits the 20 MHz 5G cell carries 84 Mbit/s on one layer against 4G's 75, and 168 against 150 on two. The bars after the first are calculated (hatched), and they are peaks, not real-world throughput.
