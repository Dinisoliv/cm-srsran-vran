# Channel noise with GNU Radio (T17)

Without noise the ZMQ link is perfect: 4G sees an uplink SNR of ~109 dB, 5G a PUSCH SINR of ~43 dB, and the MCS is always at its maximum. T17 puts GNU Radio in the middle of the 5G link and adds white Gaussian noise, so we can see what the network does when the channel gets worse: link adaptation, HARQ errors, and where the link breaks.

## How the noise is added

The cell and the UE exchange I/Q samples over ZMQ. [`gnuradio/noise_channel.grc`](../gnuradio/noise_channel.grc) sits in between and, for every sample, outputs `signal + noise`, separately for each direction:

```
gNB tx :2000 ──► + DL noise ──► :2100 UE rx (netns ue1)
gNB rx :2001 ◄── + UL noise ◄── :2101 UE tx
```

- The noise is **additive white Gaussian noise** (AWGN): independent Gaussian I and Q values for each sample, so its power is spread evenly across the band. It stands for thermal noise and interference, i.e. a UE further from the cell. There is no fading, multipath or Doppler.
- The noise level is a **power in dB relative to full scale** (amplitude 1). It can be changed while the network runs, over XML-RPC: `./scripts/noise.sh dl -25`.
- Once per second the flowgraph prints the signal power, the noise power, their ratio (**SNR**, over the whole 11.52 MHz band) and the sample rate it passes.

| Signal power (dB full scale) | Idle | During a TCP transfer |
|---|---|---|
| Downlink (gNB) | −30.7 | −12.9 |
| Uplink (UE) | −26.1 | −9.0 |

So noise at −25 dB is SNR 12 dB in a loaded downlink. The SINR the gNB measures on the uplink is ~1.3 dB higher than our SNR, because the signal occupies 52 PRB (9.4 MHz) of the 11.52 MHz band and the noise outside it is filtered out.

## Making GNU Radio keep up

ZMQ in srsRAN is lock-step: a radio sends samples only when the other side asks for them. If GNU Radio is slow, the whole network runs slower than real time, and ping and throughput get worse for reasons that have nothing to do with the radio.

| Attempt | Sample rate | Result |
|---|---|---|
| 4G, 10 MHz (23.04 Msps), Python power meters | 4.8 of 23.04 Msps | ping 120 ms, TCP DL 6.6 Mbit/s (direct: ~30 ms, ~32 Mbit/s) |
| 5G, 10 MHz (11.52 Msps), Python power meters | 7.7 of 11.52 Msps | ping 38 ms, TCP DL 15.5 Mbit/s |
| 5G, 10 MHz, C++ power meters | **11.51 of 11.52 Msps** | ping 29.7 ms, TCP DL 22.6 Mbit/s (T15 direct: 27.2 ms, 26.7 Mbit/s) |

Two changes made it real time: GNU Radio's *Fast Noise Source* (a pool of precomputed Gaussian values; the plain *Noise Source* only makes ~16 Msps here), and measuring power with C++ blocks (`|x|²` → sum → probe, read by a thread once per second) instead of a Python block on the sample stream. T17 uses 5G at 10 MHz (`gnb_multi_ue.yaml`, as in the 2-UE setup), which needs half the samples of 20 MHz. 4G through GNU Radio stays too slow.

**With noise the link slows down again.** At low SNR the LDPC decoders need many more iterations per block, every slot takes longer, and over lock-step ZMQ the whole network's clock slows with it: the uplink sweep ran at ~4–5 Msps (under half of real time). It also sometimes stalls at ~0.1 Msps for tens of seconds, with or without noise (see the scripted sweep). A real radio would drop samples instead. So under noise, **iperf3 and ping (wall-clock) are not valid**; the results below use the gNB's metrics, which count per 1000 radio slots: MCS, HARQ errors (BLER), MAC bitrate, and the uplink SINR.

## Results

Manual sweeps on 10 Dec 2026 (TCP transfer in the direction under test; noise raised every 8 s; one gNB metrics line per level). Raw output: [`results/t17_noise/manual_20261210/`](../results/t17_noise/manual_20261210/).

### Downlink

The UE reports the downlink quality as a CQI; the gNB picks the MCS from it, corrected by HARQ feedback (outer-loop link adaptation, OLLA).

