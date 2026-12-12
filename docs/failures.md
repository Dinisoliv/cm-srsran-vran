# Failure lab: wrong K, OPc, IMSI or PLMN (T23)

What the network answers when one SIM or network setting is wrong, on 5G and 4G, both against Open5GS. Each case breaks one setting, starts the network, and captures what comes back. This is the failing counterpart of [5g_registration.md](5g_registration.md) and [4g_attach.md](4g_attach.md).

## How to run it

```bash
./scripts/failure_lab.sh            # all 10 cases, ~11 min (Open5GS running, srsRAN stopped)
./scripts/failure_lab.sh 5g k opc   # some cases only; 5g, 4g or all
```

Each case starts the 5G or 4G network with one fault, waits 30 s for the UE (`WAIT`), stops it, and saves to `results/failure_lab/<timestamp>/<gen>/<case>/`:

- `core.pcap`: loopback (NGAP or S1AP with NAS inside, Diameter, SBI)
- `ran.pcap` and `radio.pcap`: the gNB or eNB's own captures
- the console output, and `open5gs.log` (the AMF, AUSF, UDM, UDR or MME, HSS lines from that run)
- `reject.txt`: the signalling and a one-line verdict, from `scripts/lib/failure_summary.py`

`summary.txt` collects the verdicts. The captures stay out of git; the labelled copies of one run are in [`captures/5g/`](../captures/5g/) and [`captures/4g/`](../captures/4g/) (`failure_<case>.pcap`).

The faults go in as srsUE or srsENB command-line options, so the subscriber database and `config/` are never changed:

| Case | Fault | How |
|---|---|---|
| `k` | Wrong K on the SIM (`ffeedd…1100`) | `--usim.k` |
| `opc` | Wrong OPc on the SIM (all zeros) | `--usim.opc` |
| `imsi` | A SIM the core does not know (`001010999999999`) | `--usim.imsi` |
| `plmn-ue` | A SIM from another network (`999700123456780`: MCC 999, MNC 70) | `--usim.imsi` |
| `plmn-cell` | The cell announces another network (PLMN 999/70) | 4G: `--enb.mcc=999 --enb.mnc=70`; 5G: a temporary copy of `gnb.yaml` with `"99970"` |

## Results

The same in every run, the trial included (`results/failure_lab/20261212-130646/summary.txt`):

