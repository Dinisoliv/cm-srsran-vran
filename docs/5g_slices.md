# Network slices: two slices with different QoS (T26)

A **network slice** is a logical network inside the same physical one. The 5G core can put each SIM in a different slice, give each slice its own data network (DNN) and IP range, and give it its own QoS. Here two UEs share one 10 MHz cell at the same time: UE1 on the normal slice and UE2 on a second, rate-limited slice. The core keeps them apart, and the limited slice cannot take more than its share. The rest of the cell goes to the other slice.

## How to use it

```bash
./scripts/configure_open5gs.sh     # once: installs the slice-2 config, creates ogstun2, adds the slice-2 SIM
./scripts/slices.sh                # ~10 min: starts both UEs, caps slice 2, measures, stops everything
```

`CAP_MBPS=<n>` changes the cap on slice 2 (default 5, the slice's AMBR in `config/5g/subscriber.env`). Results go to `results/slices/<timestamp>/`.

## The two slices

| | Slice 1 | Slice 2 |
|---|---|---|
| S-NSSAI | SST 1 (eMBB) | SST 3 (massive IoT), SD 000001 |
| SIM (IMSI) | 001010123456780 (UE1) | 001010123456782 (UE2) |
| DNN | `internet` | `iot` |
| UE IP range, core interface | 10.45.0.0/16, `ogstun` (10.45.0.1) | 10.46.0.0/16, `ogstun2` (10.46.0.1) |
| 5QI | 9 (best effort) | 7 |
| Session AMBR | 1 Gbit/s | 5 Mbit/s |
| Enforced by | nothing (no cap) | `tc` on `ogstun2`: 5 Mbit/s each way |

What was changed (all in the repo, installed by `configure_open5gs.sh`):

- **AMF** ([amf.yaml](../config/5g/amf.yaml)): the PLMN supports both S-NSSAIs.
- **NSSF** ([nssf.yaml](../config/5g/nssf.yaml)): knows slice 2, so the AMF can select it.
- **SMF** ([smf.yaml](../config/5g/smf.yaml)): one IP pool per DNN: `internet` → 10.45.0.0/16, `iot` → 10.46.0.0/16.
- **UPF** ([upf.yaml](../config/5g/upf.yaml)): DNN `iot` leaves through its own tunnel interface, `ogstun2`. `configure_open5gs.sh` creates `ogstun2` with systemd-networkd, the same way the Open5GS package creates `ogstun`.
- **gNB** ([gnb.yaml](../config/5g/gnb.yaml), [gnb_multi_ue.yaml](../config/5g/gnb_multi_ue.yaml)): announces both slices to the AMF in NG Setup.
- **Subscribers** ([subscriber.env](../config/5g/subscriber.env)): a third SIM, subscribed only to slice 2, with 5QI 7 and a 5 Mbit/s AMBR. The two existing SIMs stay on slice 1, so T16 is unchanged.
- **Scripts:** `start_5g_multi_ue.sh` takes `UE2_IMSI` and `UE2_ARGS` (here `--nas.apn=iot`), and `measure_multi_ue.sh` takes `SERVER_IP_2` (UE2 talks to 10.46.0.1) and `OUT`.

## srsUE cannot ask for a slice, so the subscription picks it

srsUE 23.11 has `--slicing.enable --slicing.nssai-sst --slicing.nssai-sd`. With it, UE2 got `Received RRC Release` straight after connecting, and the AMF log said:

```
[gmm] ERROR: Non cleartext IEs is included [0xc]
[amf] WARNING: [(null)] Registration reject [95]
```

srsUE puts the **Requested NSSAI** in its first Registration Request, which is sent before NAS security is set up. TS 24.501 allows only a few "cleartext" fields there, and the rest must wait for the protected copy that is sent after Security Mode Command. Open5GS enforces that, and srsUE 23.11 has no way to send it later.

The workaround is to let the core choose the slice. The slice-2 SIM is subscribed only to slice 2, marked as its default, so a UE that asks for no slice gets it. UE2 only has to ask for the right DNN (`--nas.apn=iot`). A real phone would ask for the slice, but the core-side result is the same: the AMF selects `S_NSSAI[SST:3 SD:0x1]` for UE2 and the SMF gives it an address from the slice-2 pool.

```
[gmm] INFO: UE SUPI[imsi-001010123456782] DNN[iot] ... S_NSSAI[SST:3 SD:0x1]
[gmm] INFO: UE SUPI[imsi-001010123456780] DNN[internet] ... S_NSSAI[SST:1 SD:0xffffff]
[smf] INFO: UE SUPI[imsi-001010123456782] DNN[iot] IPv4[10.46.0.2]
[smf] INFO: UE SUPI[imsi-001010123456780] DNN[internet] IPv4[10.45.0.2]
```

## What the core tells the gNB

`slices.sh` saves the gNB's NGAP capture and decodes the **PDU Session Resource Setup Request** for each UE into `signalling.txt`. This is the message in which the core tells the gNB the session's slice and QoS:

| | UE1 | UE2 |
|---|---|---|
| S-NSSAI | SST 01 | SST 03, SD 000001 |
| DNN (NAS) | internet | iot |
| UE address (NAS) | 10.45.0.2 | 10.46.0.2 |
| 5QI | 9 | 7 |
| Session AMBR DL / UL | 1 Gbit/s | 5 Mbit/s |

To read it yourself: `tshark -r ngap.pcap -o 'uat:user_dlts:"User 5 (DLT=152)","ngap","0","","0",""' -o nas-5gs.null_decipher:TRUE -V`. The NAS part uses the null cipher (NEA0), so Wireshark can show the DNN and IP once `null_decipher` is on.

As found in T21 ([5g_qos_cap.md](5g_qos_cap.md)), neither the UPF nor the srsRAN gNB acts on the AMBR. That is why `tc` enforces the slice's rate on `ogstun2`. Because the whole interface belongs to slice 2, the rule needs no per-UE filter. A token bucket (`tbf`) handles the downlink and an ingress policer handles the uplink.

## Results

[results/slices/20261211-170423](../results/slices/20261211-170423/): 10 MHz cell, both UEs through the GNU Radio broker, 20 s TCP iperf3 tests, 2 runs each. Mean Mbit/s:

| | UE1 alone | UE2 alone | UE1 with UE2 | UE2 with UE1 | Sum, both |
|---|---|---|---|---|---|
| **Downlink** | 24.8 | 4.8 | 19.8 | 4.8 | 24.6 |
| **Uplink** | 24.9 | 4.8 | 19.2 | 4.9 | 24.0 |

Ping to each slice's gateway: 28.9 ms average for both, 0% loss.

For comparison, T16 ([5g_multi_ue.md](5g_multi_ue.md)) used the same cell, two UEs and one slice. Each UE got about 11 of the ~21 Mbit/s when both were busy.

- **Slice 2 stays at its rate** (4.8–4.9 Mbit/s), alone or with UE1 busy, every run.
- **Slice 1 gets the rest of the cell.** With both busy, UE1 has ~20 Mbit/s instead of the even split in T16. The total (~24 Mbit/s) stays at what one UE gets alone, because the cell is still the bottleneck.
- **The uplink cap costs retransmissions.** UE2's uplink had 440–650 TCP retransmits per 20 s run, against fewer than 35 for UE1. The ingress policer can only drop packets, so TCP finds the rate by losing them (the same effect as in T21). The downlink uses a queue, which drops nothing (0 retransmits).
- **Latency is the same on both slices** at idle. The cap only matters once a slice is loaded.

## Limits

- **The core decides, not the radio.** The slice's rate is enforced on the core side. The gNB's scheduler does not know about slices and shares the air fairly, so slice 1 gets the spare capacity only because slice 2 does not ask for more. Radio-level slicing (reserved PRBs per slice) would need gNB slice scheduling, which was not tried here.
- **One slice per UE.** srsUE sets up a single PDU session, so one UE cannot be on both slices at once, and it cannot request a slice (see above).
- **Native Open5GS only.** The Docker core (`docker/compose.yaml`) does not mount the new SMF, UPF and NSSF configs, so it still has only slice 1. `configure_open5gs_docker.sh` adds the slice-2 SIM, but that SIM won't get a session there.
