# 4G vs. 5G: comparison and conclusions (T31)

This page puts the 4G and 5G results of T10–T34 side by side and says what they show. They are results of **this setup**: srsRAN 4G (srsENB, srsEPC) and srsRAN Project (gNB) with Open5GS, srsUE as the UE for both, a ZMQ virtual radio on one PC. They are not results of 4G vs. 5G in general. Each row links to the doc that has the method and the raw runs; the charts are in [`analysis/charts/`](../analysis/charts/) (T30).

## What "fair" means here

- **Same PC, same session** for every 4G/5G pair, except where a row says otherwise. Runs from different PCs are only compared in the reproducibility chart.
- **Same bandwidth where it matters.** The default configs are not matched: 4G runs a 10 MHz cell (`n_prb = 50`), 5G a 20 MHz cell (106 PRB). T15 ran both at 10 and 20 MHz; the rows marked *matched* come from there. The other rows use the defaults and say so.
- **Same software UE.** srsUE is the UE for both, so its limits (below) apply to 5G only where 5G needs features srsUE lacks.
- **A perfect channel.** ZMQ carries samples without noise or fading, so both run at MCS 28 with no errors. Only 5G could be put through a noisy channel (T17): 4G through GNU Radio is too slow to run in real time.

## Comparison table

✓ marks the better of the two; "=" means within the run-to-run spread.

### Data plane

| Metric | 4G | 5G | Better | Source |
|---|---|---|---|---|
| TCP downlink, 10 MHz (*matched*) | 32.3 Mbit/s | 26.7 Mbit/s | 4G | [T15](t15_radio_experiments.md) |
| TCP downlink, 20 MHz (*matched*) | 64.1 Mbit/s | 49.9 Mbit/s | 4G | T15 |
| TCP uplink, 10 MHz (*matched*) | 19.3 (27.7 with 64-QAM) | 32.6 Mbit/s | 5G | T15 |
| TCP uplink, 20 MHz (*matched*) | 43.6 Mbit/s (16-QAM) | 46.5 Mbit/s | 5G | T15 |
| Peak downlink, 20 MHz, 1 layer, 64-QAM, **calculated** (TBS formula) | 75.4 Mbit/s | 84.0 Mbit/s (63.5 as srsUE runs it) | 5G | [`analysis/tbs.py`](../analysis/tbs.py), `t15_5g_potential` |
| Peak downlink, 20 MHz, 2 layers, 64-QAM, **calculated** | 149.8 Mbit/s | 168.0 Mbit/s | 5G | same |
| Ping, idle (*matched*) | 30.0 / 32.4 ms (10 / 20 MHz) | 27.2 / 30.0 ms | = | T15 |
| What sets the ping | SR period (20 ms here) + ~19.5 ms fixed | same: SR wait + ~19.5 ms | = | [T13](radio_layers.md) |
| UDP at 30 Mbit/s, uplink (defaults: 4G 10 MHz, 5G 20 MHz) | 20.4 delivered, 31% loss | 30.0, 0% loss | 5G (wider cell) | [T18](t18_udp_cpu_services.md) |
| Web page, 2.1 MB, 10 MHz (*matched*) | 756 ms | 788 ms | = | [T20](web_video.md) |
| Web page, same PC, defaults (4G 10, 5G 20 MHz), +0 / +100 ms added delay | 0.78 / 2.26 s | 0.56 / 2.00 s | 5G (wider cell); delay dominates both | [T25](edge_cloud.md) |

### Mixed traffic and QoS

| Metric | 4G | 5G | Better | Source |
|---|---|---|---|---|
| Voice (64 kbit/s) jitter next to a TCP download, default config (4G 10, 5G 20 MHz) | 10.1 ms | 28.4 ms | 4G | T18, [T34](t34_voice_qos.md), `voice_jitter` |
| … with a 256 KB RLC queue (`RLC_QUEUE=256k`) | not tried | 3.7 ms | — | [rlc_queue.md](rlc_queue.md) |
| … with voice in its own QoS flow (5QI 1) | not available (see below) | 1.3 ms; 1.0 ms with the 256 KB queue | 5G | T34 |
| Rate cap per subscriber (AMBR) | — | signalled but not enforced; held by `tc` on `ogstun` | — | [T21](5g_qos_cap.md) |
| Network slices | not in LTE | slice 2 held at 4.8 Mbit/s, slice 1 gets the rest (19.8) | 5G | [T26](5g_slices.md) |
| Priority between UEs past saturation | not tested | ARP 1 UE keeps 6.5 Mbit/s and 16 ms while others reach 1.1–3.7 s | — | [T16](5g_multi_ue.md) |

4G has dedicated bearers with a QCI too, but srsEPC cannot set one up from a policy, and on Open5GS (T19) we did not try. The 5G result needed a srsUE patch (the second DRB) and an Open5GS PCC rule.

### Control plane and failures

