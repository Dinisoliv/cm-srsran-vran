# A dedicated QoS flow for voice (T34)

T18 showed that a TCP download on the same UE delays a voice stream: all traffic shares one QoS flow (5QI 9) and one radio bearer, so voice packets wait behind TCP data in the gNB's queue. Here the voice stream gets its own 5G QoS flow with 5QI 1 (conversational voice). Downlink voice jitter next to the TCP download falls from 28.4 ms to 1.3 ms, while a video stream left in the default flow keeps its delay.

## How it works

| Step | Who | What |
|---|---|---|
| 1 | Open5GS (PCF, SMF) | A PCC rule in the subscriber's data: downlink UDP from the server's port 5203 (the voice stream; video uses 5201) → QoS flow 2, 5QI 1, GBR 128 kbit/s, ARP 2 |
| 2 | SMF → UPF | Packets that match the filter are marked QFI 2 in GTP-U; everything else stays in QFI 1 (5QI 9) |
| 3 | SMF → gNB (NGAP) | `PDUSessionResourceModifyRequest` adds QoS flow 2 right after the PDU session is set up |
| 4 | gNB | Gives QoS flow 2 its own radio bearer (DRB2, own RLC queue) and accepts it (`PDUSessionResourceModifyResponse`) |
| 5 | gNB scheduler | Serves DRB2 (5QI 1, priority level 20) before DRB1 (5QI 9, priority 90), so voice no longer waits behind TCP |

From the capture ([`results/t34_voice_qos/on/ngap.txt`](../results/t34_voice_qos/on/ngap.txt)):

```
qosFlowIdentifier: 2   fiveQI: 1   priorityLevelARP: 2
maximumFlowBitRateDL: 256000bits/s   guaranteedFlowBitRateDL: 128000bits/s
```

### srsUE needed a patch

Stock srsUE refuses any radio bearer that is not the session's default one ("Default DRB must be set", `rrc_nr.cc`), so the gNB's reconfiguration would fail. [`config/patches/srsran4g_nr_extra_drb.patch`](../config/patches/srsran4g_nr_extra_drb.patch) accepts a non-default DRB for the downlink: its packets reach the UE's interface like the default DRB's. The UE still sends all its uplink on the default DRB, because srsUE does not read the QoS rules (packet filters) the core sends. `build_srsran4g.sh` applies the patch; with no PCC rule the gNB never adds a second DRB, so other tests are unaffected.

srsUE also ignores the core's NAS *PDU Session Modification Command* (`Not handling NAS message type: PDU session modification command`). The data path works without it: the SMF updates the UPF and the gNB over N4 and NGAP, and the NAS message only tells the UE about the new flow.

## Results

5G, 20 MHz, this PC (Ubuntu 24.04, native Open5GS, power profile `balanced`), `measure.sh` mix test (`TESTS=mix REPS=3`): a UDP stream downlink alone, then the same stream inside a 20 s TCP download. Voice uses server port 5203, which the PCC rule matches; video uses 5201 and stays in the default flow, as a control. Means of 3 runs, (min–max). Raw: [`results/t34_voice_qos/`](../results/t34_voice_qos/) (`off/`, `on/`).

| Stream | Jitter alone, off / on | Next to TCP, one QoS flow (5QI 9) | Next to TCP, voice rule on | TCP download, off / on |
|---|---|---|---|---|
| Voice, 64 kbit/s (port 5203) | 0.38 / 0.42 ms | **28.4 ms** (27.1–29.2) | **1.3 ms** (1.2–1.5), in 5QI 1 | 51.4 / 49.2 Mbit/s |
| Video, 5 Mbit/s (port 5201) | 0.60 / 0.63 ms | 4.1 ms (2.0–7.9) | 2.8 ms (2.0–3.8), still in 5QI 9 | 46.8 / 43.2 Mbit/s |

No losses in any run.

- **Voice jitter next to the download drops 22×** (28.4 → 1.3 ms), to within 1 ms of its value alone, and the three runs do not overlap. With 28 ms of jitter a voice call needs a big playout buffer; with 1.3 ms it does not.
- **Only the voice flow is protected.** The video stream, which the rule does not match, still waits behind TCP: its jitter ranges overlap with and without the rule. The improvement comes from the separate QoS flow, not from a change in the network.
- **The download keeps its rate** (49–51 Mbit/s). Voice is 64 kbit/s, so serving it first costs TCP almost nothing.
- **The flow's bit rates are not enforced.** In a first run (`REPS=1`, 12 Dec), video shared the voice port and went into the 5QI 1 flow at 5 Mbit/s, far above its 256 kbit/s maximum. Like the AMBR in T21, the bit rates are signalled but neither the UPF nor the gNB limits them here.
- TCP got 27 Mbit/s in that first run and ~50 Mbit/s now. Throughput on this PC varies between days, so compare runs from the same session only (each table row is one session).

## With the 256 KB RLC queue (13 Dec)

The runs above used srsRAN's default 6.2 MB RLC queue for 5QI 9. `RLC_QUEUE=256k ./scripts/start_5g.sh` limits it to 256 KB ([rlc_queue.md](rlc_queue.md)). Its `qos:` list ([`config/5g/qos_rlc256k.yaml`](../config/5g/qos_rlc256k.yaml)) also keeps an entry for 5QI 1, because a `qos:` list replaces srsRAN's built-in one: without it this flow would get no bearer. Checked on the reference PC (i7-12700H, Fedora 42, Open5GS in Docker, `throughput-performance`), voice rule on, `REPS=3`, [`results/t34_voice_qos/on_q256k`](../results/t34_voice_qos/on_q256k/summary.csv). The gNB accepts QoS flow 2 (`PDUSessionResourceModifyResponse`, no failed flows). For comparison, the 13 Dec 5G baseline on the same PC has the same queue and no voice rule ([`results/5g/20261213-155750`](../results/5g/20261213-155750/summary.csv)):

| Next to the TCP download | 256 KB, one QoS flow | 256 KB, voice rule on |
|---|---|---|
| Voice jitter (runs) | 3.7 ms (4.0, 3.8, 3.1) | **1.0 ms** (1.1, 1.0, 0.9) |
| Video jitter, loss (video stays in 5QI 9) | 2.7 ms, 0.87% | 3.0 ms, 1.38% |
| TCP next to voice / video | 52.7 / 48.5 Mbit/s | 53.5 / 49.6 Mbit/s |

The two fixes add up. The smaller queue cuts the wait for everything in 5QI 9 (voice 28 → 3.7 ms), and the separate flow takes voice out of that queue (→ 1.0 ms, close to its 0.1–0.4 ms alone). Video still shares 5QI 9 with TCP, so it keeps the small queue's cost: about 1% loss.

## Limits

- Downlink only. Uplink voice would need srsUE to apply the core's QoS rules and pick DRB2 itself.
- The filter is on the server's port. A real network would match a voice application's SIP/RTP flows, set up by the IMS through the PCF.

## Reproduce

```bash
./scripts/build_srsran4g.sh                                   # once: srsUE with the extra-DRB patch
./scripts/start_5g.sh
SERVER_IP=10.45.0.1 TESTS=mix REPS=3 ./scripts/measure.sh 5g  # one QoS flow
./scripts/stop_5g.sh
./scripts/voice_qos.sh on && ./scripts/start_5g.sh            # voice in 5QI 1 (applies at registration)
SERVER_IP=10.45.0.1 TESTS=mix REPS=3 ./scripts/measure.sh 5g
./scripts/stop_5g.sh && ./scripts/voice_qos.sh off
```