| DL noise (dB) | SNR (dB) | MCS, OLLA cap 4 (default) | BLER | MAC DL (Mbit/s) | MCS, OLLA cap 15 | BLER | MAC DL (Mbit/s) |
|---|---|---|---|---|---|---|---|
| −35 | 22 | 28 | 0% | 29 | 28 | 0% | 29 |
| −30 | 17 | 24 | 0% | 24 | 24 | 0% | 25 |
| −25 | 12 | 20 | 1% | 18 | 20 | 2% | 17 |
| −22 | 9 | 20 | **50%** | 7.9 | 18 | 1% | 14 |
| −19 | 6 | 20 | **66%** | 4.9 | 13 (16-QAM) | 1% | 10 |
| −16 | 3 | link lost (RRC Release) | | | 0 (QPSK) | 36% | 0.8 |
| −13 | −1 | | | | srsUE crashed | | |

MCS 28 (64-QAM, little error correction) still decodes at 22 dB; below that the MCS falls with the SNR and the throughput with it.

**srsUE reports CQI 15 whatever the noise.** It reported 14 once, at 3 dB. So the gNB can only lower the downlink MCS through OLLA: each NACK moves its own estimate down. In the srsRAN Project scheduler OLLA may take at most 4 CQI steps off the reported value (`olla_max_cqi_offset = 4`), which is CQI 11, about MCS 20. Below ~9 dB SNR MCS 20 is too high, the gNB cannot go lower, half or more of the blocks fail, and at 3 dB the gNB releases the UE. With the cap raised to 15 (`GNB_ARGS="cell_cfg pdsch --olla_max_cqi_offset 15"`) link adaptation can use the whole MCS range: the BLER stays at 0–2% down to 6 dB and throughput falls gradually instead of collapsing (2× the throughput at 6 dB).

**At 3 dB the control channel fails first.** The data channel can fall back to MCS 0, but the PDCCH, which carries the grants, is not adapted. At 3 dB the uplink also failed (50% of blocks) although it had no noise: the uplink grants are sent on the noisy downlink, the UE missed them, and the gNB found nothing in the slots it had granted.

**srsUE crashed at about −1 dB** on an internal check in its 5G RLC acknowledged mode (`rlc_am_nr.cc:1776: Assertion Failure: Error: SO_start=688 > SO_end=546`): a retransmission request with an impossible byte range. It is a bug in srsUE's recovery under heavy loss, not something the network should do.

### Uplink

The gNB measures the uplink SINR itself (`pusch` column) and picks the uplink MCS from it.

| UL noise (dB) | SNR (dB) | gNB PUSCH SINR (dB) | UL MCS | BLER | MAC UL (Mbit/s) |
|---|---|---|---|---|---|
| none | – | 42.6 | 28 | 0% | 36 (T15, 10 MHz, without GNU Radio) |
| −25 | 16 | 28.0 (settling) | 25 | 4% | 28.7 |
| −20 | 11 | 12.5 | 14 | 0% | 13.6 |
| −15 | 6 | 7.4 | 10 | 1% | 9.3 |
| −12 | 3 | 4.4 | 7 | 0% | 6.5 |
| −9 | 0 | 1.3 | 4 | 1% | 3.8 |
| −6, −3 | −3, −6 | link nearly stalled (0.1 Msps), no new metrics | | | |
| 0 | −9 | −9.4 | 0 | 66% | 0.5 |

The uplink adapts much better than the downlink: the SINR the gNB measures follows our SNR, the MCS steps down at every level, the BLER stays at 0–1% down to 0 dB, and the UE stays connected even at −9 dB. The difference is the feedback: on the uplink the gNB measures the channel; on the downlink it has to trust the UE's CQI, which srsUE does not compute from the real channel.

### Scripted sweep

`noise_sweep_5g.sh` on 10 Dec 2026 (OLLA cap 15; 5 s settle, then gNB metrics averaged over 15 s per level). Raw output and `summary.csv`: [`results/t17_noise/20261210-135734/`](../results/t17_noise/20261210-135734/). Because the link runs at ~5 Msps under load, each level has only 4–9 metric lines.

