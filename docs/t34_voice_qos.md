# A dedicated QoS flow for voice (T34)

T18 showed that a TCP download on the same UE delays a voice stream: all traffic shares one QoS flow (5QI 9) and one radio bearer, so voice packets wait behind TCP data in the gNB's queue. Here the voice stream gets its own 5G QoS flow with 5QI 1 (conversational voice). Downlink voice jitter next to the TCP download falls from 22.8 ms to 2.1 ms.

## How it works

| Step | Who | What |
|---|---|---|
| 1 | Open5GS (PCF, SMF) | A PCC rule in the subscriber's data: downlink UDP from the server's port 5201 → QoS flow 2, 5QI 1, GBR 128 kbit/s, ARP 2 |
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

5G, 20 MHz, this PC (Ubuntu 24.04, native Open5GS), `measure.sh` mix test (`TESTS=mix REPS=1`): a UDP stream downlink alone, then the same stream inside a 20 s TCP download. Raw: [`results/t34_voice_qos/`](../results/t34_voice_qos/) (`off/`, `on/`).

| Stream | Jitter alone | Jitter next to TCP, one QoS flow (5QI 9) | Jitter next to TCP, voice in 5QI 1 | TCP download |
|---|---|---|---|---|
| Voice, 64 kbit/s | 0.84 / 0.54 ms | **22.8 ms** | **2.1 ms** | 26.6 / 27.0 Mbit/s |
| Video, 5 Mbit/s | 0.98 / 0.95 ms | 1.9 ms | 1.3 ms | 24.0 / 22.3 Mbit/s |

No losses in any run.

- **Voice jitter next to the download drops 11×** (22.8 → 2.1 ms), back close to its value alone. With 28 ms of jitter a voice call needs a big playout buffer; with 2 ms it does not.
- **The download keeps its rate** (27 Mbit/s). Voice is 64 kbit/s, so serving it first costs TCP nothing.
- **The video stream uses the same port, so it also went into the 5QI 1 flow** at 5 Mbit/s, far above the 256 kbit/s maximum rate. Nothing enforced it: like the AMBR in T21, the flow's bit rates are signalled but neither the UPF nor the gNB limits them here.

## With the 256 KB RLC queue (13 Dec)

The runs above used srsRAN's default 6.2 MB RLC queue for 5QI 9. Since 13 Dec `config/5g` limits it to 256 KB ([rlc_queue.md](rlc_queue.md)), and its `qos:` list keeps a 5QI 1 entry so that this flow still gets a bearer: a `qos:` list replaces srsRAN's built-in one. Checked on the reference PC (Fedora 42, Open5GS in Docker), one run, voice in 5QI 1: the gNB accepts QoS flow 2 (`PDUSessionResourceModifyResponse`, no failed flows), and next to the TCP download voice jitter is 0.86 ms and video jitter 0.82 ms, with no loss and 53.6 / 49.4 Mbit/s TCP ([`results/t34_voice_qos/on_q256k`](../results/t34_voice_qos/on_q256k/summary.csv)). With only the smaller queue and no 5QI 1 flow, the 13 Dec baseline has 3.7 ms voice jitter next to TCP. The two fixes add up: the small queue cuts the wait for everything on 5QI 9, and the separate flow takes voice out of that queue.

## Limits

- One run of each case (`REPS=1`). The difference (11×) is much larger than the run-to-run spread in T18, but more runs would give a range.
- Downlink only. Uplink voice would need srsUE to apply the core's QoS rules and pick DRB2 itself.
- The filter is on the server's port. A real network would match a voice application's SIP/RTP flows, set up by the IMS through the PCF.

## Reproduce

```bash
./scripts/build_srsran4g.sh                                   # once: srsUE with the extra-DRB patch
./scripts/start_5g.sh
SERVER_IP=10.45.0.1 TESTS=mix REPS=1 ./scripts/measure.sh 5g  # one QoS flow
./scripts/stop_5g.sh
./scripts/voice_qos.sh on && ./scripts/start_5g.sh            # voice in 5QI 1 (applies at registration)
SERVER_IP=10.45.0.1 TESTS=mix REPS=1 ./scripts/measure.sh 5g
./scripts/stop_5g.sh && ./scripts/voice_qos.sh off
```
