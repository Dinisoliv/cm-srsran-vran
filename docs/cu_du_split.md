# CU/DU split: one 5G cell as two programs over F1 (T22)

In every other test the 5G base station is one program, `gnb`. 5G lets an operator cut the base station in two:

- **CU (Central Unit)**: RRC and PDCP, and the links to the core (NGAP to the AMF, GTP-U to the UPF). It is not time-critical, so it can run on ordinary servers in a data centre and serve many DUs.
- **DU (Distributed Unit)**: RLC, MAC and PHY, and the radio. It must answer within milliseconds, so it stays close to the antenna.

They talk over the **F1** interface: **F1-C** carries control messages (F1AP over SCTP), and **F1-U** carries user data (GTP-U over UDP). This is 3GPP split option 2, the split used in O-RAN and vRAN deployments. srsRAN builds it as two programs, `srscu` and `srsdu`, from the same code as `gnb`.

## How to use it

```bash
SPLIT=1 ./scripts/start_5g.sh   # srscu, then srsdu, then the UE; stop with ./scripts/stop_5g.sh
./scripts/cu_du_split.sh        # ~8 min: the same measurement with gnb and with srscu + srsdu, and the F1AP capture
```

Results go to `results/cu_du_split/<timestamp>/`. That folder holds `gnb/` and `split/` (measure.sh output), `summary.csv` (both side by side), `f1ap.pcap` (not committed) and `f1ap.txt` (decoded).

## The configs

[gnb.yaml](../config/5g/gnb.yaml) is split into two files. Nothing in the cell changes:

| | [cu.yaml](../config/5g/cu.yaml) (`srscu`) | [du.yaml](../config/5g/du.yaml) (`srsdu`) |
|---|---|---|
| From gnb.yaml | `cu_cp` (AMF address, TAC, slices, inactivity timer) | `ru_sdr` (ZMQ radio) and `cell_cfg` (band 3, 20 MHz, PCI 1), copied unchanged |
| F1-C (F1AP, SCTP 38472) | listens on 127.0.10.1 | connects from 127.0.10.2 |
| F1-U (GTP-U, UDP 2152) | 127.0.10.1 | 127.0.10.2 |
| Logs, captures | `/tmp/cu.log`, `/tmp/cu_ngap.pcap`, `/tmp/cu_f1ap.pcap` | `/tmp/du.log`, `/tmp/du_mac.pcap`, `/tmp/du_f1ap.pcap` |

The addresses are on the loopback, so both programs run on the same VM, as in srsRAN's example configs.

The start order matters. First the CU connects to the AMF (`N2: Connection to AMF ... completed`) and waits for a DU (`F1-C: Listening for new connections on 127.0.10.1:38472`). Then the DU connects (`F1-C: Connection to CU-CP on 127.0.10.1:38472 completed`). Only then does the cell go on air.

## What crosses F1 (the capture)

[f1ap.txt](../results/cu_du_split/20261212-124600/f1ap.txt), from `/tmp/cu_f1ap.pcap`:

| # | F1AP message | What it is |
|---|---|---|
| 1–2 | F1SetupRequest / F1SetupResponse | The DU (`srsdu0`, ID 0) tells the CU about its cell: NR CGI, PCI 1, TAC 7, PLMN 001/01. It also sends the MIB and SIB1 it will broadcast. The CU accepts it. |
| 3–4 | InitialULRRCMessageTransfer / DLRRCMessageTransfer | The UE's RRC Setup Request comes in at the DU. The DU forwards it to the CU, which owns RRC and answers with RRC Setup. |
| 5–9, 15–18, 22 | UL/DLRRCMessageTransfer | Registration, authentication and security: the NAS messages to and from the AMF, inside RRC, inside F1AP. |
| 10–11 | UEContextSetupRequest / Response | The CU asks the DU to set up the UE's radio bearers. RRC Security Mode Command rides along. |
| 12–14 | UL/DLRRCMessageTransfer | Security Mode Complete, then the UE's capabilities. |
| 19–21, 23 | UEContextModificationRequest / Response, RRC Reconfiguration | Data bearer for the PDU session, then the UE's confirmation. |
| 24 | F1RemovalRequest | The DU leaving when it is stopped. |

The DU never sees inside the NAS messages: it only passes RRC containers between the UE and the CU. To read them in Wireshark, set F1AP as user DLT 154: Preferences → Protocols → DLT_USER → User 7 → `f1ap`. srsRAN writes its F1AP captures with link type 154.

## Results: one gNB vs. CU + DU

`cu_du_split.sh` ran on the Mac's Lima VM (6 vCPU), 20 MHz cell, `TESTS="ping tcp"`. That's 100 pings and 3 × 20 s TCP each way, both setups back to back in the same session.

| | One `gnb` | `srscu` + `srsdu` |
|---|---|---|
| Ping, average (min–max) | 28.2 ms (17.8–39.5) | 28.4 ms (17.9–38.5) |
| TCP downlink | 37.7 Mbit/s | 38.5 Mbit/s |
| TCP uplink | 34.3 Mbit/s | 34.4 Mbit/s |
| Base-station CPU, downlink / uplink (% of one core) | 157 / 163 | 175 / 184 (CU 27, DU 152) |
| Whole VM CPU, downlink / uplink | 62% / 64% | 63% / 68% |

- **Same service for the UE.** Ping and throughput are within run-to-run noise. Both programs share one machine, so F1 goes over the loopback and adds no measurable delay.
- **About 12% more CPU.** The work is the same, but the split adds encoding F1AP, wrapping every user packet in GTP-U a second time (F1-U), and running two programs. The DU alone uses almost what the whole gNB did, since PHY and MAC are most of the work. The CU's 27% covers PDCP and forwarding user data, which `gnb` also did, plus the F1 work. These runs can't separate the two.
- **Lower than T15's ~50 Mbit/s downlink.** Both setups were measured in the same session, so the comparison between them holds. The absolute rate depends on the VM's load that day.

## What this does not show

- **Distance.** In a real deployment the CU can be kilometres from the DU. Every RRC message and user packet then crosses that link, which is why the DU keeps the time-critical layers.
- **The E1 split.** The CU can itself be split into CU-CP (control) and CU-UP (user plane) over E1. `srscucp` and `srscuup` are installed too, but not tested here.
