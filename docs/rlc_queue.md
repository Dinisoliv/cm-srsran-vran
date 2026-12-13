# The gNB's RLC queue and the jitter next to TCP

[T18](t18_udp_cpu_services.md) found that a voice stream next to a TCP download has ~28 ms of jitter on 5G, against ~0.4 ms on its own. It guessed that the cause was the 5000-packet `ogstun` queue in the core. [T29](t29_free5gc.md) disproved that: free5GC has no queue in its UPF, yet it shows the same jitter. This page shows where the queue really is: the gNB's **RLC transmit queue** for the UE's bearer. It also shows what limiting that queue does.

## Running it

```bash
./scripts/rlc_queue.sh                     # ~30 min: 6172672 (srsRAN's default), 1048576, 262144, 65536 bytes
./scripts/rlc_queue.sh 524288 131072       # other limits
```

The UE's only data bearer is 5QI 9 (RLC AM). srsRAN's default queue for it is 16384 SDUs or **6172672 bytes**: about 0.9 s of traffic at 53 Mbps. For each limit, the script starts the 5G network with a second gNB config file that holds a `qos:` entry for 5QI 9. The entry matches srsRAN's `configs/qos.yml` except for `queue-bytes`. The script then measures:

- **under load:** a 25 s TCP download, with 100 pings (0.2 s apart) running during it, and the gNB's `dl_bs` (bytes queued for the UE, from its console metrics) once a second;
- **measure.sh** with `TESTS="ping tcp mix"`: idle ping, 3 × 20 s TCP each way, and voice and video next to a TCP download.

The script does not change `gnb.yaml`; its file replaces `gnb.yaml`'s `qos:` list. `GNB_ARGS="-c <file>" ./scripts/start_5g.sh` applies one limit by hand; the script writes the file to `results/rlc_queue/<timestamp>/q<bytes>/qos.yaml`.

## Results

[`results/rlc_queue/20261212-175431`](../results/rlc_queue/20261212-175431/summary.csv), 12 Dec, reference PC (i7-12700H, Fedora 42, `throughput-performance`), Open5GS, 20 MHz cell, `config/5g` otherwise unchanged.

| RLC queue limit | 6.2 MB (default) | 1 MB | 256 KB | 64 KB |
|---|---|---|---|---|
| `dl_bs` during a TCP download, median (max) | 2920 kB (5150) | 730 kB (894) | 56 kB (106) | 0 kB (1) |
| Ping during the download, avg (max) | **461 ms** (813) | 122 ms (145) | **25 ms** (31) | 14 ms (23) |
| Ping idle, avg | 28.5 ms | 28.2 ms | 28.6 ms | 28.1 ms |
| TCP downlink, mean of 3 | 52.4 Mbps | 53.1 Mbps | 53.0 Mbps | **19.4 Mbps** |
| TCP uplink, mean of 3 | 62.1 Mbps | 64.3 Mbps | 66.1 Mbps | 66.0 Mbps |
| Voice next to TCP: jitter (runs) | **27.7 ms** (27.8, 27.6, 27.7) | 4.5 ms (5.3, 3.5, 4.5) | **3.8 ms** (4.0, 4.2, 3.2) | 1.1 ms |
| Video 5M next to TCP: jitter, loss | 11.7 ms, 0.03% | 2.6 ms, 0.37% | 2.7 ms, 0.69% | 1.3 ms, 6.1% |
| TCP next to voice, mean of 3 | 53.3 Mbps | 53.0 Mbps | 47.9 Mbps (52.8, 38.0, 52.8) | 19.5 Mbps |

Without a TCP download the voice jitter is 0.3–0.4 ms at every limit.

## What it means

- **The queue is in the gNB.** With the default limit, a TCP download fills the RLC queue to 3–5 MB. Ping through it takes 461 ms on average instead of 28 ms. Voice packets share the bearer, so they wait behind that data, and the wait changes as TCP's window grows and shrinks. That is the 28 ms of jitter. Limiting only this queue brings the voice jitter down from 27.7 to 3.8 ms, with the core, `ogstun` and everything else unchanged. Uplink TCP is not affected; the UE's own queue is a different one.
- **256 KB keeps the throughput and cuts the delay.** The link carries ~53 Mbps with a round trip of ~30 ms, so TCP needs about 200 KB in flight to keep it busy (the bandwidth-delay product). A 256 KB queue is about that much, and the TCP download stays at 53 Mbps. Ping during the download falls from 461 to 25 ms, and voice jitter falls 7×. Above that size the queue only adds delay. Below it, TCP cannot keep the link busy: at 64 KB the download falls to 19 Mbps.
- **The cost is drops.** A full RLC queue drops new SDUs. A small queue fills more often, and then it also drops UDP: 5 Mbps of video next to TCP loses 0.37% of its packets at 1 MB, 0.69% at 256 KB and 6.1% at 64 KB, against 0.03% at the default. Voice lost nothing at any limit. One of the three voice runs at 256 KB had a slower TCP download (38 Mbps); the other two ran at 52.8.
- **Ping under load is below the idle ping at 64 KB** (14 vs 28 ms). During a download the UE is scheduled in every slot, so a ping most likely does not wait for an uplink grant as it does on an idle link (not checked further).