| Metric | 4G | 5G | Better | Source |
|---|---|---|---|---|
| Attach / registration, core side, first message to bearer set up (includes the radio round trips) | ~310 ms (srsEPC) | 323 ms (Open5GS), 465 ms (free5GC) | = (Open5GS) | [T11](4g_attach.md), [T29](t29_free5gc.md) |
| Time spent inside the core per registration | — | Open5GS 28–39 ms; free5GC 262 ms cold, 79 ms warm | — | T29 |
| Core architecture | one MME/HSS/SPGW process (srsEPC), Diameter to the HSS on Open5GS | ~10 functions over HTTP/2 SBI: 46 requests per registration on Open5GS (via an SCP), 71 on free5GC | — | [T12](5g_registration.md), T29 |
| Wrong K or OPc | UE: authentication failure #20 | same | = | [T23](failures.md) |
| SIM from another network | treated as unknown: HSS 5001, attach reject #8 | registration reject #95: the AMF fails to find the home network's AUSF, before any database lookup | 5G (rejects sooner) | T23 |
| Cell announces another network | S1 setup fails but the eNB keeps transmitting; UEs get RRC reject | NG setup fails; the gNB never comes up | 5G (fails cleanly) | T23 |
| Same core for both (Open5GS) vs. srsEPC | −1% DL, −3% UL, +2.5 ms ping | — | core does not matter | [T19](4g_open5gs.md) |

### Compute and deployment

| Metric | 4G | 5G | Better | Source |
|---|---|---|---|---|
| Base station CPU, TCP test (defaults: 4G 10, 5G 20 MHz) | eNB 61% of a core | gNB 178% | 4G | T18 |
| UE CPU, TCP test | srsUE 73% | srsUE 161% | 4G | T18 |
| Core CPU | srsEPC 3–4% | Open5GS UPF 2–6%, AMF/SMF ~0% | = | T18 |
| Split base station | not available | CU + DU over F1: same ping and throughput, +12% CPU (175 vs 157%) | 5G (option exists) | [T22](cu_du_split.md) |
| 6 UEs attached, 5 idle | not tested | machine CPU 19–23% → 50–54% | — | T16 |

## Conclusions

1. **Bandwidth decides throughput, not the generation.** Doubling the cell doubles TCP on both (4G 32 → 64, 5G 27 → 50 Mbit/s downlink). At the same bandwidth the two are within 30% of each other, and the order flips between downlink and uplink.
2. **5G's lower downlink here is srsUE's, not 5G's.** srsUE needs the fallback grant (DCI 1_0), which limits the PDSCH to the 96 PRB of CORESET#0 and 3 DMRS symbols. The TBS formula reproduces the measured block exactly (7941 bytes) and, without those two limits, gives 84 Mbit/s against 4G's 75 on one layer, and 168 against 150 on two. Those are calculated peaks, not measurements.
3. **What makes real 5G fast is outside this setup.** Wider carriers (100 MHz), 256-QAM and 4-layer MIMO take the same formula to ~2.4 Gbit/s. srsUE over ZMQ supports none of them, and a 100 MHz cell needs hardware acceleration and radios.
4. **Latency is the same, and it is set by scheduling, not by the generation.** Both sit at ~30 ms: ~19.5 ms of fixed ZMQ and processing time plus the wait for the next scheduling-request opportunity. A 5 ms SR period brings it to 23–24 ms. 5G's shorter slots (30 kHz and up) are not used here.
5. **5G's advantage in this setup is control, not speed.** Out of the box, 5G was worse for voice next to a download (28 ms jitter against 10 ms) because the gNB's 6.2 MB RLC queue fills up. 5G's tools fixed it: a QoS flow with 5QI 1 (1.3 ms), slices that hold one service to its share, ARP that protects one UE past saturation, and a CU/DU split. 4G has bearers with QCIs, but in this setup only 5G could do all of this from the core's policy.
6. **Software 5G costs about 3× the CPU.** The gNB uses 1.6–1.8 cores and srsUE about 2× its 4G load, and the cost follows the cell size more than the traffic. With the powersave profile, 4G alone lost two thirds of its throughput. In a virtual RAN, compute is the resource to plan for.
7. **The core is not the bottleneck, but it shapes signalling.** The data plane is the same on srsEPC, Open5GS (4G and 5G) and free5GC. The 5G service-based core sends 46–71 HTTP/2 requests per registration; how it finds and authorises its functions (SCP in Open5GS, NRF discovery and OAuth2 tokens in free5GC) makes the difference between 30 ms and 260 ms.

## What this setup cannot show

- Wider carriers, 256-QAM, MIMO, carrier aggregation and shorter slots (30 kHz numerology): srsUE over ZMQ does not support them.
- A real channel: fading, interference and mobility (handover). ZMQ is a perfect wire; T17's noise was 5G only and white Gaussian.
- Real UE behaviour: srsUE always reports CQI 15, cannot request a slice, and ignores the NAS QoS rules, so the 5QI 1 flow is downlink only.
- Scale: one PC, at most 6 UEs; base station and UE share the same CPU.
- 4G dedicated bearers were not tried, so the QoS comparison is "5G, tried and working" against "4G, not tried".

## Data caveats

- All 5G results under load use srsRAN's default RLC queue for 5QI 9 (6.2 MB). The 256 KB queue (`RLC_QUEUE=256k`) is an option, tested in `rlc_queue.md` and T34, and is not the default.
- Rows marked *matched* come from T15 (same PC, same session, 4G and 5G at the same bandwidth). The other rows use the default configs (4G 10 MHz, 5G 20 MHz) and are compared within one PC and session.
- Calculated rows are peaks from the TBS formula (TS 38.214 5.1.3.2, TS 36.213 Table 7.1.7.2.1-1), checked against T15's measured transport block. They are not throughput a TCP flow would see.