| Dir | Noise (dB) | SNR (dB) | MCS | BLER | MAC (Mbit/s) | Manual run at the same SNR |
|---|---|---|---|---|---|---|
| DL | none | – | 28 | 0% | 29 | 28, 29 Mbit/s |
| DL | −35 | 22 | 28 | 0% | 29 | 28, 0%, 29 |
| DL | −30 | 17 | – (link stalled) | | | 24, 0%, 25 |
| DL | −27 | 14 | 23.5 | 1% | 22.8 | |
| DL | −24 | 11 | 17.7 | 1% | 14.8 | 20, 2%, 17 (12 dB) |
| DL | −21 | 8 | 15.5 | 1% | 12.8 | 18, 1%, 14 (9 dB) |
| DL | −18 | 5 | 1 (falling to 0) | 2.5% | 1.8 | 13, 1%, 10 (6 dB) |
| DL | −15 | 2 | 0 | 48% | 0.6 | 0, 36%, 0.8 (3 dB) |
| DL | −12 | −1 | 0 | 97% | 0.0 | srsUE crashed |
| UL | none, −25, −20 | – | – (link stalled) | | | |
| UL | −15 | 6 | 11 (SINR 7.4) | 1% | 9.5 | 10, 1%, 9.3 |
| UL | −12 | 3 | 7 (SINR 4.4) | 1% | 6.6 | 7, 0%, 6.5 |
| UL | −9 | 0 | 4 (SINR 1.3) | 1% | 3.9 | 4, 1%, 3.8 |
| UL | −6 | −3 | 0 (SINR −1.8) | 1% | 1.7 | stalled |
| UL | −3 | −6 | 0 (SINR −5.2) | 42% | 0.9 | stalled |
| UL | 0 | −9 | – (link stalled) | | | 0, 66%, 0.5 |

- **The uplink repeats the manual run almost exactly**, and this time also got the −3 and −6 dB points: MCS 0 at −3 dB with 1% BLER, and 42% BLER at −6 dB.
- **The downlink agrees down to ~8 dB** (MCS a couple of steps lower than in the manual run). At 5 dB it does not: OLLA took the MCS down to 0 although the BLER was only ~2.5%, and the uplink, which had no noise, started losing blocks (3–12%) too. That is the start of the 3 dB effect above: the UE begins to miss grants on the PDCCH. That the manual run held MCS 13 at 6 dB suggests the edge lies between 5 and 6 dB.
- The sweep did not crash srsUE at −1 dB this time; the link just carried nothing (97% BLER) until the end.
- **The link stalled with and without noise**: it ran at ~0.14 Msps for 30 s at DL −30 and for the first 2 minutes of the uplink run, with no noise at all, then recovered by itself. So the stalls are a ZMQ lock-step hiccup in this setup, not a noise effect. Those levels have no metrics.

## Summary

- Link adaptation works as the theory says: lower SNR → lower MCS (64-QAM → 16-QAM → QPSK, more error correction) → lower throughput, with the BLER kept low. In this 10 MHz cell: ~29 Mbit/s at 22 dB, ~10 Mbit/s at 6 dB, ~4 Mbit/s at 0 dB (uplink).
- How well it works depends on the feedback. The uplink, measured by the gNB, adapts cleanly to 0 dB. The downlink depends on the UE's CQI; srsUE's is stuck at 15, so the default gNB settings fail below ~9 dB and lose the UE at 3 dB.
- At very low SNR the control channel and srsUE's RLC are the weak points, not the data channel.
- These are results of this setup (srsUE, ZMQ, AWGN only): a commercial UE reports a real CQI, and real channels also fade.

## How to run

```bash
./scripts/start_5g_noise.sh                       # 5G 10 MHz through the noise channel, no noise yet
./scripts/noise.sh dl -25                         # SNR ~12 dB on a loaded downlink; `noise.sh` alone shows the SNR
./scripts/stop_5g.sh

./scripts/noise_sweep_5g.sh                       # both directions, ~8 min: results/t17_noise/<timestamp>/summary.csv
```

`start_5g_noise.sh` takes `GNB_ARGS` and `UE_ARGS` like `start_5g.sh`; `noise_sweep_5g.sh` raises the OLLA cap to 15 unless `GNB_ARGS` is set. In the sweep, use the gNB columns of `summary.csv`; `link_msps` shows how far below real time (11.52 Msps) the link ran at each level.