A real network solves this with separate bearers: voice on its own 5QI (5QI 1, RLC UM, its own queue) instead of sharing a queue with downloads, and active queue management (AQM) in the gNB. srsUE here gets only the default bearer, so the queue size is the knob this setup can test.

## 256 KB is the default since 13 Dec

Since 13 Dec 2026, `config/5g/gnb.yaml`, `gnb_multi_ue.yaml`, `cu.yaml` and `du.yaml` end with a `qos:` block that sets 5QI 9's RLC queue to 262144 bytes. A `qos:` list replaces srsRAN's whole built-in list, so the block also holds, with srsRAN's default values, 5QI 7 (T26's slice-2 SIM, `SLICE2_5QI` in `config/5g/subscriber.env`) and 5QI 1 ([T34](t34_voice_qos.md)'s voice flow). A 5QI missing from the list cannot get a bearer, so a new test that uses another 5QI must add its entry from srsRAN's `configs/qos.yml`. `rlc_queue.sh` still works, because its own `qos:` file comes after `gnb.yaml` and replaces the list again. For the old behaviour, run `./scripts/rlc_queue.sh 6172672`, or `GNB_ARGS="-c results/rlc_queue/20261212-175431/q6172672/qos.yaml" ./scripts/start_5g.sh`.

The 5G baseline with the new default, [`results/5g/20261213-155750`](../results/5g/20261213-155750/summary.csv), against the last one with the old queue, [`results/5g/20261212-172429`](../results/5g/20261212-172429/summary.csv), on the same PC, both under `throughput-performance` (its `meta.txt` says `repo_commit=0828464`, but the working tree already had the `qos:` block):

| `measure.sh 5g` | 6.2 MB (12 Dec) | 256 KB (13 Dec) |
|---|---|---|
| Ping idle, avg | 29.4 ms | 28.5 ms |
| TCP downlink, mean of 3 | 53.4 Mbps | 53.3 Mbps |
| TCP uplink, mean of 3 | 67.0 Mbps | 66.3 Mbps |
| UDP 5/15/30 Mbps, both ways | no loss | no loss |
| Voice next to TCP: jitter (runs) | **27.8 ms** (28.2, 27.9, 27.4) | **3.7 ms** (4.0, 3.8, 3.1) |
| TCP next to voice, mean of 3 | 53.2 Mbps | 52.7 Mbps |
| Video 5M next to TCP: jitter, loss | 4.5 ms, 0.06% | 2.7 ms, **0.87%** |

So throughput and UDP alone do not change, the voice jitter next to TCP falls 7×, and video next to TCP loses about 0.9% of its packets instead of almost none.

**Results from before 13 Dec used the 6.2 MB queue.** That covers T10, T15, T16, T18, T22, T25, T26, T29 and T34 (its 28.4 ms "one QoS flow" voice jitter is this queue), and the 5G runs in `results/` up to `20261212-*`. Their throughput holds with 256 KB, but anything measured *under load* does not: ping and jitter during a TCP download, and UDP loss next to TCP. T30 and T31 should compare like with like: the 6.2 MB runs with each other, or the 13 Dec baseline against 4G.

**2 UEs:** `start_5g_multi_ue.sh` failed on the reference PC on 12 and 13 Dec (both UEs: RRC Connected, then "Scheduling request failed", then random access again), the same with the `gnb_multi_ue.yaml` from before the `qos:` block. The cause was the PC, not the block: its srsUE had been built without `srsran4g_nr_multi_ue.patch` (both UEs used preamble 0), and its Docker core had only the first SIM. After `build_srsran4g.sh` and `configure_open5gs_docker.sh`, both UEs get a PDU session with the new config. T34's 5QI 1 flow also works with it: voice jitter next to TCP 1.0 ms ([t34_voice_qos.md](t34_voice_qos.md)).