| Case | 5G | 4G |
|---|---|---|
| Wrong K | UE: **Authentication failure** (MAC failure, #20). AMF: **Authentication reject** | Same messages in 4G NAS (MME) |
| Wrong OPc | Identical to wrong K | Identical to wrong K |
| Unknown IMSI | **Registration reject #7** "5GS services not allowed", no authentication | HSS answers Diameter **5001** (user unknown). MME: **Attach reject #8** "EPS services and non-EPS services not allowed" |
| SIM from another network | **Registration reject #95** "Semantically incorrect message" | Same as unknown IMSI: 5001, then **Attach reject #8** |
| Cell from another network | **NGSetupFailure** "unknown-PLMN-or-SNPN". The gNB never comes up | **S1SetupFailure** "unknown-PLMN". The eNB still transmits; the UE gets an **RRCConnectionReject** |

Every failure happens within a second of the UE's first message, before the UE gets an address. Frame numbers below are those of the files in `captures/`.

### Wrong K or wrong OPc: the UE refuses the network

[`captures/5g/failure_k.pcap`](../captures/5g/failure_k.pcap), [`failure_opc.pcap`](../captures/5g/failure_opc.pcap); [`captures/4g/failure_k.pcap`](../captures/4g/failure_k.pcap), [`failure_opc.pcap`](../captures/4g/failure_opc.pcap)

| 5G frame (k) | 4G frame (k) | Message | What happens |
|---|---|---|---|
| 90 | 193 | Registration request / Attach request | The UE asks to join, with its identity (SUCI in 5G, IMSI in 4G after an Identity request, 194–195) |
| — | 196, 208 | Diameter Authentication-Information Request / Answer | The MME gets an authentication vector from the HSS (in 5G this is SBI between AMF, AUSF and UDM) |
| 124 | 209 | Authentication request | The core sends RAND and AUTN, computed from the K and OPc in its database |
| 125 | 210 | **Authentication failure (MAC failure, #20)** | The UE checks AUTN with its own K and OPc. The MAC in AUTN does not match, so the UE decides the *network* is not genuine and refuses to answer |
| 126 | 212 | **Authentication reject** | The core gives up |
| 127–130 | 213–215 | UE context release | The connection is closed |

The 5G and 4G OPc captures show the same messages (5G frames 82–122, 4G 179–200). **Wrong K and wrong OPc cannot be told apart on the wire**: both enter the same Milenage function, so either one gives a different MAC. Only the UE notices, and it says "MAC failure", not which key is wrong. The core logs only `Authentication failure(MAC failure)` too. Mutual authentication is what this shows: the UE authenticates the network as well, and a network without the right keys is turned away by the UE.

### Unknown IMSI: the core does not know the SIM

[`captures/5g/failure_imsi.pcap`](../captures/5g/failure_imsi.pcap), [`captures/4g/failure_imsi.pcap`](../captures/4g/failure_imsi.pcap)

- **5G** (frames 68–108): Registration request (68), then straight to **Registration reject #7** (102). There is no Authentication request. Inside the core, the AUSF asks the UDM for an authentication vector and the UDR finds nothing: `Cannot find SUPI in DB`, and the AUSF logs `Cannot find SUPI [404]`. The SBI requests are in `core.pcap`, but Wireshark cannot decode them, because their HTTP/2 connections were opened before the capture started; the log gives the reason instead.
- **4G** (frames 184–197): the MME asks for the IMSI (Identity request, 185–186), then asks the HSS for an authentication vector (187). The HSS answers **Experimental-Result-Code 5001** (DIAMETER_ERROR_USER_UNKNOWN, 193; HSS log: `Failed to get auth info for IMSI: 001010999999999`). The MME sends **Attach reject #8** (194).

### SIM from another network: 4G treats it as unknown, 5G fails sooner

[`captures/5g/failure_plmn-ue.pcap`](../captures/5g/failure_plmn-ue.pcap), [`captures/4g/failure_plmn-ue.pcap`](../captures/4g/failure_plmn-ue.pcap)

- **5G** (frames 33–71): the SUCI carries the home network, MCC 999 and MNC 70 (`suci-0-999-70-…`). The AMF must find the AUSF of *that* network to authenticate the UE. This core serves only 001/01, so the request fails: the AMF logs `HTTP response error [400]`, and in the trial the SCP answered 504. The AMF then sends **Registration reject #95** "Semantically incorrect message" (68). A real network would send #11 "PLMN not allowed" or route the request to the home network (roaming). #95 is Open5GS's choice.
- **4G** (frames 176–189): the MME has no such check. It asks its own HSS, which does not know the IMSI (5001, 185), so the UE gets the same **Attach reject #8** (186) as an unknown IMSI.

### Cell from another network: the core refuses the base station

[`captures/5g/failure_plmn-cell.pcap`](../captures/5g/failure_plmn-cell.pcap), [`captures/4g/failure_plmn-cell.pcap`](../captures/4g/failure_plmn-cell.pcap), [`captures/4g/failure_plmn-cell_radio.pcap`](../captures/4g/failure_plmn-cell_radio.pcap)

Here no UE is at fault: the base station announces PLMN 999/70, which the core does not serve.

- **5G**: the gNB's **NGSetupRequest** (25) lists PLMN 999/70; the AMF answers **NGSetupFailure, unknown-PLMN-or-SNPN** (27; AMF log: `globalGNB_ID PLMN-ID is foreign`). The gNB prints `CU-CP failed to connect to AMF` and does not start the cell, so the UE never finds one.
- **4G**: the eNB's **S1SetupRequest** (25) gets **S1SetupFailure, unknown-PLMN** (27; MME log: `Global-ENB-ID PLMN-ID is foreign`). The eNB starts the cell anyway and retries the S1 setup (after about 26 s in this run: frames 27 and 218 of the full capture). srsUE finds PLMN 99970, does not find its home network 00101, and tries the cell anyway. The radio capture shows the result in three frames: random access response (1), **RRCConnectionRequest** (2), **RRCConnectionReject** (3). The eNB has no core to send the UE to, so it refuses the connection at the radio layer, and NAS never starts.

To open the radio capture, Wireshark needs the same settings as [4g_attach.md](4g_attach.md#opening-the-captures-in-wireshark) (DLT 149, `mac_lte_udp`). The other captures open directly.

## What to take from it

- **Wrong K and wrong OPc look the same.** Authentication is mutual, and it is the UE that rejects the network.
- **4G and 5G differ on a foreign SIM.** The 4G MME just asks its own HSS. The 5G AMF first has to find the SIM's home network, and fails there, before any database lookup.
- **A wrong cell PLMN stops at the base station.** In 5G the cell never comes up. In 4G it comes up and turns UEs away with an RRC reject.
- The NAS cause codes say what went wrong only in broad terms (#7, #8, #20, #95). The reason (no such subscriber, foreign PLMN) is in the core's logs.

## Limits

- The cause codes are Open5GS's. Another core may answer differently, for example #11 instead of #95 for a foreign SIM.
- The SBI messages inside the 5G core are in `core.pcap` but not decoded (HTTP/2 connections that started before the capture), so `open5gs.log` gives the core's side.
- Not covered: a wrong SQN (resynchronisation), a wrong TAC, a wrong slice or APN.
- `failure_summary.py` reads the capture through stdin, because Ubuntu 26.04's AppArmor profile lets `tshark` open files only under `/tmp`. For the same reason, `failure_lab.sh` runs `tcpdump` with `-Z root`, and the capture stops itself after `CAPTURE_S` seconds.
